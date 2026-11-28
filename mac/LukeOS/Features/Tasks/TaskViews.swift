import SwiftUI

/// Which columns a task table shows.
struct TaskColumns: Equatable {
    var effort = false
    var priority = true
    var project = true
    var list = false

    static let work = TaskColumns(effort: true)
    static let life = TaskColumns(effort: false, project: false)

    static let effortWidth: CGFloat = 112
    static let priorityWidth: CGFloat = 76
    static let projectWidth: CGFloat = 150
    static let listWidth: CGFloat = 96
    static let tickWidth: CGFloat = 40
}

/// The quiet header line of a task table: Focus type, Priority, Name, Project.
struct TaskTableHeader: View {
    var columns: TaskColumns

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: TaskColumns.tickWidth)
            if columns.effort { cell("Focus type").frame(width: TaskColumns.effortWidth, alignment: .leading) }
            if columns.priority { cell("Priority").frame(width: TaskColumns.priorityWidth, alignment: .leading) }
            cell("Name").frame(maxWidth: .infinity, alignment: .leading)
            if columns.list { cell("List").frame(width: TaskColumns.listWidth, alignment: .leading) }
            if columns.project { cell("Project").frame(width: TaskColumns.projectWidth, alignment: .leading) }
        }
        .frame(height: 30)
        .background(Color.raised)
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func cell(_ s: String) -> some View {
        Text(s).textStyle(.meta, color: .mutedText).padding(.horizontal, Space.s)
    }
}

/// One task as a table row: tick, focus type, priority, name, project. Click to open, right-click for everything.
struct TaskTableRow: View {
    var task: LukeTask
    var columns: TaskColumns
    @Environment(AppModel.self) private var app
    @State private var store = TaskStore.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button { store.toggle(task) } label: {
                StatusCircle(status: task.status)
                    .frame(width: TaskColumns.tickWidth, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(task.status == .done ? "Mark not done" : "Mark done")

            if columns.effort {
                Group { if let e = task.effort { FocusChip(effort: e) } }
                    .padding(.horizontal, Space.s)
                    .frame(width: TaskColumns.effortWidth, alignment: .leading)
            }
            if columns.priority {
                Group { if let p = task.priority { PriorityChip(priority: p) } }
                    .padding(.horizontal, Space.s)
                    .frame(width: TaskColumns.priorityWidth, alignment: .leading)
            }
            HStack(spacing: Space.s) {
                Text(task.title.isEmpty ? "Untitled" : task.title)
                    .textStyle(.control, color: task.status == .done ? .mutedText : .text)
                    .strikethrough(task.status == .done, color: .mutedText)
                    .lineLimit(2)
                if task.repeat != nil { Image(systemName: "repeat").help(Repeats.name(task.repeat ?? "")) }
                if task.notes?.isEmpty == false { Image(systemName: "text.alignleft").help("Has notes") }
                ClaudeMark(madeBy: task.madeBy)
                Spacer(minLength: Space.s)
                if let due = task.dueDate { DueLabel(due: due, today: app.today) }
            }
            .font(.icon(.meta))
            .foregroundStyle(Color.mutedText)
            .padding(.horizontal, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)

            if columns.list {
                Text(task.bucket.label).textStyle(.meta, color: .mutedText)
                    .padding(.horizontal, Space.s)
                    .frame(width: TaskColumns.listWidth, alignment: .leading)
            }
            if columns.project {
                Group { if let p = task.project { ProjectChip(name: p.name, color: p.color) } }
                    .padding(.horizontal, Space.s)
                    .frame(width: TaskColumns.projectWidth, alignment: .leading)
            }
        }
        .frame(minHeight: 40)
        .background(hovering ? Color.muted.opacity(0.55) : Color.clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { app.editingTask = task }
        .draggable(task.id) {
            Text(task.title).textStyle(.control, medium: true, color: .ink)
                .padding(.horizontal, Space.l).padding(.vertical, Space.s)
                .background(Color.card, in: .rect(cornerRadius: Radius.control))
        }
        .contextMenu { TaskMenu(task: task) }
    }
}

/// The right-click menu shared by every task.
struct TaskMenu: View {
    var task: LukeTask
    @State private var store = TaskStore.shared

