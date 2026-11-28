import AppKit
import SwiftUI

/// Claude, beside whatever Luke is looking at (⌘J). Chat is drawn natively; Terminal is the full Claude Code.
struct ClaudePanel: View {
    @Environment(AppModel.self) private var app
    @State private var claude = ClaudeSession.shared

    var body: some View {
        @Bindable var claude = claude
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "sparkle").font(.icon(.row)).foregroundStyle(Color.ink)
                Text("Claude").textStyle(.heading, medium: true, color: .ink)
                if let model = claude.model, claude.mode == .chat {
                    Text(model).textStyle(.tag, color: .mutedText)
                }
                Spacer()
                Picker("Mode", selection: $claude.mode) {
                    Image(systemName: "bubble.left").help("Chat").tag(ClaudeSession.Mode.chat)
                    Image(systemName: "apple.terminal").help("Terminal: the full Claude Code").tag(ClaudeSession.Mode.terminal)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button { claude.newChat() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.borderless)
                    .help("New chat (⌃⌘N)")
            }
            .padding(.horizontal, Space.l)
            .frame(height: 48)
            Hairline()
            switch claude.mode {
            case .chat: ClaudeChat()
            case .terminal: ClaudeTerminal()
            }
        }
        .background(Color.page)
    }
}

/// The conversation and the message box.
struct ClaudeChat: View {
    @Environment(AppModel.self) private var app
    @State private var claude = ClaudeSession.shared
    @FocusState private var focused: Bool

    private let starters = ["What should I do first today?", "Tidy up my Today list", "Summarise this page", "What did you do for me lately?"]

    var body: some View {
        @Bindable var claude = claude
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if claude.items.isEmpty && !claude.needsLogin && !claude.cliMissing { welcome }
                    ForEach(claude.items) { item in
                        row(item).id(item.id)
                    }
                    if claude.needsLogin { signInCard }
                    if claude.cliMissing { missingCard }
                    if claude.isWorking, claude.items.last?.kind != .assistant, claude.items.last?.kind != .permission {
                        ThinkingDots().padding(.leading, 2)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: claude.items.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: claude.items.count) { _, _ in withAnimation(Motion.snappy) { proxy.scrollTo("end", anchor: .bottom) } }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .onChange(of: claude.focusTick) { _, _ in focused = true }
        .onAppear { focused = true }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Ask about anything in LukeOS, or have it done.")
                .textStyle(.control, color: .mutedText)
                .padding(.top, Space.s)
            ForEach(starters, id: \.self) { s in
                Button { claude.send(s) } label: {
                    Text(s).textStyle(.preview, color: .text)
                        .padding(.horizontal, Space.m)
                        .frame(height: 32)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
    }

    @ViewBuilder
    private func row(_ item: ChatItem) -> some View {
        switch item.kind {
        case .user:
            VStack(alignment: .trailing, spacing: Space.xs) {
                if !item.context.isEmpty {
                    HStack(spacing: Space.xs) {
                        ForEach(item.context) { c in Tag(c.title, symbol: Self.symbol(c.kind)) }
                    }
                }
                Text(item.text)
                    .font(.geist(.control))
                    .foregroundStyle(Color.onSolid)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .background(Color.ink, in: .rect(cornerRadius: Radius.bubble))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, Space.xxl)
        case .assistant:
            if !item.text.isEmpty {
                MarkdownView(text: item.text)
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        // Links to LukeOS open in the app, not the browser.
                        if url.host() == SharedConfig.baseURL.host() || url.scheme == "lukeos" { app.handle(url: url); return .handled }
                        return .systemAction
                    })
            }
        case .tool:
            HStack(spacing: Space.s) {
                Group {
                    switch item.toolState {
                    case .running: ProgressView().controlSize(.mini)
                    case .done: Image(systemName: "checkmark").foregroundStyle(Color.icon)
                    case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.icon)
                    case .denied: Image(systemName: "xmark").foregroundStyle(Color.icon)
                    }
                }
                .font(.icon(.meta))
                .frame(width: 14)
                Text(item.toolName).textStyle(.meta, medium: true, color: .subtleText).lineLimit(1).layoutPriority(1)
                if !item.toolDetail.isEmpty {
                    Text(item.toolDetail).textStyle(.meta, color: .mutedText).lineLimit(1).truncationMode(.middle)
                }
            }
            .help(item.toolDetail)
        case .permission:
            PermissionCard(item: item)
        case .notice:
            Text(item.text).textStyle(.meta, color: .mutedText).textSelection(.enabled)
        }
    }

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Sign Claude in").textStyle(.control, medium: true, color: .ink)
            Text("Claude Code on this Mac isn't signed in yet. Open the terminal, type /login, and follow it once.")
                .textStyle(.preview, color: .mutedText)
            Button("Open Terminal") {
                claude.terminalRun += 1
                claude.mode = .terminal
            }
            .buttonStyle(.glassProminent)
            .padding(.top, Space.xs)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
    }

    private var missingCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Claude Code isn't on this Mac").textStyle(.control, medium: true, color: .ink)
            Text("Install it once and Claude lives here.").textStyle(.preview, color: .mutedText)
            Button("Get Claude Code") { openInBrowser("https://claude.com/claude-code") }
                .buttonStyle(.glassProminent)
                .padding(.top, Space.xs)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
    }

    private var composer: some View {
        @Bindable var claude = claude
        return VStack(alignment: .leading, spacing: Space.s) {
            FlowRow(spacing: Space.xs) {
                if claude.includePage {
                    ContextChip(title: pageTitle, symbol: app.route.symbol) { claude.includePage = false }
                } else {
                    Button { claude.includePage = true } label: {
                        Label("This page", systemImage: "plus").textStyle(.tag, color: .mutedText)
                    }
                    .buttonStyle(.plain)
                    .frame(height: Space.chip)
                    .help("Tell Claude what's on screen")
                }
                ForEach(claude.attached) { c in
                    ContextChip(title: c.title, symbol: Self.symbol(c.kind)) { claude.attached.removeAll { $0 == c } }
                }
            }
            HStack(alignment: .bottom, spacing: Space.xs) {
                TextField("Ask Claude", text: $claude.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.geist(.control))
                    .lineLimit(1...10)
                    .focused($focused)
                    .onSubmit { claude.send() }
                    .padding(.vertical, 2)
                Button {
                    if claude.isWorking { claude.interrupt() } else { claude.send() }
                } label: {
                    Image(systemName: claude.isWorking ? "stop.fill" : "arrow.up")
                        .font(.icon(.meta, weight: .medium))
                        .foregroundStyle(Color.onSolid)
                        .frame(width: 26, height: 26)
                        .background(claude.isWorking || !claude.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.ink : Color.disabled, in: .circle)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .help(claude.isWorking ? "Stop (⌘.)" : "Send (Return)")
            }
        }
        .padding(Space.m)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.bubble))
        .padding(Space.m)
    }

    private var pageTitle: String {
        if case .project(let id) = app.route, let p = TaskStore.shared.projects.first(where: { $0.id == id }) { return p.name }
        return app.route.label
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "task": "checkmark.circle"
        case "note": "square.and.pencil"
        case "document": "doc.text"
        case "project": "folder"
        case "inspiration": "lightbulb"
        default: "link"
        }
    }
}

