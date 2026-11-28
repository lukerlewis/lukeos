import SwiftUI

/// Notes and folders for one list (all notes, or one folder).
@MainActor @Observable
final class NotesModel {
    var notes: [NoteSummary] = []
    var folders: [Folder] = []
    var loaded = false
    let folder: Folder?

    init(folder: Folder?) { self.folder = folder }

    private var input: Input { folder.map { ["folderId": .string($0.id)] } ?? [:] }

    func load() async {
        if !loaded {
            if let c = await Repo.cached("list_notes", input, as: [NoteSummary].self) { notes = c }
            if folder == nil, let c = await Repo.cached("list_folders", as: [Folder].self) { folders = c }
        }
        if let f = try? await Repo.fetch("list_notes", input, as: [NoteSummary].self) { notes = f }
        if folder == nil, let f = try? await Repo.fetch("list_folders", as: [Folder].self) { folders = f }
        loaded = true
    }

    /// Makes an empty note (its id chosen here, so it works offline too) and opens it.
    @discardableResult
    static func newNote(folder: Folder?, project: ProjectRef?) async -> String {
        let id = UUID().uuidString.lowercased()
        var input: Input = ["id": .string(id), "title": "", "content": ""]
        if let folder { input["folderId"] = .string(folder.id) }
        if let project { input["projectId"] = .string(project.id) }
        await Repo.change("create_note", input)
        let app = AppModel.shared
        if case .project = app.route {} else if app.route != .notes { app.route = .notes }
        app.push(.note(id))
        return id
    }

    func setPinned(_ n: NoteSummary, _ on: Bool) {
        if let i = notes.firstIndex(of: n) { notes[i].pinned = on }
        Task { await Repo.change("update_note", ["id": .string(n.id), "pinned": .bool(on)]); await load() }
    }

    func move(_ n: NoteSummary, to folder: Folder?) {
        Task { await Repo.change("update_note", ["id": .string(n.id), "folderId": .optional(folder?.id)]); await load() }
    }

    func setProject(_ n: NoteSummary, _ p: Project?) {
        Task { await Repo.change("update_note", ["id": .string(n.id), "projectId": .optional(p?.id)]); await load() }
    }

    func delete(_ n: NoteSummary) {
        withAnimation(Motion.snappy) { notes.removeAll { $0.id == n.id } }
        Task { await Repo.change("delete_note", ["id": .string(n.id)]) }
        Toasts.shared.show("Moved to Trash") { [weak self] in
            Task {
                await Repo.change("restore_from_trash", ["type": "note", "id": .string(n.id)])
                await self?.load()
            }
        }
    }
}

/// Notes: project chips, pinned notes as cards, folders, then every note not in a folder.
struct NotesPage: View {
    var folder: Folder?
    @Environment(AppModel.self) private var app
    @State private var model: NotesModel
    @State private var picked: Set<String> = []
    @State private var query = ""
    @State private var found: [NoteSummary]?
    @State private var namingFolder = false
    @State private var renaming: Folder?
    @State private var folderName = ""

    init(folder: Folder?) {
        self.folder = folder
        _model = State(initialValue: NotesModel(folder: folder))
    }

    private var filtered: [NoteSummary] {
        (found ?? model.notes).filter { picked.isEmpty || picked.contains($0.project?.id ?? "") }
    }
    private var pinned: [NoteSummary] { found == nil ? filtered.filter { $0.pinned == true } : [] }
    private var loose: [NoteSummary] {
        found != nil ? filtered : filtered.filter { $0.pinned != true && (folder != nil || $0.folder == nil) }
    }
    private var folders: [Folder] {
        found == nil && folder == nil ? model.folders.filter { picked.isEmpty || picked.contains($0.project?.id ?? "") } : []
    }

