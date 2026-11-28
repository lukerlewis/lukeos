import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One note: a title and its text, formatted as it's typed, saved as it changes.
/// A page saved as HTML opens as the web page it is.
struct NotePage: View {
    var noteId: String
    @Environment(AppModel.self) private var app
    @State private var note: Note?
    @State private var title = ""
    @State private var text = ""
    @State private var saved = true
    @State private var failed = false
    @State private var loaded = false
    /// Made in this visit and never typed in: thrown away on leaving.
    @State private var startedEmpty = false
    @State private var saveTask: Task<Void, Never>?
    @State private var reading = false
    @State private var showComments = false
    @State private var folders: [Folder] = []
    @State private var store = TaskStore.shared
    @FocusState private var titleFocused: Bool

    private var input: Input { ["id": .string(noteId)] }

    var body: some View {
        Group {
            if let note {
                if note.isHTML {
                    WebFrame(path: "/notes/\(noteId)")
                } else {
                    editor(note)
                }
            } else if failed {
                EmptyNote(text: "Couldn't open this note.", symbol: "exclamationmark.triangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DelayedSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.page)
        .navigationTitle(title.isEmpty ? "Note" : title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if note?.isHTML == false {
                    Toggle(isOn: $reading) { Label("Read", systemImage: "eye") }
                        .help(reading ? "Back to writing" : "Read it formatted")
                    Button(action: addPicture) { Label("Add Picture", systemImage: "photo") }
                        .help("Add a picture")
                }
                Button { showComments.toggle() } label: { Label("Comments", systemImage: "bubble") }
                    .help("Comments")
                    .popover(isPresented: $showComments, arrowEdge: .bottom) {
                        ScrollView { CommentThreads(targetType: "note", targetId: noteId).padding(Space.xl) }
                            .frame(width: 380, height: 460)
                    }
                Menu { menu } label: { Label("More", systemImage: "ellipsis") }
            }
        }
        .loads { await load() }
        .onDisappear(perform: leave)
    }

    private func editor(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: $title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.geist(.title, medium: true))
                .tracking(LukeType.title.tracking)
                .foregroundStyle(Color.ink)
                .focused($titleFocused)
                .onChange(of: title) { _, _ in schedule() }
                .padding(.top, Space.xxl)
            HStack(spacing: Space.s) {
                if let p = note.project { ProjectChip(name: p.name, color: p.color) }
                if let f = note.folder { Tag(f.name, symbol: "folder") }
                ClaudeMark(madeBy: note.madeBy)
                if !saved { Text("Saving…").textStyle(.meta, color: .mutedText) }
            }
            .frame(minHeight: Space.chip)
            .padding(.top, Space.s)
            if reading {
                ScrollView {
                    MarkdownView(text: text) { line in
                        text = Markdown.toggleCheck(text, line: line)
                        schedule()
                    }
                    .padding(.vertical, Space.l)
                }
            } else {
                MarkdownEditor(text: $text)
                    .onChange(of: text) { _, _ in schedule() }
            }
        }
        .frame(maxWidth: Size.readingWidth, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Space.page)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var menu: some View {
        if let note {
            Button(note.pinned == true ? "Unpin" : "Pin", systemImage: "pin") {
                let on = !(note.pinned ?? false)
                self.note?.pinned = on
                change(["pinned": .bool(on)])
            }
            Menu("Move to Folder", systemImage: "folder") {
                Button("No Folder") { self.note?.folder = nil; change(["folderId": .null]) }
                ForEach(folders) { f in
                    Button(f.name) { self.note?.folder = FolderRef(id: f.id, name: f.name); change(["folderId": .string(f.id)]) }
                }
            }
            Menu("Project", systemImage: "square.stack") {
                Button("No Project") { self.note?.project = nil; change(["projectId": .null]) }
                ForEach(store.projects) { p in
                    Button(p.name) { self.note?.project = p.ref; change(["projectId": .string(p.id)]) }
                }
            }
            Divider()
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/notes/\(noteId)").absoluteString) }
            Button("Copy as Markdown", systemImage: "doc.on.doc") { Pasteboard.copy("# \(title)\n\n\(text)") }
            Button("Open on the Web", systemImage: "safari") { NSWorkspace.shared.open(LukeAPI.shared.fileURL("/notes/\(noteId)")) }
            AskClaudeButton(kind: "note", id: noteId, title: title.isEmpty ? "Untitled" : title)
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                saveTask?.cancel()
                self.note = nil
                Task { await Repo.change("delete_note", input) }
                Toasts.shared.show("Moved to Trash") {
                    Task {
                        await Repo.change("restore_from_trash", ["type": "note", "id": .string(noteId)])
                        NotificationCenter.default.post(name: .lukeOSRefresh, object: nil)
                    }
                }
                if !app.path.isEmpty { app.path.removeLast() }
            }
        }
    }

