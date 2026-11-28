import SwiftUI

/// ⌘K: go to any page, start something new, or search everything. Arrow keys and Return work throughout.
struct CommandMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @State private var selected = 0
    @FocusState private var focused: Bool

    struct Item: Identifiable {
        var id: String
        var title: String
        var detail: String?
        var symbol: String
        var group: String
        var color: String?
        var status: TaskStatus?
        var madeBy: MadeBy?
        var run: @MainActor () -> Void
    }

    private static let hitNames = ["task": "Tasks", "note": "Notes", "document": "Documents", "project": "Projects", "inspiration": "Inspiration", "card": "Cards", "entry": "Work archive"]
    private static let hitSymbols = ["task": "circle", "note": "square.and.pencil", "document": "doc.text", "project": "folder", "inspiration": "lightbulb", "card": "rectangle.on.rectangle", "entry": "archivebox"]

    private var items: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces)
        func matches(_ s: String) -> Bool { q.isEmpty || s.localizedCaseInsensitiveContains(q) }
        var out: [Item] = []
        let actions: [Item] = [
            Item(id: "new-task", title: "New task", detail: "⌘N", symbol: "plus", group: "Actions") { app.newTask = NewTaskDraft(base: LukeCommands.newTaskBase()) },
            Item(id: "new-note", title: "New note", detail: "⇧⌘N", symbol: "square.and.pencil", group: "Actions") { Task { await NotesModel.newNote(folder: nil, project: nil) } },
            Item(id: "new-doc", title: "New document", detail: "⌥⌘N", symbol: "doc.badge.plus", group: "Actions") { Task { await DocumentsModel.newDocument() } },
            Item(id: "new-project", title: "New project", symbol: "folder.badge.plus", group: "Actions") { app.showNewProject = true },
            Item(id: "ask-claude", title: q.isEmpty ? "Ask Claude" : "Ask Claude: \(q)", detail: "⌘J", symbol: "sparkle", group: "Actions") {
                app.claudeOpen = true
                if q.isEmpty { ClaudeSession.shared.focusComposer() } else { ClaudeSession.shared.send(q) }
            },
        ]
        out += actions.filter { $0.id == "ask-claude" ? true : matches($0.title) }
        if q.isEmpty {
            // Asking Claude sits last when nothing is typed.
            out.removeAll { $0.id == "ask-claude" }
            out.append(actions[4])
        }
        out += (Route.main + Route.more + [.projects, .trash]).filter { matches($0.label) }.map { r in
            Item(id: "go-\(r.label)", title: r.label, symbol: r.symbol, group: "Go to") { app.go(r) }
        }
        out += TaskStore.shared.projects.filter { matches($0.name) }.map { p in
            Item(id: "project-\(p.id)", title: p.name, symbol: "folder", group: "Projects", color: p.color) { app.go(.project(p.id)) }
        }
        if !q.isEmpty {
            for type in ["task", "note", "document", "inspiration", "card", "entry"] {
                out += hits.filter { $0.type == type }.map { h in
                    Item(id: "\(h.type)-\(h.id)", title: h.title.isEmpty ? "Untitled" : h.title, detail: h.snippet ?? h.project?.name,
                         symbol: Self.hitSymbols[type] ?? "doc", group: Self.hitNames[type] ?? type.capitalized,
                         status: type == "task" ? TaskStatus(rawValue: h.status ?? "") ?? .todo : nil, madeBy: h.madeBy) { app.open(type: h.type, id: h.id) }
                }
            }
            // With something typed, asking Claude goes to the end unless it's the only thing.
            if let i = out.firstIndex(where: { $0.id == "ask-claude" }), out.count > 1 { out.append(out.remove(at: i)) }
        }
        return out
    }

    var body: some View {
        let items = items
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                Image(systemName: "magnifyingglass").font(.icon(.bar)).foregroundStyle(Color.icon)
                TextField("Search or jump to…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.geist(.heading))
                    .focused($focused)
                    .onSubmit { run(items) }
                    .onKeyPress(.downArrow) { selected = min(selected + 1, max(items.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                if searching { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, Space.xl)
            .frame(height: 56)
            Hairline()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            if i == 0 || items[i - 1].group != item.group {
                                Text(item.group).textStyle(.tag, medium: true, color: .mutedText)
                                    .padding(.horizontal, Space.m).padding(.top, Space.m).padding(.bottom, Space.xs)
                            }
                            row(item, on: i == selected)
                                .id(item.id)
                                .onTapGesture { selected = i; run(items) }
                                .onHover { if $0 { selected = i } }
                        }
                        if items.isEmpty {
                            Text("Nothing found.").textStyle(.preview, color: .mutedText).padding(Space.xl)
                        }
                    }
                    .padding(Space.s)
                }
                .onChange(of: selected) { _, i in if items.indices.contains(i) { proxy.scrollTo(items[i].id) } }
            }
        }
        .frame(width: 640, height: 460)
        .background(Color.card)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = 0 }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = []; searching = false; return }
            searching = true
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = (try? await Repo.fetch("search", ["query": .string(q)], as: [SearchHit].self)) ?? []
            guard !Task.isCancelled else { return }
            hits = found
            searching = false
        }
    }

    private func row(_ item: Item, on: Bool) -> some View {
        HStack(spacing: Space.m) {
            Group {
                if let status = item.status {
                    StatusCircle(status: status, size: 15)
                } else if let color = item.color {
                    ProjectDot(color: color, size: 10)
                } else {
                    Image(systemName: item.symbol).font(.icon(.row)).foregroundStyle(Color.icon)
                }
            }
            .frame(width: Size.iconColumn)
            Text(item.title).textStyle(.control, color: .ink).lineLimit(1)
            ClaudeMark(madeBy: item.madeBy)
            Spacer(minLength: Space.m)
            if let d = item.detail, !d.isEmpty {
                Text(d).textStyle(.meta, color: .mutedText).lineLimit(1).frame(maxWidth: 260, alignment: .trailing)
            }
        }
        .padding(.horizontal, Space.m)
        .frame(height: 36)
        .background(on ? Color.selected : .clear, in: .rect(cornerRadius: Radius.tile))
        .contentShape(.rect)
    }

    private func run(_ items: [Item]) {
        guard items.indices.contains(selected) else { return }
        let item = items[selected]
        dismiss()
        // Let the sheet go before opening another one (a task, the new-task sheet).
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            item.run()
        }
    }
}
