import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class MessagesModel {
    var messages: [Message] = []
    var nextCheckIn: String?
    var loaded = false

    func load() async {
        if !loaded, let c = await ResponseCache.shared.read("app-messages"), let a = try? LukeAPI.decoder.decode(MessagesAnswer.self, from: c) {
            apply(a)
        }
        do {
            let raw = try await LukeAPI.shared.getData("api/app/messages", query: [URLQueryItem(name: "limit", value: "200")])
            let a = try LukeAPI.decoder.decode(MessagesAnswer.self, from: raw)
            await ResponseCache.shared.write("app-messages", raw)
            apply(a)
        } catch APIError.signedOut {
            NotificationCenter.default.post(name: .lukeOSSignedOut, object: nil)
        } catch {}
        loaded = true
        Home.shared.opened(.messages)
    }

    private func apply(_ a: MessagesAnswer) {
        let pending = messages.filter { $0.sending == true }
        messages = a.messages + pending.filter { p in !a.messages.contains { $0.id == p.id || ($0.mine && $0.text == p.text) } }
        nextCheckIn = a.nextCheckIn
    }

    func send(text: String, attachments: [Message.Attachment], replyTo: Message?) {
        let local = Message(id: UUID().uuidString.lowercased(), text: text, attachments: attachments, from: "luke",
                            createdAt: ISO8601DateFormatter.withFractional.string(from: .now),
                            replyTo: replyTo.map { Message.Reply(id: $0.id, from: $0.from, snippet: String($0.text.prefix(80))) }, sending: true)
        withAnimation(Motion.snappy) { messages.append(local) }
        var input: Input = ["text": .string(text)]
        if let r = replyTo { input["replyTo"] = .string(r.id) }
        if !attachments.isEmpty {
            input["attachments"] = .array(attachments.map {
                .object(["fileId": .string($0.id), "thumbId": .optional($0.thumb.map { String($0.split(separator: "/").last ?? "") }),
                         "name": .string($0.name), "width": $0.width.map(JSON.number) ?? .null, "height": $0.height.map(JSON.number) ?? .null])
            })
        }
        Task {
            await Repo.change("send_message", input)
            if let i = messages.firstIndex(where: { $0.id == local.id }) { messages[i].sending = nil }
            await load()
        }
    }

    func edit(_ m: Message, text: String) {
        if let i = messages.firstIndex(of: m) {
            messages[i].text = text
            messages[i].editedAt = ISO8601DateFormatter.withFractional.string(from: .now)
        }
        Task { await Repo.change("edit_message", ["id": .string(m.id), "text": .string(text)]) }
    }

    func unsend(_ m: Message) {
        if let i = messages.firstIndex(of: m) {
            withAnimation(Motion.snappy) { messages[i].unsent = true; messages[i].text = ""; messages[i].attachments = [] }
        }
        Task { await Repo.change("unsend_message", ["id": .string(m.id)]) }
    }

    /// Uploads a picture or file (up to 4 MB) and returns it ready to attach.
    func upload(_ data: Data, name: String, type: String) async -> Message.Attachment? {
        guard data.count <= 4 * 1024 * 1024 else {
            Toasts.shared.show("Files over 4 MB go through the website for now.")
            return nil
        }
        struct Uploaded: Decodable { var fileId: String; var thumbId: String?; var kind: String?; var name: String?; var mimeType: String?; var bytes: Int?; var width: Double?; var height: Double? }
        do {
            if SharedConfig.isDemo { throw APIError.offline }
            var req = LukeAPI.shared.request("api/messages/upload")
            req.httpMethod = "POST"
            req.setValue(type, forHTTPHeaderField: "content-type")
            req.setValue(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), forHTTPHeaderField: "x-file-name")
            req.httpBody = data
            req.timeoutInterval = 120
            let u = try LukeAPI.decoder.decode(Uploaded.self, from: try await LukeAPI.shared.send(req))
            return Message.Attachment(id: u.fileId, kind: u.kind ?? "file", name: u.name ?? name, mimeType: u.mimeType, bytes: u.bytes,
                                      url: "/api/stored/\(u.fileId)", thumb: u.thumbId.map { "/api/stored/\($0)" }, width: u.width, height: u.height)
        } catch {
            Toasts.shared.show("Couldn't attach \(name).")
            return nil
        }
    }
}