/// Something attached to the next message, with a cross to take it off.
private struct ContextChip: View {
    var title: String
    var symbol: String
    var remove: () -> Void

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(title).lineLimit(1).frame(maxWidth: 180)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .medium)) }
                .buttonStyle(.plain)
        }
        .textStyle(.tag, color: .subtleText)
        .padding(.horizontal, Space.s)
        .frame(height: Space.chip)
        .background(Color.primary.opacity(0.07), in: .capsule)
    }
}

/// Claude asking before it runs something outside LukeOS.
private struct PermissionCard: View {
    var item: ChatItem
    @State private var claude = ClaudeSession.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: item.answered == nil ? "hand.raised" : item.answered == true ? "checkmark" : "xmark")
                    .font(.icon(.meta)).foregroundStyle(Color.icon)
                Text(item.answered == nil ? "Claude wants to: \(item.toolName.lowercased())" : item.answered == true ? "Allowed: \(item.toolName.lowercased())" : "Not allowed: \(item.toolName.lowercased())")
                    .textStyle(.preview, medium: true, color: .ink)
            }
            if !item.toolDetail.isEmpty {
                ScrollView {
                    Text(item.toolDetail)
                        .font(.geistMono(.meta))
                        .foregroundStyle(Color.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: item.answered == nil ? 140 : 40)
                .padding(Space.s)
                .background(Color.raised, in: .rect(cornerRadius: Radius.tile))
            }
            if item.answered == nil {
                if !item.text.isEmpty { Text(item.text).textStyle(.meta, color: .mutedText) }
                HStack(spacing: Space.s) {
                    Button("Allow") { claude.answer(item, allow: true) }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("Always Allow") { claude.answer(item, allow: true, always: true) }
                        .help("Don't ask again for this kind of thing")
                    Spacer()
                    Button("Don't Allow") { claude.answer(item, allow: false) }
                }
                .controlSize(.small)
                .padding(.top, Space.xs)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(item.answered == nil ? Color.strokeStrong : Color.hairline, lineWidth: 1))
    }
}

/// Three dots that breathe while Claude thinks.
private struct ThinkingDots: View {
    @State private var on = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Color.icon).frame(width: 5, height: 5)
                    .opacity(on ? 1 : 0.25)
                    .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.18), value: on)
            }
        }
        .frame(height: 18)
        .onAppear { on = true }
    }
}
