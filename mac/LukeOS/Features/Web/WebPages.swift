import AppKit
import Observation
import SwiftUI
import WebKit

/// The parts of LukeOS that are still the website inside the app (Whiteboard, Work archive, Portfolio, Agents,
/// pipelines, saved HTML notes). Each section keeps its page alive, so coming back is instant.
@MainActor @Observable
final class WebPages {
    static let shared = WebPages()

    struct SheetPage: Identifiable {
        var id = UUID()
        var path: String
    }

    /// A page shown on top of the window (a pipeline card, web settings).
    var sheetPage: SheetPage?
    var openWindowPath: String? {
        get { sheetPage?.path }
        set { sheetPage = newValue.map { SheetPage(path: $0) } }
    }

    @ObservationIgnored private var holders: [Route: WebHolder] = [:]

    private init() {}

    func holder(for route: Route) -> WebHolder {
        if let h = holders[route] { return h }
        let h = WebHolder(path: route.webPath)
        holders[route] = h
        return h
    }

    /// Opens a page inside a section's web view.
    func open(_ path: String, in route: Route) {
        holder(for: route).go(path)
    }

    func reloadAll() {
        for h in holders.values { h.view.reload() }
    }
}

/// One web view and what it's showing.
@MainActor @Observable
final class WebHolder: NSObject, WKNavigationDelegate, WKUIDelegate {
    let home: String
    var title = ""
    var loading = false
    var canGoBack = false
    var failed = false
    @ObservationIgnored private(set) lazy var view: WKWebView = make()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []

    init(path: String) {
        home = path
        super.init()
    }

    /// The website's own sidebar and tab bar are hidden: the app's sidebar does that job.
    private static let css = """
    aside.bg-sidebar { display: none !important; }
    html, body { overscroll-behavior: none; }
    """

    private func make() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let js = "(function(){var s=document.createElement('style');s.textContent=\(Self.quoted(Self.css));document.documentElement.appendChild(s);})();"
        config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = false
        view.underPageBackgroundColor = NSColor.dynamic(0xFFFFFF, 0x121212)
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15 LukeOSMac"
        watchers = [
            view.observe(\.title) { [weak self] v, _ in Task { @MainActor in self?.title = v.title ?? "" } },
            view.observe(\.isLoading) { [weak self] v, _ in Task { @MainActor in self?.loading = v.isLoading } },
            view.observe(\.canGoBack) { [weak self] v, _ in Task { @MainActor in self?.canGoBack = v.canGoBack } },
        ]
        return view
    }

    private static func quoted(_ s: String) -> String {
        let data = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    func start() {
        guard !started else { return }
        started = true
        go(home)
    }

    func go(_ path: String) {
        started = true
        failed = false
        Task {
            if let cookie = LukeAPI.shared.sessionCookie {
                await view.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
            view.load(URLRequest(url: LukeAPI.shared.fileURL(path)))
        }
    }

    // Links to other sites open in the browser; LukeOS pages the app has natively open there.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return .allow }
        if url.scheme == "blob" || url.scheme == "data" || url.scheme == "about" { return .allow }
        if url.host() != SharedConfig.baseURL.host() {
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url); return .cancel }
            return .allow
        }
        if action.navigationType == .linkActivated, action.targetFrame == nil {
            webView.load(action.request)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.host() == SharedConfig.baseURL.host() { webView.load(action.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed = true }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        return panel.runModal() == .OK ? panel.urls : nil
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

extension WKHTTPCookieStore {
    func setCookie(_ cookie: HTTPCookie) async {
        await withCheckedContinuation { c in setCookie(cookie) { c.resume() } }
    }
}

/// Shows a holder's web view.
struct WebHost: NSViewRepresentable {
    var holder: WebHolder

    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        attach(box)
        return box
    }

    func updateNSView(_ box: NSView, context: Context) {
        if holder.view.superview !== box { attach(box) }
    }

    private func attach(_ box: NSView) {
        box.subviews.forEach { $0.removeFromSuperview() }
        let view = holder.view
        view.removeFromSuperview()
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
    }
}

/// A sidebar section that is the website's page.
struct WebSection: View {
    var route: Route
    @State private var pages = WebPages.shared

    var body: some View {
        let holder = pages.holder(for: route)
        ZStack {
            WebHost(holder: holder).id(route)
            if holder.failed {
                VStack(spacing: Space.m) {
                    EmptyNote(text: "Couldn't load \(route.label).", symbol: "wifi.slash")
                    Button("Try Again") { holder.go(holder.home) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.page)
            }
        }
        .background(Color.page)
        .navigationTitle(route.label)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if holder.canGoBack {
                    Button { holder.view.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if holder.loading { ProgressView().controlSize(.small) }
                Button { holder.go(holder.home) } label: { Label(route.label, systemImage: "house") }
                    .help("Back to the start of \(route.label)")
                Button { NSWorkspace.shared.open(holder.view.url ?? LukeAPI.shared.fileURL(route.webPath)) } label: { Label("Open in Browser", systemImage: "safari") }
                    .help("Open in the browser")
            }
        }
        .onAppear { holder.start() }
        .onReceive(NotificationCenter.default.publisher(for: .lukeOSRefresh)) { _ in holder.view.reload() }
    }
}

/// A web page inside a native page (a saved HTML note).
struct WebFrame: View {
    var path: String
    @State private var holder: WebHolder

    init(path: String) {
        self.path = path
        _holder = State(initialValue: WebHolder(path: path))
    }

    var body: some View {
        WebHost(holder: holder).onAppear { holder.start() }
    }
}

/// A web page on top of the window, with Done.
struct WebSheet: View {
    var path: String
    @Environment(\.dismiss) private var dismiss
    @State private var holder: WebHolder

    init(path: String) {
        self.path = path
        _holder = State(initialValue: WebHolder(path: path))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(holder.title.isEmpty ? "LukeOS" : holder.title).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                Spacer()
                if holder.loading { ProgressView().controlSize(.small) }
                Button("Open in Browser") { NSWorkspace.shared.open(holder.view.url ?? LukeAPI.shared.fileURL(path)) }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(Space.m)
            Hairline()
            WebHost(holder: holder)
        }
        .frame(minWidth: 900, idealWidth: 1100, minHeight: 620, idealHeight: 760)
        .onAppear { holder.start() }
        .onDisappear { NotificationCenter.default.post(name: .lukeOSRefresh, object: nil) }
    }
}