    var body: some View {
        Button("Open", systemImage: "arrow.up.right.square") { AppModel.shared.editingTask = task }
        Button(task.status == .done ? "Mark Not Done" : "Mark Done", systemImage: "checkmark.circle") { store.toggle(task) }
        Divider()
        Picker(selection: Binding(get: { task.status }, set: { store.setStatus(task, $0) })) {
            ForEach(TaskStatus.allCases, id: \.self) { s in Text(s.label).tag(s) }
        } label: { Label("Status", systemImage: "circle.lefthalf.filled") }
        Picker(selection: Binding(get: { task.bucket }, set: { store.update(task.id, ["bucket": .string($0.rawValue)]) })) {
            ForEach(Bucket.allCases, id: \.self) { b in Text(b.label).tag(b) }
        } label: { Label("List", systemImage: "tray") }
        if task.area == .life {
            Picker(selection: Binding(get: { task.timeOfDay }, set: { store.update(task.id, ["timeOfDay": .string($0.rawValue)]) })) {
                ForEach(TimeOfDay.allCases, id: \.self) { t in Text(t.label).tag(t) }
            } label: { Label("Time of Day", systemImage: "sun.max") }
        } else {
            Picker(selection: Binding(get: { task.lane }, set: { store.update(task.id, ["lane": .string($0.rawValue)]) })) {
                ForEach(Lane.allCases, id: \.self) { l in Text(l.label).tag(l) }
            } label: { Label("Signal or Noise", systemImage: "dot.radiowaves.left.and.right") }
            Picker(selection: Binding(get: { task.effort }, set: { store.update(task.id, ["effort": .optional($0?.rawValue)]) })) {
                Text("None").tag(Effort?.none)
                ForEach(Effort.allCases, id: \.self) { e in Text(e.label).tag(Effort?.some(e)) }
            } label: { Label("Focus Type", systemImage: "scope") }
            Picker(selection: Binding(get: { task.project?.id ?? "" }, set: { store.update(task.id, ["projectId": $0.isEmpty ? .null : .string($0)]) })) {
                Text("No Project").tag("")
                ForEach(store.projects(in: .work)) { p in Text(p.name).tag(p.id) }
            } label: { Label("Project", systemImage: "folder") }
        }
        Picker(selection: Binding(get: { task.priority }, set: { store.update(task.id, ["priority": .optional($0?.rawValue)]) })) {
            Text("None").tag(Priority?.none)
            ForEach(Priority.allCases.reversed(), id: \.self) { p in Text(p.label).tag(Priority?.some(p)) }
        } label: { Label("Priority", systemImage: "flame") }
        Picker(selection: Binding(get: { task.area }, set: { store.update(task.id, ["area": .string($0.rawValue)]) })) {
            ForEach(Area.allCases, id: \.self) { a in Text(a.label).tag(a) }
        } label: { Label("Area", systemImage: "square.split.2x1") }
        Divider()
        Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/?task=\(task.id)").absoluteString) }
        AskClaudeButton(kind: "task", id: task.id, title: task.title)
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { store.delete(task) }
    }
}

/// "Add to Signal": type a task and press Return. Dates, repeats and lists typed in the name are picked out.
struct QuickAddRow: View {
    var placeholder: String
    var base: Input
    @State private var text = ""
    @State private var ignored: Set<String> = []
    @FocusState private var focused: Bool