    var body: some View {
        PageScroll {
            if folder == nil {
                ProjectChips(total: model.notes.count, counts: ProjectChips.count(model.notes) { $0.project }, picked: $picked)
            }
            if !pinned.isEmpty {
                PinnedRow(items: pinned.map { .init(id: $0.id, title: $0.displayTitle, excerpt: $0.excerpt, project: $0.project, madeBy: $0.madeBy) }) {
                    app.push(.note($0))
                }
            }
            if !folders.isEmpty {
                Card {
                    ForEach(Array(folders.enumerated()), id: \.element.id) { i, f in
                        if i > 0 { Hairline() }
                        HoverRow(action: { app.push(.folder(f)) }) {
                            HStack(spacing: Space.m) {
                                Image(systemName: "folder").font(.icon(.row)).foregroundStyle(Color.icon)
                                Text(f.name).textStyle(.control, medium: true, color: .ink)
                                if let p = f.project { Tag(p.name, dot: Color.project(p.color)) }
                                Spacer()
                                Text("\(f.noteCount ?? 0)").textStyle(.meta, color: .mutedText)
                                Image(systemName: "chevron.right").font(.icon(.meta)).foregroundStyle(Color.icon)
                            }
                            .padding(.horizontal, Space.inset)
                            .frame(minHeight: 46)
                        }
                        .contextMenu { folderMenu(f) }
                        .dropDestination(for: String.self) { ids, _ in
                            for id in ids { if let n = model.notes.first(where: { $0.id == id }) { model.move(n, to: f) } }
                            return true
                        }
                    }
                }
            }
            if !model.loaded && model.notes.isEmpty {
                DelayedSpinner()
            } else if loose.isEmpty && pinned.isEmpty && folders.isEmpty {
                EmptyNote(text: found != nil ? "No notes found." : "No notes yet.", symbol: "square.and.pencil")
            } else if !loose.isEmpty {
                Card {
                    ForEach(Array(loose.enumerated()), id: \.element.id) { i, n in
                        if i > 0 { Hairline() }
                        NoteRow(note: n, showFolder: found != nil) { app.push(.note(n.id)) }
                            .draggable(n.id)
                            .contextMenu { noteMenu(n) }
                    }
                }
            }
        }
        .navigationTitle(folder?.name ?? "Notes")
        .searchable(text: $query, placement: .toolbar, prompt: "Search notes")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { found = nil; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            var input: Input = ["search": .string(q)]
            if let folder { input["folderId"] = .string(folder.id) }
            if let f = try? await Repo.fetch("list_notes", input, as: [NoteSummary].self), !Task.isCancelled { found = f }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if folder == nil {
                    Button { folderName = ""; namingFolder = true } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                        .help("New folder")
                }
                Button { Task { await NotesModel.newNote(folder: folder, project: nil) } } label: { Label("New Note", systemImage: "square.and.pencil") }
                    .help("New note (⇧⌘N)")
            }
        }
        .alert("New folder", isPresented: $namingFolder) {
            TextField("Name", text: $folderName)
            Button("Create") {
                let n = folderName.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                Task { await Repo.change("create_folder", ["name": .string(n)]); await model.load() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename folder", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $folderName)
            Button("Save") {
                let n = folderName.trimmingCharacters(in: .whitespaces)
                guard let f = renaming, !n.isEmpty else { return }
                Task { await Repo.change("update_folder", ["id": .string(f.id), "name": .string(n)]); await model.load() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .loads { await model.load() }
    }

    @ViewBuilder
    private func noteMenu(_ n: NoteSummary) -> some View {
        Button("Open", systemImage: "arrow.up.right.square") { app.push(.note(n.id)) }
        Button(n.pinned == true ? "Unpin" : "Pin", systemImage: "pin") { model.setPinned(n, !(n.pinned ?? false)) }
        Menu("Move to Folder", systemImage: "folder") {
            Button("No Folder") { model.move(n, to: nil) }
            ForEach(model.folders) { f in Button(f.name) { model.move(n, to: f) } }
        }
        Menu("Project", systemImage: "square.stack") {
            Button("No Project") { model.setProject(n, nil) }
            ForEach(TaskStore.shared.projects) { p in Button(p.name) { model.setProject(n, p) } }
        }
        Divider()
        Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/notes/\(n.id)").absoluteString) }
        AskClaudeButton(kind: "note", id: n.id, title: n.displayTitle)
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { model.delete(n) }
    }

    @ViewBuilder
    private func folderMenu(_ f: Folder) -> some View {
        Button("Open", systemImage: "arrow.up.right.square") { app.push(.folder(f)) }
        Button("Rename…", systemImage: "pencil") { folderName = f.name; renaming = f }
        Menu("Project", systemImage: "square.stack") {
            Button("No Project") { Task { await Repo.change("update_folder", ["id": .string(f.id), "projectId": .null]); await model.load() } }
            ForEach(TaskStore.shared.projects) { p in
                Button(p.name) { Task { await Repo.change("update_folder", ["id": .string(f.id), "projectId": .string(p.id)]); await model.load() } }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            Task { await Repo.change("delete_folder", ["id": .string(f.id)]); await model.load() }
        }
    }
}

/// A note in a list: its title, a line of its text, its project, and when it changed.
struct NoteRow: View {
    var note: NoteSummary
    var showFolder = false
    var action: () -> Void

    var body: some View {
        HoverRow(action: action) {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.xs) {
                        Text(note.displayTitle).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                        ClaudeMark(madeBy: note.madeBy)
                    }
                    if let ex = note.excerpt, !ex.isEmpty {
                        Text(ex).textStyle(.preview, color: .mutedText).lineLimit(1)
                    }
                    if note.project != nil || (showFolder && note.folder != nil) {
                        HStack(spacing: Space.s) {
                            if let p = note.project {
                                HStack(spacing: Space.xs) {
                                    ProjectDot(color: p.color, size: 7)
                                    Text(p.name).textStyle(.meta, color: .mutedText)
                                }
                            }
                            if showFolder, let f = note.folder { Tag(f.name, symbol: "folder") }
                        }
                        .padding(.top, 2)
                    }
                }
                Spacer(minLength: Space.m)
                Text(Stamp.relative(note.updatedAt)).textStyle(.meta, color: .mutedText)
            }
            .padding(.horizontal, Space.inset)
            .padding(.vertical, Space.m)
        }
    }
}
