import AppKit
import SwiftUI

/// Every project as a card: its colour, its name, and how much is left to do.
struct ProjectsPage: View {
    @Environment(AppModel.self) private var app
    @State private var store = TaskStore.shared

    var body: some View {
        PageScroll {
            if store.projects.isEmpty {
                EmptyNote(text: "No projects yet.", symbol: "folder")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: Space.m)], spacing: Space.m) {
                    ForEach(store.projects) { p in
                        Button { app.go(.project(p.id)) } label: { tile(p) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open", systemImage: "arrow.up.right.square") { app.go(.project(p.id)) }
                                Button("New Task", systemImage: "plus") { app.newTask = NewTaskDraft(base: ["projectId": .string(p.id), "area": "work"]) }
                                Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/projects/\(p.id)").absoluteString) }
                                AskClaudeButton(kind: "project", id: p.id, title: p.name)
                            }
                    }
                }
            }
        }
        .navigationTitle("Projects")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { app.showNewProject = true } label: { Label("New Project", systemImage: "plus") }
                    .help("New project")
            }
        }
        .loads { await store.refresh() }
    }

    private func tile(_ p: Project) -> some View {
        let open = p.openTasks ?? 0, done = p.doneTasks ?? 0
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                ProjectDot(color: p.color, size: 11)
                Text(p.name).textStyle(.heading, medium: true, color: .ink).lineLimit(1)
                Spacer()
            }
            ProgressView(value: Double(done), total: Double(max(open + done, 1)))
                .tint(Color.project(p.color))
            HStack {
                Text("\(open) open").textStyle(.meta, color: .mutedText)
                Spacer()
                Text("\(done) done").textStyle(.meta, color: .mutedText)
            }
        }
        .padding(Space.l)
        .background(Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
        .contentShape(.rect(cornerRadius: Radius.card))
    }
}

/// A project: List, Board, Notes, Inspiration and Links, as on the website.
struct ProjectPage: View {
    var projectId: String
    @Environment(AppModel.self) private var app
    @State private var project: ProjectDetail?
    @State private var failed = false
    @State private var links: [SavedLink] = []
    @State private var inspiration: [InspirationItem] = []
    @AppStorage("projectTab") private var tab = "list"
    @AppStorage("projectBoardBy") private var boardBy = "list"
    @State private var showDone = false
    @State private var addingLink = false
    @State private var linkURL = ""
    @State private var editingLink: SavedLink?
    @State private var linkTitle = ""
    @State private var linkNote = ""
    @State private var store = TaskStore.shared

    private var input: Input { ["id": .string(projectId)] }
    private var summary: Project? { store.projects.first { $0.id == projectId } }
    private var name: String { summary?.name ?? project?.name ?? "Project" }
    private var color: String { summary?.color ?? project?.color ?? "slate" }
    private var ref: ProjectRef { ProjectRef(id: projectId, name: name, color: color, hex: nil) }
    private var hasPipeline: Bool { project?.pipelineColumns?.isEmpty == false }

    /// The store's copy is newer for anything it holds (a tick made a second ago).
    private var tasks: [LukeTask] { (project?.tasks ?? []).map { store.task($0.id) ?? $0 } }
    private var newTask: Input { ["projectId": .string(projectId), "area": "work"] }