    private var entry: SmartEntry { SmartEntry.parse(text, today: AppModel.shared.today, ignore: ignored) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 0) {
                Image(systemName: "plus")
                    .font(.icon(.row))
                    .foregroundStyle(Color.icon)
                    .frame(width: TaskColumns.tickWidth)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.geist(.control))
                    .foregroundStyle(Color.text)
                    .focused($focused)
                    .onSubmit(add)
                    .padding(.horizontal, Space.s)
            }
            if focused, !entry.matches.isEmpty {
                SmartChips(entry: entry) { ignored.insert($0.lowercased()) }
                    .padding(.leading, TaskColumns.tickWidth + Space.s)
            }
        }
        .padding(.vertical, Space.s)
        .frame(minHeight: 40)
        .animation(Motion.snappy, value: entry.matches.count)
    }

    private func add() {
        let e = entry
        guard !e.title.isEmpty else { return }
        var input = base
        input["title"] = .string(e.title)
        if let due = e.dueDate { input["dueDate"] = .string(due) }
        else if e.repeat != nil { input["dueDate"] = .string(AppModel.shared.today) }
        if let r = e.repeat { input["repeat"] = .string(r) }
        if let b = e.bucket { input["bucket"] = .string(b.rawValue) }
        else if e.dueDate != nil { input.removeValue(forKey: "bucket") }
        text = ""
        ignored = []
        focused = true
        Task { await TaskStore.shared.create(input) }
    }
}

/// The date, repeat and list picked out of a task name, each with an × to keep the words as words.
struct SmartChips: View {
    var entry: SmartEntry
    var onIgnore: (String) -> Void

    var body: some View {
        FlowRow(spacing: Space.line) {
            ForEach(entry.matches, id: \.text) { m in
                Button { onIgnore(m.text) } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: m.kind == .date ? "calendar" : m.kind == .repeat ? "repeat" : "tray")
                        Text(label(m))
                        Image(systemName: "xmark").font(.system(size: 8, weight: .medium))
                    }
                    .font(.geist(.tag, medium: true))
                    .foregroundStyle(Color.subtleText)
                    .padding(.horizontal, 7)
                    .frame(minHeight: Size.chip)
                    .background(Color.raised, in: .rect(cornerRadius: Radius.tag))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func label(_ m: SmartEntry.Match) -> String {
        switch m.kind {
        case .date: entry.dueDate.map { Day.friendly($0, today: AppModel.shared.today) } ?? m.text
        case .repeat: entry.repeat.map(Repeats.name) ?? m.text
        case .list: entry.bucket?.label ?? m.text
        }
    }
}

/// A card of tasks as a table, with a quick add row. Drop a task on it to move it here.
struct TaskCard: View {
    var title: String
    var symbol: String?
    var tasks: [LukeTask]
    var columns: TaskColumns
    /// What a task added here starts with. Nil hides the add row.
    var newTask: Input?
    /// What changes on a task dropped here.
    var dropChange: Input?
    var showHeader = true
    @State private var store = TaskStore.shared
    @State private var targeted = false

    var body: some View {
        Card {
            CardHeader(title, symbol: symbol, count: tasks.count)
            if showHeader && !tasks.isEmpty { TaskTableHeader(columns: columns) } else { Hairline() }
            ForEach(tasks) { task in
                TaskTableRow(task: task, columns: columns)
                Hairline()
            }
            if let newTask {
                QuickAddRow(placeholder: "Add to \(title)", base: newTask)
            } else if tasks.isEmpty {
                Text("Nothing here.").textStyle(.preview, color: .mutedText).padding(Space.l)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.strokeStrong, lineWidth: targeted ? 2 : 0))
        .dropDestination(for: String.self) { ids, _ in
            guard let dropChange else { return false }
            for id in ids { store.update(id, dropChange) }
            return true
        } isTargeted: { targeted = $0 && dropChange != nil }
        .animation(Motion.snappy, value: targeted)
    }
}

/// The board: Today, Tomorrow, This week and Later side by side (or To do, Doing, Done). Drag a card to move it.
struct BoardView: View {
    var tasks: [LukeTask]
    var byStatus = false
    var newTask: Input
    @State private var store = TaskStore.shared

