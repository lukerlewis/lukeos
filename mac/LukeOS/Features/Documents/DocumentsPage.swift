import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum DocumentsModel {
    /// Makes an empty document and opens it for writing.
    static func newDocument(project: ProjectRef? = nil) async {
        struct Made: Decodable { var id: String }
        var input: Input = ["title": "Untitled", "content": ""]
        if let project { input["projectId"] = .string(project.id) }
        guard let made = try? await Repo.create("create_document", input, as: Made.self) else {
            Toasts.shared.show("Couldn't make a document. Are you online?")
            return
        }
        let app = AppModel.shared
        if case .project = app.route {} else if app.route != .documents { app.route = .documents }
        DocumentPage.startEditing = made.id
        app.push(.document(made.id))
    }
}

/// Documents: project chips, who made it, pinned ones as cards, then the list. A blue dot marks Claude's new ones.
struct DocumentsPage: View {
    @Environment(AppModel.self) private var app
    @State private var docs: [DocumentSummary] = []
    @State private var loaded = false
    @State private var filter = "all"
    @State private var query = ""
    @State private var picked: Set<String> = []

    private var shown: [DocumentSummary] {
        docs.filter {
            (filter == "all" || (filter == "claude") == ($0.madeBy?.isClaude ?? false))
                && (picked.isEmpty || picked.contains($0.project?.id ?? ""))
                && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ($0.excerpt ?? "").localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        PageScroll {
            ProjectChips(total: docs.count, counts: ProjectChips.count(docs) { $0.project }, picked: $picked)
            let pinned = query.isEmpty ? shown.filter { $0.pinned == true } : []
            let rest = shown.filter { $0.pinned != true || !query.isEmpty }
            if !pinned.isEmpty {
                PinnedRow(items: pinned.map { .init(id: $0.id, title: $0.title, excerpt: $0.excerpt, project: $0.project, madeBy: $0.madeBy, symbol: "doc.text") }) {
                    app.push(.document($0))
                }
            }
            if !loaded && docs.isEmpty {
                DelayedSpinner()
            } else if shown.isEmpty {
                EmptyNote(text: docs.isEmpty ? "No documents yet." : "No documents found.", symbol: "doc.text")
            } else if !rest.isEmpty {
                Card {
                    ForEach(Array(rest.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { Hairline() }
                        DocumentRow(doc: d) { app.push(.document(d.id)) }
                            .contextMenu { menu(d) }
                    }
                }
            }
        }
        .navigationTitle("Documents")
        .searchable(text: $query, placement: .toolbar, prompt: "Search documents")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Made by", selection: $filter) {
                    Text("All").tag("all")
                    Text("Me").tag("luke")
                    Text("Claude").tag("claude")
                }
                .pickerStyle(.segmented)
                .help("Who made it")
                Button { Task { await DocumentsModel.newDocument() } } label: { Label("New Document", systemImage: "plus") }
                    .help("New document (⌥⌘N)")
            }
        }
        .loads { await load() }
    }

    @ViewBuilder
    private func menu(_ d: DocumentSummary) -> some View {
        Button("Open", systemImage: "arrow.up.right.square") { app.push(.document(d.id)) }
        Button(d.pinned == true ? "Unpin" : "Pin", systemImage: "pin") {
            Task { await Repo.change("update_document", ["id": .string(d.id), "pinned": .bool(!(d.pinned ?? false))]); await load() }
        }
        Menu("Project", systemImage: "square.stack") {
            Button("No Project") { Task { await Repo.change("update_document", ["id": .string(d.id), "projectId": .null]); await load() } }
            ForEach(TaskStore.shared.projects) { p in
                Button(p.name) { Task { await Repo.change("update_document", ["id": .string(d.id), "projectId": .string(p.id)]); await load() } }
            }
        }
        Divider()
        Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/documents/\(d.id)").absoluteString) }
        AskClaudeButton(kind: "document", id: d.id, title: d.title)
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            withAnimation(Motion.snappy) { docs.removeAll { $0.id == d.id } }
            Task { await Repo.change("delete_document", ["id": .string(d.id)]) }
            Toasts.shared.show("Moved to Trash") {
                Task { await Repo.change("restore_from_trash", ["type": "document", "id": .string(d.id)]); await load() }
            }
        }
    }

    private func load() async {
        if docs.isEmpty, let c = await Repo.cached("list_documents", as: [DocumentSummary].self) { docs = c }
        if let f = try? await Repo.fetch("list_documents", as: [DocumentSummary].self) { docs = f }
        loaded = true
    }
}