/// The text conversation with Claude. Luke's bubbles are ink with light text, never blue.
struct MessagesPage: View {
    @Environment(AppModel.self) private var app
    @State private var model = MessagesModel()
    @State private var draft = ""
    @State private var replyingTo: Message?
    @State private var editing: Message?
    @State private var pending: [Message.Attachment] = []
    @State private var uploading = false
    @State private var dropping = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Space.xs) {
                    if model.loaded && model.messages.isEmpty {
                        EmptyNote(text: "No messages yet.", symbol: "bubble.left.and.bubble.right").padding(.top, 120)
                    }
                    ForEach(Array(model.messages.enumerated()), id: \.element.id) { i, m in
                        if i == 0 || gap(model.messages[i - 1], m) {
                            Text(stamp(m.createdAt)).textStyle(.tag, medium: true, color: .mutedText)
                                .padding(.top, Space.l).padding(.bottom, Space.line)
                        }
                        MessageBubble(message: m, onReplyTap: { id in withAnimation { proxy.scrollTo(id, anchor: .center) } })
                            .id(m.id)
                            .contextMenu { menu(m) }
                        if m.id == lastUnanswered?.id {
                            Text(deliveredLine).textStyle(.tag, color: .mutedText)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.top, Space.xs)
                        }
                    }
                }
                .frame(maxWidth: Size.readingWidth)
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.l)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.messages.count) { _, _ in
                if let last = model.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
        .background(Color.page)
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.strokeStrong, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(Space.m).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { for url in urls { await attach(url) } }
            return true
        } isTargeted: { dropping = $0 }
        .navigationTitle("Messages")
        .navigationSubtitle("With Claude")
        .loads { await model.load() }
        .task {
            // New replies show up without leaving the page.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(45))
                await model.load()
            }
        }
        .onAppear { focused = true }
    }

    private func gap(_ a: Message, _ b: Message) -> Bool {
        guard let x = Stamp.date(a.createdAt), let y = Stamp.date(b.createdAt) else { return false }
        return y.timeIntervalSince(x) > 3600
    }

    private func stamp(_ s: String) -> String {
        guard let d = Stamp.date(s) else { return "" }
        let time = d.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(d) { return "Today \(time)" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday \(time)" }
        return "\(d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(time)"
    }

    private var lastUnanswered: Message? {
        guard let last = model.messages.last(where: { $0.unsent != true }), last.mine, last.answered != true else { return nil }
        return last
    }

    private var deliveredLine: String {
        guard let next = Stamp.date(model.nextCheckIn) else { return "Delivered" }
        let time = next.formatted(.dateTime.hour().minute()).lowercased().replacingOccurrences(of: ":00", with: "").replacingOccurrences(of: " ", with: "")
        let day = Calendar.current.isDateInToday(next) ? "" : Calendar.current.isDateInTomorrow(next) ? " tomorrow" : " " + next.formatted(.dateTime.weekday(.wide))
        return "Delivered · Claude reads it at \(time)\(day)"
    }

    @ViewBuilder
    private func menu(_ m: Message) -> some View {
        if m.unsent != true {
            Button("Reply", systemImage: "arrowshape.turn.up.left") { replyingTo = m; editing = nil; focused = true }
            if !m.text.isEmpty { Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(m.text) } }
            if m.mine {
                if !m.text.isEmpty {
                    Button("Edit", systemImage: "pencil") { editing = m; replyingTo = nil; draft = m.text; focused = true }
                }
                Button("Unsend", systemImage: "arrow.uturn.backward", role: .destructive) { model.unsend(m) }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let r = replyingTo ?? editing {
                HStack(spacing: Space.s) {
                    Rectangle().fill(Color.strokeStrong).frame(width: 2, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(editing != nil ? "Editing" : "Replying to \(r.mine ? "yourself" : "Claude")").textStyle(.tag, medium: true, color: .mutedText)
                        Text(r.text.isEmpty ? "Attachment" : r.text).textStyle(.meta, color: .subtleText).lineLimit(1)
                    }
                    Spacer()
                    Button { replyingTo = nil; if editing != nil { editing = nil; draft = "" } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.icon)
                        .help("Cancel")
                }
                .padding(.horizontal, Space.s)
            }
            if !pending.isEmpty || uploading {
                HStack(spacing: Space.s) {
                    ForEach(pending) { a in
                        HStack(spacing: Space.xs) {
                            if a.kind == "image" {
                                RemoteImage(path: a.thumb ?? a.url, contentMode: .fill).frame(width: 28, height: 28).clipShape(.rect(cornerRadius: 6))
                            } else {
                                Image(systemName: "doc").foregroundStyle(Color.icon)
                            }
                            Text(a.name).textStyle(.meta, color: .text).lineLimit(1).frame(maxWidth: 160)
                            Button { pending.removeAll { $0.id == a.id } } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).foregroundStyle(Color.icon).font(.icon(.meta))
                        }
                        .padding(.horizontal, Space.s)
                        .frame(height: 36)
                        .background(Color.raised, in: .rect(cornerRadius: Radius.tile))
                    }
                    if uploading { ProgressView().controlSize(.small) }
                }
            }
            HStack(alignment: .bottom, spacing: Space.s) {
                Button(action: pickFiles) {
                    Image(systemName: "plus").font(.icon(.row)).frame(width: 36, height: 36).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink)
                .glassEffect(.regular.interactive(), in: .circle)
                .help("Attach a picture or file")

                HStack(alignment: .bottom, spacing: Space.xs) {
                    TextField(editing != nil ? "Edit message" : "Message Claude", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.geist(.body))
                        .lineLimit(1...8)
                        .focused($focused)
                        .onSubmit(send)
                        .padding(.vertical, Space.s)
                        .padding(.leading, Space.m)
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.icon(.meta, weight: .medium))
                            .foregroundStyle(Color.onSolid)
                            .frame(width: 28, height: 28)
                            .background(canSend ? Color.ink : Color.disabled, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .padding(Space.xs)
                    .help("Send (Return)")
                }
                .glassEffect(.regular, in: .rect(cornerRadius: Radius.bubble))
            }
        }
        .frame(maxWidth: Size.readingWidth)
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.l)
        .padding(.top, Space.s)
        .frame(maxWidth: .infinity)
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pending.isEmpty }

    private func send() {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = editing {
            if !text.isEmpty { model.edit(m, text: text) }
            editing = nil
        } else {
            model.send(text: text, attachments: pending, replyTo: replyingTo)
        }
        draft = ""
        pending = []
        replyingTo = nil
        Haptics.tap()
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { for url in urls { await attach(url) } }
    }

    /// Pictures are shrunk to 2000 px first; other files go as they are.
    private func attach(_ url: URL) async {
        uploading = true
        defer { uploading = false }
        let type = UTType(filenameExtension: url.pathExtension)
        var data: Data?, mime = type?.preferredMIMEType ?? "application/octet-stream", name = url.lastPathComponent
        if type?.conforms(to: .image) == true, type != .gif, let jpeg = Pictures.jpeg(url, side: 2000) {
            data = jpeg
            mime = "image/jpeg"
            name = url.deletingPathExtension().lastPathComponent + ".jpg"
        } else {
            data = try? Data(contentsOf: url)
        }
        guard let data, let a = await model.upload(data, name: name, type: mime) else { return }
        pending.append(a)
    }
}