    private var columns: [(id: String, title: String)] {
        byStatus ? TaskStatus.allCases.map { ($0.rawValue, $0.label) } : Bucket.allCases.map { ($0.rawValue, $0.label) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            ForEach(columns, id: \.id) { column in
                let here = store.sorted(tasks.filter { (byStatus ? $0.status.rawValue : $0.bucket.rawValue) == column.id })
                BoardColumnView(title: column.title, tasks: here, byStatus: byStatus, columnId: column.id,
                            newTask: newTask.merging([byStatus ? "status" : "bucket": .string(column.id)]) { $1 })
            }
        }
    }
}

private struct BoardColumnView: View {
    var title: String
    var tasks: [LukeTask]
    var byStatus: Bool
    var columnId: String
    var newTask: Input
    @State private var store = TaskStore.shared
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(title).textStyle(.control, medium: true, color: .ink)
                Text("\(tasks.count)").textStyle(.meta, color: .mutedText).rollingNumber(tasks.count)
                Spacer()
            }
            .padding(.horizontal, Space.xs)
            .padding(.bottom, Space.xs)
            ForEach(tasks) { task in BoardCard(task: task) }
            BoardAdd(base: newTask)
        }
        .padding(Space.row)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(targeted ? Color.selected : Color.muted.opacity(0.6), in: .rect(cornerRadius: Radius.card))
        .dropDestination(for: String.self) { ids, _ in
            for id in ids {
                guard let t = store.task(id) else { continue }
                if byStatus ? t.status.rawValue != columnId : t.bucket.rawValue != columnId {
                    store.update(id, [byStatus ? "status" : "bucket": .string(columnId)])
                }
            }
            return true
        } isTargeted: { targeted = $0 }
        .animation(Motion.snappy, value: targeted)
    }
}

private struct BoardCard: View {
    var task: LukeTask
    @Environment(AppModel.self) private var app
    @State private var store = TaskStore.shared

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            Button { store.toggle(task) } label: { StatusCircle(status: task.status, size: 16) }
                .buttonStyle(.plain)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: Space.line) {
                Text(task.title.isEmpty ? "Untitled" : task.title)
                    .textStyle(.control, color: task.status == .done ? .mutedText : .text)
                    .strikethrough(task.status == .done, color: .mutedText)
                    .fixedSize(horizontal: false, vertical: true)
                if task.project != nil || task.priority != nil || task.effort != nil || task.dueDate != nil {
                    FlowRow(spacing: Space.xs) {
                        if let p = task.project { ProjectChip(name: p.name, color: p.color) }
                        if let p = task.priority { PriorityChip(priority: p) }
                        if task.area == .work, let e = task.effort { FocusChip(effort: e) }
                        if let due = task.dueDate { DueLabel(due: due, today: app.today).frame(minHeight: Size.chip) }
                    }
                }
            }
            Spacer(minLength: 0)
            ClaudeMark(madeBy: task.madeBy)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.hairline, lineWidth: 1))
        .contentShape(.rect(cornerRadius: Radius.control))
        .onTapGesture { app.editingTask = task }
        .draggable(task.id)
        .contextMenu { TaskMenu(task: task) }
    }
}

private struct BoardAdd: View {
    var base: Input
    @State private var text = ""

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "plus").font(.icon(.meta)).foregroundStyle(Color.icon)
            TextField("Add a task", text: $text)
                .textFieldStyle(.plain)
                .font(.geist(.control))
                .onSubmit {
                    let e = SmartEntry.parse(text, today: AppModel.shared.today)
                    guard !e.title.isEmpty else { return }
                    var input = base
                    input["title"] = .string(e.title)
                    if let d = e.dueDate { input["dueDate"] = .string(d) }
                    if let r = e.repeat { input["repeat"] = .string(r) }
                    text = ""
                    Task { await TaskStore.shared.create(input) }
                }
        }
        .padding(.horizontal, Space.xs)
        .frame(height: 30)
    }
}