struct DocumentRow: View {
    var doc: DocumentSummary
    var action: () -> Void

    var body: some View {
        HoverRow(action: action) {
            HStack(alignment: .top, spacing: Space.m) {
                Image(systemName: "doc.text").font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.iconColumn).padding(.top, 2)
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.line) {
                        if doc.isNew == true { UnreadDot() }
                        Text(doc.title.isEmpty ? "Untitled" : doc.title).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                        ClaudeMark(madeBy: doc.madeBy)
                    }
                    if let ex = doc.excerpt, !ex.isEmpty {
                        Text(ex).textStyle(.preview, color: .mutedText).lineLimit(1)
                    }
                }
                Spacer(minLength: Space.m)
                if let p = doc.project {
                    HStack(spacing: Space.xs) {
                        ProjectDot(color: p.color, size: 7)
                        Text(p.name).textStyle(.meta, color: .mutedText).lineLimit(1)
                    }
                }
                if let n = doc.openComments, n > 0 {
                    Label("\(n)", systemImage: "bubble").labelStyle(.titleAndIcon).textStyle(.meta, color: .mutedText)
                }
                Text(Stamp.relative(doc.updatedAt)).textStyle(.meta, color: .mutedText).frame(minWidth: 56, alignment: .trailing)
            }
            .padding(.horizontal, Space.inset)
            .padding(.vertical, Space.m)
        }
    }
}

/// A document as a sheet of paper: read it formatted, or switch to writing. Comments sit beside it.
struct DocumentPage: View {
    /// A document made a moment ago opens straight into writing.
    @MainActor static var startEditing: String?

    var documentId: String
    @Environment(AppModel.self) private var app
    @State private var doc: LukeDocument?
    @State private var failed = false
    @State private var editing = false
    @State private var title = ""
    @State private var text = ""
    @State private var saved = true
    @State private var saveTask: Task<Void, Never>?
    @State private var showComments = false
    @State private var exporting = false

    private var input: Input { ["id": .string(documentId)] }