    var body: some View {
        Group {
            if tab == "board" && boardBy == "pipeline" && hasPipeline {
                WebFrame(path: "/projects/\(projectId)?view=board&by=pipeline").id(projectId)
            } else {
                PageScroll(width: tab == "board" ? 1400 : Size.pageWidth) {
                    if project == nil && !failed {
                        DelayedSpinner()
                    } else if failed && project == nil {
                        EmptyNote(text: "Couldn't open this project.", symbol: "exclamationmark.triangle")
                    } else {
                        switch tab {
                        case "board": BoardView(tasks: tasks.filter { showDone || $0.status != .done || boardBy == "status" }, byStatus: boardBy == "status", newTask: newTask)
                        case "notes": notes
                        case "inspiration": inspirationGrid
                        case "links": linkList
                        default: list
                        }
                    }
                }
            }
        }
        .navigationTitle(name)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    Text("List").tag("list")
                    Text("Board").tag("board")
                    Text("Notes").tag("notes")
                    Text("Inspiration").tag("inspiration")
                    Text("Links").tag("links")
                }
                .pickerStyle(.segmented)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if tab == "board" {
                    Picker("Columns", selection: $boardBy) {
                        Text("Lists").tag("list")
                        Text("Status").tag("status")
                        if hasPipeline { Text("Pipeline").tag("pipeline") }
                    }
                    .help("What the columns are")
                }
                if tab == "list" || tab == "board" {
                    Toggle(isOn: $showDone) { Label("Show Done", systemImage: "checkmark.circle") }
                        .help("Show done tasks")
                }
                Button(action: add) { Label("Add", systemImage: "plus") }
                    .help(tab == "links" ? "Add a link" : tab == "notes" ? "New note" : tab == "inspiration" ? "Add inspiration" : "New task")
            }
        }
        .alert("Add link", isPresented: $addingLink) {
            TextField("https://", text: $linkURL)
            Button("Add") {
                let url = linkURL.trimmingCharacters(in: .whitespaces)
                guard !url.isEmpty else { return }
                Task { await Repo.change("add_link", ["projectId": .string(projectId), "url": .string(url)]); await loadLinks() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Edit link", isPresented: Binding(get: { editingLink != nil }, set: { if !$0 { editingLink = nil } })) {
            TextField("Title", text: $linkTitle)
            TextField("Note", text: $linkNote)
            Button("Save") {
                guard let l = editingLink else { return }
                Task {
                    await Repo.change("update_link", ["id": .string(l.id), "title": .string(linkTitle), "note": .string(linkNote)])
                    await loadLinks()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .loads { await load() }
        .onChange(of: store.revision) { _, _ in Task { await load() } }
    }

    private func add() {
        switch tab {
        case "links":
            let pasted = NSPasteboard.general.string(forType: .string) ?? ""
            linkURL = pasted.hasPrefix("http") && !pasted.contains(" ") ? pasted : ""
            addingLink = true
        case "notes": Task { await NotesModel.newNote(folder: nil, project: ref) }
        case "inspiration": app.go(.inspiration)
        default: app.newTask = NewTaskDraft(base: newTask)
        }
    }

    private func load() async {
        if project == nil, let c = await Repo.cached("get_project", input, as: ProjectDetail.self) { project = c }
        if let f = try? await Repo.fetch("get_project", input, as: ProjectDetail.self) {
            project = f
            store.adopt(f.tasks)
        } else if project == nil {
            failed = true
        }
        await loadLinks()
        if let f = try? await Repo.fetch("list_inspiration", ["projectId": .string(projectId)], as: [InspirationItem].self) { inspiration = f }
    }

    private func loadLinks() async {
        if let f = try? await Repo.fetch("list_links", ["projectId": .string(projectId)], as: [SavedLink].self) { links = f }
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        let open = tasks.filter { $0.status != .done }
        ForEach(Bucket.allCases, id: \.self) { b in
            let here = open.filter { $0.bucket == b }.sorted(by: TaskStore.standardOrder)
            if !here.isEmpty || b == .today {
                TaskCard(title: b.label, tasks: here, columns: TaskColumns(effort: true, project: false),
                         newTask: newTask.merging(["bucket": .string(b.rawValue)]) { $1 },
                         dropChange: ["bucket": .string(b.rawValue)])
            }
        }
        if showDone {
            let done = tasks.filter { $0.status == .done }
            if !done.isEmpty {
                TaskCard(title: "Done", symbol: "checkmark.circle", tasks: done, columns: TaskColumns(effort: true, project: false))
            }
        }
    }

    // MARK: Notes

    @ViewBuilder
    private var notes: some View {
        let docs = project?.documents ?? []
        let notes = project?.notes ?? []
        let folders = project?.folders ?? []
        if docs.isEmpty && notes.isEmpty && folders.isEmpty {
            EmptyNote(text: "No notes yet.", symbol: "square.and.pencil")
        }
        if !folders.isEmpty {
            Card {
                ForEach(Array(folders.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { Hairline() }
                    HoverRow(action: { app.push(.folder(f)) }) {
                        HStack(spacing: Space.m) {
                            Image(systemName: "folder").font(.icon(.row)).foregroundStyle(Color.icon)
                            Text(f.name).textStyle(.control, medium: true, color: .ink)
                            Spacer()
                            Text("\(f.noteCount ?? 0)").textStyle(.meta, color: .mutedText)
                            Image(systemName: "chevron.right").font(.icon(.meta)).foregroundStyle(Color.icon)
                        }
                        .padding(.horizontal, Space.inset)
                        .frame(minHeight: 46)
                    }
                }
            }
        }
        if !notes.isEmpty {
            Card {
                CardHeader("Notes", symbol: "square.and.pencil", count: notes.count)
                ForEach(notes) { n in
                    Hairline()
                    NoteRow(note: n, showFolder: true) { app.push(.note(n.id)) }
                }
            }
        }
        if !docs.isEmpty {
            Card {
                CardHeader("Documents", symbol: "doc.text", count: docs.count)
                ForEach(docs) { d in
                    Hairline()
                    DocumentRow(doc: d) { app.push(.document(d.id)) }
                }
            }
        }
    }

    // MARK: Inspiration

    @ViewBuilder
    private var inspirationGrid: some View {
        if inspiration.isEmpty {
            EmptyNote(text: "No inspiration yet.", symbol: "lightbulb")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: Space.m)], spacing: Space.m) {
                ForEach(inspiration) { item in
                    Button { app.push(.inspiration(item.id)) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            if item.thumb != nil || item.image != nil {
                                Color.muted
                                    .frame(height: 150)
                                    .overlay { RemoteImage(path: item.thumb ?? item.image, contentMode: .fill) }
                                    .clipped()
                            }
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(item.title ?? item.body ?? item.site ?? "Untitled")
                                    .textStyle(.preview, medium: true, color: .ink).lineLimit(2).multilineTextAlignment(.leading)
                                if let site = item.site { Text(site).textStyle(.meta, color: .mutedText).lineLimit(1) }
                            }
                            .padding(Space.m)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(Color.card, in: .rect(cornerRadius: Radius.card))
                        .clipShape(.rect(cornerRadius: Radius.card))
                        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Links

    @ViewBuilder
    private var linkList: some View {
        if links.isEmpty {
            EmptyNote(text: "No links yet.", symbol: "link")
        } else {
            Card {
                ForEach(Array(links.enumerated()), id: \.element.id) { i, l in
                    if i > 0 { Hairline() }
                    HoverRow(action: { openInBrowser(l.url) }) {
                        HStack(spacing: Space.m) {
                            Image(systemName: l.pinned == true ? "pin.fill" : "link").font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.iconColumn)
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(l.title ?? l.url).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                                if let note = l.note, !note.isEmpty { Text(note).textStyle(.preview, color: .subtleText).lineLimit(2) }
                            }
                            Spacer(minLength: Space.m)
                            Text(l.site ?? URL(string: l.url)?.host() ?? "").textStyle(.meta, color: .mutedText).lineLimit(1)
                            Image(systemName: "arrow.up.right").font(.icon(.meta)).foregroundStyle(Color.icon)
                        }
                        .padding(.horizontal, Space.inset)
                        .padding(.vertical, Space.m)
                    }
                    .contextMenu {
                        Button("Open", systemImage: "arrow.up.right.square") { openInBrowser(l.url) }
                        Button("Copy Link", systemImage: "link") { Pasteboard.copy(l.url) }
                        Button(l.pinned == true ? "Unpin" : "Pin", systemImage: "pin") {
                            Task { await Repo.change("update_link", ["id": .string(l.id), "pinned": .bool(!(l.pinned ?? false))]); await loadLinks() }
                        }
                        Button("Edit…", systemImage: "pencil") { linkTitle = l.title ?? ""; linkNote = l.note ?? ""; editingLink = l }
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            withAnimation(Motion.snappy) { links.removeAll { $0.id == l.id } }
                            Task { await Repo.change("delete_link", ["id": .string(l.id)]) }
                        }
                    }
                }
            }
        }
    }
}