/// One message: a bubble with its text, pictures, files, and a link to what it's about.
struct MessageBubble: View {
    var message: Message
    var onReplyTap: (String) -> Void
    @Environment(AppModel.self) private var app

    private var mine: Bool { message.mine }

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 80) }
            VStack(alignment: mine ? .trailing : .leading, spacing: Space.xs) {
                if let r = message.replyTo {
                    Button { onReplyTap(r.id) } label: {
                        HStack(spacing: Space.xs) {
                            Image(systemName: "arrowshape.turn.up.left").font(.icon(.meta))
                            Text(r.unavailable == true ? "Message unsent" : (r.snippet ?? "")).lineLimit(1)
                        }
                        .textStyle(.meta, color: .mutedText)
                    }
                    .buttonStyle(.plain)
                }
                if message.unsent == true {
                    Text(mine ? "You unsent a message" : "Message unsent").textStyle(.preview, color: .mutedText).italic()
                        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                        .overlay(RoundedRectangle(cornerRadius: Radius.bubble).strokeBorder(Color.stroke, lineWidth: 1))
                } else {
                    ForEach(message.attachments) { a in attachment(a) }
                    if !message.text.isEmpty {
                        Text(Markdown.inline(message.text))
                            .font(.geist(.body))
                            .foregroundStyle(mine ? Color.onSolid : Color.text)
                            .tint(mine ? Color.onSolid : Color.ink)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, Space.s)
                            .background(mine ? Color.ink : Color.muted, in: .rect(cornerRadius: Radius.bubble))
                            .opacity(message.sending == true ? 0.6 : 1)
                    }
                    if let link = message.link {
                        Button { app.open(type: link.type, id: link.id) } label: {
                            HStack(spacing: Space.xs) {
                                Image(systemName: symbol(link.type)).font(.icon(.meta))
                                Text(link.title ?? link.type.capitalized).lineLimit(1)
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium))
                            }
                            .textStyle(.meta, medium: true, color: .text)
                            .padding(.horizontal, Space.row)
                            .frame(height: 28)
                            .background(Color.card, in: .capsule)
                            .overlay(Capsule().strokeBorder(Color.stroke, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    if message.editedAt != nil {
                        Text("Edited").textStyle(.tag, color: .mutedText)
                    }
                }
            }
            if !mine { Spacer(minLength: 80) }
        }
    }

    private func symbol(_ type: String) -> String {
        switch type {
        case "task": "checkmark.circle"
        case "note": "square.and.pencil"
        case "document": "doc.text"
        case "project": "folder"
        default: "link"
        }
    }

    @ViewBuilder
    private func attachment(_ a: Message.Attachment) -> some View {
        if a.kind == "image" {
            let ratio = CGFloat((a.height ?? 3) / max(a.width ?? 4, 1))
            Button { Files.open(a) } label: {
                RemoteImage(path: a.thumb ?? a.url, contentMode: .fill)
                    .frame(width: 280, height: min(360, max(120, 280 * ratio)))
                    .clipShape(.rect(cornerRadius: Radius.bubble))
            }
            .buttonStyle(.plain)
        } else {
            Button { Files.open(a) } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: a.kind == "video" ? "play.rectangle" : "doc").font(.icon(.bar)).foregroundStyle(Color.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).textStyle(.preview, medium: true, color: .ink).lineLimit(1)
                        if let b = a.bytes { Text(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)).textStyle(.tag, color: .mutedText) }
                    }
                }
                .padding(.horizontal, Space.m)
                .frame(height: 48)
                .background(Color.card, in: .rect(cornerRadius: Radius.container))
                .overlay(RoundedRectangle(cornerRadius: Radius.container).strokeBorder(Color.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }
}

/// Opens a file LukeOS stores: fetched with the sign-in, saved to a temporary place, opened in its own app.
@MainActor
enum Files {
    static func open(_ a: Message.Attachment) {
        Task {
            var req = LukeAPI.shared.request(String(a.url.dropFirst()))
            req.httpMethod = "GET"
            req.timeoutInterval = 300
            guard let data = try? await LukeAPI.shared.send(req) else { Toasts.shared.show("Couldn't open it."); return }
            let dir = FileManager.default.temporaryDirectory.appending(path: "LukeOS-\(a.id)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appending(path: a.name.replacingOccurrences(of: "/", with: "-"))
            try? data.write(to: url)
            NSWorkspace.shared.open(url)
        }
    }
}