    var body: some View {
        Group {
            if let doc {
                HStack(alignment: .top, spacing: 0) {
                    if editing { writer } else { reader(doc) }
                    if showComments {
                        Rectangle().fill(Color.hairline).frame(width: 1)
                        ScrollView { CommentThreads(targetType: "document", targetId: documentId).padding(Space.xl) }
                            .frame(width: 340)
                            .background(Color.card)
                            .transition(.move(edge: .trailing))
                    }
                }
            } else if failed {
                EmptyNote(text: "Couldn't open this document.", symbol: "exclamationmark.triangle").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DelayedSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.page)
        .animation(Motion.snappy, value: showComments)
        .navigationTitle(doc?.title ?? "Document")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $editing) { Label("Write", systemImage: "pencil") }
                    .help(editing ? "Done writing" : "Write")
                Toggle(isOn: $showComments) {
                    Label("Comments", systemImage: (doc?.openComments ?? 0) > 0 ? "bubble.fill" : "bubble")
                }
                .help("Comments")
                Menu {
                    Button("Export PDF…", systemImage: "arrow.down.doc") { Task { await exportPDF() } }
                    Button("Copy as Markdown", systemImage: "doc.on.doc") { Pasteboard.copy(text) }
                    Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/documents/\(documentId)").absoluteString) }
                    Button("Open on the Web", systemImage: "safari") { NSWorkspace.shared.open(LukeAPI.shared.fileURL("/documents/\(documentId)")) }
                    AskClaudeButton(kind: "document", id: documentId, title: doc?.title ?? "")
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        saveTask?.cancel()
                        Task { await Repo.change("delete_document", input); NotificationCenter.default.post(name: .lukeOSRefresh, object: nil) }
                        Toasts.shared.show("Moved to Trash") {
                            Task {
                                await Repo.change("restore_from_trash", ["type": "document", "id": .string(documentId)])
                                NotificationCenter.default.post(name: .lukeOSRefresh, object: nil)
                            }
                        }
                        if !app.path.isEmpty { app.path.removeLast() }
                    }
                } label: {
                    if exporting { ProgressView().controlSize(.small) } else { Label("More", systemImage: "ellipsis") }
                }
            }
        }
        .loads { await load() }
        .onChange(of: editing) { _, on in if !on { flush() } }
        .onDisappear(perform: flush)
    }

    private func reader(_ doc: LukeDocument) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.row) {
                HStack(spacing: Space.s) {
                    if let p = doc.project { ProjectChip(name: p.name, color: p.color) }
                    if doc.madeBy?.isClaude == true {
                        Label("By \(doc.madeBy?.name ?? "Claude")", systemImage: "sparkle").textStyle(.meta, color: .mutedText)
                    }
                    Spacer()
                    Text(Stamp.relative(doc.updatedAt)).textStyle(.meta, color: .mutedText)
                }
                // The first heading is the title on the page itself.
                if !text.hasPrefix("# ") {
                    Text(title).textStyle(.title, medium: true, color: .ink)
                }
                MarkdownView(text: text) { line in
                    text = Markdown.toggleCheck(text, line: line)
                    schedule()
                }
                .textSelection(.enabled)
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 48)
            .frame(maxWidth: 816, minHeight: 900, alignment: .topLeading)
            .background(Color.card, in: .rect(cornerRadius: Radius.tile))
            .overlay(RoundedRectangle(cornerRadius: Radius.tile).strokeBorder(Color.hairline, lineWidth: 1))
            .padding(Space.page)
            .frame(maxWidth: .infinity)
        }
    }

    private var writer: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: $title)
                .textFieldStyle(.plain)
                .font(.geist(.title, medium: true))
                .tracking(LukeType.title.tracking)
                .foregroundStyle(Color.ink)
                .onChange(of: title) { _, _ in schedule() }
                .padding(.top, Space.xxl)
            Text(saved ? " " : "Saving…").textStyle(.meta, color: .mutedText).padding(.top, Space.xs)
            MarkdownEditor(text: $text)
                .onChange(of: text) { _, _ in schedule() }
        }
        .frame(maxWidth: Size.readingWidth, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Space.page)
        .frame(maxWidth: .infinity)
    }

    private func load() async {
        if doc == nil, let c = await Repo.cached("get_document", input, as: LukeDocument.self) { show(c) }
        if let f = try? await Repo.fetch("get_document", input, as: LukeDocument.self) {
            if await !Repo.hasPendingChange(for: "get_document", input) { show(f) }
        } else if doc == nil {
            failed = true
        }
        if Self.startEditing == documentId {
            Self.startEditing = nil
            editing = true
        }
    }

    private func show(_ d: LukeDocument) {
        guard doc == nil || saved else { return }
        doc = d
        title = d.title
        text = d.content
    }

    private func schedule() {
        guard let doc, title != doc.title || text != doc.content else { return }
        saved = false
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    private func flush() {
        saveTask?.cancel()
        guard let doc, title != doc.title || text != doc.content else { return }
        Task { await save(); NotificationCenter.default.post(name: .lukeOSRefresh, object: nil) }
    }

    private func save() async {
        guard var d = doc else { return }
        let t = title, c = text
        var changes: Input = input
        if t != d.title { changes["title"] = .string(t.isEmpty ? "Untitled" : t) }
        if c != d.content { changes["content"] = .string(c) }
        guard changes.count > 1 else { saved = true; return }
        d.title = t
        d.content = c
        doc = d
        await Repo.change("update_document", changes)
        await Repo.remember("get_document", input, d)
        if title == t && text == c { saved = true }
    }

    /// The website makes the PDF (US Letter); the app saves it where Luke chooses.
    private func exportPDF() async {
        exporting = true
        defer { exporting = false }
        var req = LukeAPI.shared.request("api/documents/\(documentId)/pdf")
        req.httpMethod = "GET"
        guard !SharedConfig.isDemo, let data = try? await LukeAPI.shared.send(req) else {
            Toasts.shared.show("Couldn't make the PDF.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (doc?.title ?? "Document").replacingOccurrences(of: "/", with: "-") + ".pdf"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