    // MARK: Loading and saving

    private func load() async {
        if note == nil, let cached = await Repo.cached("get_note", input, as: Note.self) { show(cached); loaded = true }
        do {
            let fresh = try await Repo.fetch("get_note", input, as: Note.self)
            // A change still waiting to be sent is newer than the server's copy.
            if await !Repo.hasPendingChange(for: "get_note", input) { show(fresh) }
            loaded = true
        } catch {
            if note == nil {
                if await Repo.hasPendingChange(for: "get_note", input) || Outbox.shared.items.contains(where: { $0.name == "create_note" && $0.input["id"]?.stringValue == noteId }) {
                    show(Note(id: noteId, title: "", format: "markdown", content: ""))
                } else {
                    failed = true
                }
            }
        }
        if note?.title.isEmpty == true, note?.content.isEmpty == true, saved {
            startedEmpty = true
            titleFocused = true
        }
        if folders.isEmpty { folders = (try? await Repo.fetch("list_folders", as: [Folder].self)) ?? [] }
    }

    private func show(_ n: Note) {
        // Never write over what's being typed.
        guard note == nil || saved else { return }
        note = n
        title = n.title
        text = n.content
    }

    private func schedule() {
        guard let note, !note.isHTML, title != note.title || text != note.content else { return }
        saved = false
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    private func save() async {
        guard var n = note else { return }
        let t = title, c = text
        var changes: Input = input
        if t != n.title { changes["title"] = .string(t) }
        if c != n.content { changes["content"] = .string(c) }
        guard changes.count > 1 else { saved = true; return }
        n.title = t
        n.content = c
        note = n
        await Repo.change("update_note", changes)
        await Repo.remember("get_note", input, n)
        if title == t && text == c { saved = true }
    }

    private func change(_ changes: Input) {
        Task {
            await Repo.change("update_note", input.merging(changes) { $1 })
            if let note { await Repo.remember("get_note", input, note) }
        }
    }

    private func leave() {
        saveTask?.cancel()
        guard let note, !note.isHTML else { return }
        let empty = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if startedEmpty && empty {
            Task {
                await Repo.change("delete_note", input)
                NotificationCenter.default.post(name: .lukeOSRefresh, object: nil)
            }
        } else if title != note.title || text != note.content {
            Task {
                await save()
                NotificationCenter.default.post(name: .lukeOSRefresh, object: nil)
            }
        }
    }

    /// Picks a picture, saves it to LukeOS (shrunk to 1600 px), and adds it to the end of the note.
    private func addPicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let jpeg = Pictures.jpeg(url, side: 1600) else { return }
        Task {
            struct Saved: Decodable { var markdown: String?; var url: String? }
            do {
                let s = try await Repo.create("save_image", ["data": .string(jpeg.base64EncodedString()), "mimeType": "image/jpeg"], as: Saved.self)
                let md = s.markdown ?? "![](\(s.url ?? ""))"
                text += (text.isEmpty || text.hasSuffix("\n\n") ? "" : text.hasSuffix("\n") ? "\n" : "\n\n") + md + "\n"
                schedule()
            } catch {
                Toasts.shared.show("Couldn't add the picture.")
            }
        }
    }
}

/// Shrinking pictures before they're sent.
enum Pictures {
    static func jpeg(_ url: URL, side: CGFloat) -> Data? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        return jpeg(image, side: side)
    }

    static func jpeg(_ image: NSImage, side: CGFloat) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let scale = min(1, side / max(w, h))
        let size = CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}
