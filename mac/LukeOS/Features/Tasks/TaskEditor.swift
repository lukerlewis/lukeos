import SwiftUI

/// A task, opened: its name, every field, its notes and its comments. Changes save as they're made.
struct TaskEditor: View {
    var taskId: String
    var fallback: LukeTask
    @Environment(\.dismiss) private var dismiss
    @State private var store = TaskStore.shared
    @State private var loaded: LukeTask?
    @State private var title = ""
    @State private var notes = ""
    @State private var notesTask: Task<Void, Never>?
    @FocusState private var titleFocused: Bool

    private var task: LukeTask { store.task(taskId) ?? loaded ?? fallback }
    private var today: String { AppModel.shared.today }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: Space.m) {
                Button { store.toggle(task) } label: { StatusCircle(status: task.status, size: 22) }
                    .buttonStyle(.plain)
                    .padding(.top, 3)
                TextField("Task name", text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.geist(.section, medium: true))
                    .tracking(LukeType.section.tracking)
                    .foregroundStyle(Color.ink)
                    .focused($titleFocused)
                    .onSubmit(saveTitle)
                ClaudeMark(madeBy: task.madeBy).padding(.top, 8)
            }
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.xxl)
            .padding(.bottom, Space.l)

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    fields
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionTitle(text: "Notes")
                        TextEditor(text: $notes)
                            .font(.geist(.body))
                            .foregroundStyle(Color.text)
                            .scrollContentBackground(.hidden)
                            .scrollDisabled(true)
                            .frame(minHeight: 96)
                            .padding(Space.s)
                            .background(Color.card, in: .rect(cornerRadius: Radius.field))
                            .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.stroke, lineWidth: 1))
                            .onChange(of: notes) { _, new in scheduleNotes(new) }
                    }
                    CommentThreads(targetType: "task", targetId: taskId)
                }
                .padding(.horizontal, Space.xxl)
                .padding(.bottom, Space.xl)
            }

            Hairline()
            HStack {
                Menu {
                    Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/?task=\(task.id)").absoluteString) }
                    AskClaudeButton(kind: "task", id: task.id, title: task.title)
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        store.delete(task)
                        dismiss()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .fixedSize()
                Spacer()
                Button("Done") { close() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Space.l)
        }
        .frame(width: 600)
        .frame(minHeight: 520, maxHeight: 760)
        .background(Color.page)
        .task {
            title = task.title
            notes = task.notes ?? ""
            if task.title.isEmpty { titleFocused = true }
            if let fresh = try? await Repo.fetch("get_task", ["id": .string(taskId)], as: LukeTask.self) {
                loaded = fresh
                if title.isEmpty { title = fresh.title }
                if notes.isEmpty { notes = fresh.notes ?? "" }
            }
        }
        .onDisappear {
            saveTitle()
            notesTask?.cancel()
            if notes != (task.notes ?? "") { store.update(taskId, ["notes": notes.isEmpty ? .null : .string(notes)]) }
        }
    }

    private var fields: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.l, verticalSpacing: Space.row) {
            row("Status", "circle.lefthalf.filled") {
                Picker("", selection: Binding(get: { task.status }, set: { store.setStatus(task, $0) })) {
                    ForEach(TaskStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            row("List", "tray") {
                Picker("", selection: Binding(get: { task.bucket }, set: { set("bucket", .string($0.rawValue)) })) {
                    ForEach(Bucket.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            row("Due", "calendar") {
                HStack(spacing: Space.s) {
                    if let due = task.dueDate {
                        DatePicker("", selection: Binding(get: { Day.toLocal(due) }, set: { set("dueDate", .string(Day.fromLocal($0))) }), displayedComponents: .date)
                            .labelsHidden().fixedSize()
                        Text(Day.friendly(due, today: today)).textStyle(.meta, medium: due < today, color: due < today ? .ink : .mutedText)
                        Button { set("dueDate", .null) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(Color.icon).help("No date")
                    } else {
                        Button("Today") { set("dueDate", .string(today)) }
                        Button("Tomorrow") { set("dueDate", .string(Day.add(today, days: 1))) }
                        Button("Next week") { set("dueDate", .string(Day.add(today, days: 7))) }
                    }
                }
                .controlSize(.small)
            }
            row("Repeat", "repeat") {
                Picker("", selection: Binding(get: { task.repeat ?? "" }, set: { new in
                    var change: Input = ["repeat": new.isEmpty ? .null : .string(new)]
                    if !new.isEmpty, task.dueDate == nil { change["dueDate"] = .string(today) }
                    store.update(taskId, change)
                })) {
                    Text("Never").tag("")
                    ForEach(Repeats.named, id: \.0) { Text($0.1).tag($0.0) }
                    if let r = task.repeat, !Repeats.named.contains(where: { $0.0 == r }) { Text(Repeats.name(r)).tag(r) }
                }
                .labelsHidden().fixedSize()
            }
            row("Priority", "flame") {
                Picker("", selection: Binding(get: { task.priority }, set: { set("priority", .optional($0?.rawValue)) })) {
                    Text("None").tag(Priority?.none)
                    ForEach(Priority.allCases, id: \.self) { Text($0.label).tag(Priority?.some($0)) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            row("Area", "square.split.2x1") {
                Picker("", selection: Binding(get: { task.area }, set: { set("area", .string($0.rawValue)) })) {
                    ForEach(Area.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if task.area == .work {
                row("Focus type", "scope") {
                    Picker("", selection: Binding(get: { task.effort }, set: { set("effort", .optional($0?.rawValue)) })) {
                        Text("None").tag(Effort?.none)
                        ForEach(Effort.allCases, id: \.self) { Text($0.label).tag(Effort?.some($0)) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                row("Lane", "dot.radiowaves.left.and.right") {
                    Picker("", selection: Binding(get: { task.lane }, set: { set("lane", .string($0.rawValue)) })) {
                        ForEach(Lane.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                row("Project", "folder") {
                    Picker("", selection: Binding(get: { task.project?.id ?? "" }, set: { set("projectId", $0.isEmpty ? .null : .string($0)) })) {
                        Text("No project").tag("")
                        ForEach(store.projects(in: .work)) { p in Text(p.name).tag(p.id) }
                    }
                    .labelsHidden().fixedSize()
                }
            } else {
                row("Time of day", "sun.max") {
                    Picker("", selection: Binding(get: { task.timeOfDay }, set: { set("timeOfDay", .string($0.rawValue)) })) {
                        ForEach(TimeOfDay.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
        }
    }

    private func row<C: View>(_ label: String, _ symbol: String, @ViewBuilder content: () -> C) -> some View {
        GridRow {
            Label(label, systemImage: symbol)
                .font(.geist(.preview))
                .foregroundStyle(Color.mutedText)
                .frame(width: 110, alignment: .leading)
            content()
        }
    }

    private func set(_ key: String, _ value: JSON) { store.update(taskId, [key: value]) }

    private func saveTitle() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != task.title else { return }
        store.update(taskId, ["title": .string(t)])
    }

    private func scheduleNotes(_ value: String) {
        notesTask?.cancel()
        notesTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, value != (task.notes ?? "") else { return }
            store.update(taskId, ["notes": value.isEmpty ? .null : .string(value)])
        }
    }

    private func close() {
        saveTitle()
        dismiss()
    }
}

/// ⌘N: a new task. Type its name (dates and repeats are picked out), choose a few things, press Return.
struct NewTaskSheet: View {
    var base: Input
    @Environment(\.dismiss) private var dismiss
    @State private var store = TaskStore.shared
    @State private var text = ""
    @State private var ignored: Set<String> = []
    @State private var area: Area = .work
    @State private var bucket: Bucket = .today
    @State private var priority: Priority?
    @State private var effort: Effort?
    @State private var projectId = ""
    @State private var timeOfDay: TimeOfDay = .day
    @FocusState private var focused: Bool

    private var entry: SmartEntry { SmartEntry.parse(text, today: AppModel.shared.today, ignore: ignored) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            TextField("New task", text: $text)
                .textFieldStyle(.plain)
                .font(.geist(.section, medium: true))
                .foregroundStyle(Color.ink)
                .focused($focused)
                .onSubmit(add)
            if !entry.matches.isEmpty {
                SmartChips(entry: entry) { ignored.insert($0.lowercased()) }
            }
            HStack(spacing: Space.s) {
                Picker("", selection: $area) {
                    ForEach(Area.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("List", selection: $bucket) {
                    ForEach(Bucket.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden().fixedSize()
                Picker("Priority", selection: $priority) {
                    Text("No priority").tag(Priority?.none)
                    ForEach(Priority.allCases.reversed(), id: \.self) { Text($0.label).tag(Priority?.some($0)) }
                }
                .labelsHidden().fixedSize()
                if area == .work {
                    Picker("Focus type", selection: $effort) {
                        Text("No focus type").tag(Effort?.none)
                        ForEach(Effort.allCases, id: \.self) { Text($0.label).tag(Effort?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                    Picker("Project", selection: $projectId) {
                        Text("No project").tag("")
                        ForEach(store.projects(in: .work)) { p in Text(p.name).tag(p.id) }
                    }
                    .labelsHidden().fixedSize()
                } else {
                    Picker("Time of day", selection: $timeOfDay) {
                        ForEach(TimeOfDay.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .controlSize(.small)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add task", action: add)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(entry.title.isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 640)
        .onAppear {
            area = base["area"]?.stringValue.flatMap(Area.init(rawValue:)) ?? AppModel.shared.area
            bucket = base["bucket"]?.stringValue.flatMap(Bucket.init(rawValue:)) ?? .today
            projectId = base["projectId"]?.stringValue ?? ""
            timeOfDay = base["timeOfDay"]?.stringValue.flatMap(TimeOfDay.init(rawValue:)) ?? .day
            focused = true
        }
    }

    private func add() {
        let e = entry
        guard !e.title.isEmpty else { return }
        var input = base
        input["title"] = .string(e.title)
        input["area"] = .string(area.rawValue)
        input["bucket"] = .string((e.bucket ?? bucket).rawValue)
        if let due = e.dueDate {
            input["dueDate"] = .string(due)
            if e.bucket == nil, bucket == .today { input.removeValue(forKey: "bucket") }
        } else if e.repeat != nil { input["dueDate"] = .string(AppModel.shared.today) }
        if let r = e.repeat { input["repeat"] = .string(r) }
        if let p = priority { input["priority"] = .string(p.rawValue) }
        if area == .work {
            if let ef = effort { input["effort"] = .string(ef.rawValue) }
            if !projectId.isEmpty { input["projectId"] = .string(projectId) } else { input.removeValue(forKey: "projectId") }
        } else {
            input["timeOfDay"] = .string(timeOfDay.rawValue)
            input.removeValue(forKey: "projectId")
        }
        dismiss()
        Task { await TaskStore.shared.create(input) }
    }
}

/// Comment threads on a task, note or document, with replies. "@claude" in a comment asks Claude.
struct CommentThreads: View {
    var targetType: String
    var targetId: String
    @State private var threads: [Comment] = []
    @State private var draft = ""
    @State private var replyingTo: String?
    @State private var reply = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle(text: "Comments")
            ForEach(threads) { c in
                VStack(alignment: .leading, spacing: Space.s) {
                    bubble(c, root: true)
                    ForEach(c.replies ?? []) { r in bubble(r, root: false).padding(.leading, Space.xl) }
                    if replyingTo == c.id {
                        HStack {
                            TextField("Reply", text: $reply).fieldBox().onSubmit { send(reply: c) }
                            Button("Reply") { send(reply: c) }.disabled(reply.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .padding(.leading, Space.xl)
                    }
                }
                .padding(Space.m)
                .background(Color.card, in: .rect(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.hairline, lineWidth: 1))
                .opacity(c.resolved == true ? 0.6 : 1)
                .contextMenu {
                    Button("Reply", systemImage: "arrowshape.turn.up.left") { replyingTo = c.id; reply = "" }
                    Button(c.resolved == true ? "Reopen" : "Resolve", systemImage: "checkmark.circle") {
                        Task {
                            await Repo.change("resolve_comment", ["id": .string(c.id), "resolved": .bool(!(c.resolved ?? false))])
                            await load()
                        }
                    }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        threads.removeAll { $0.id == c.id }
                        Task { await Repo.change("delete_comment", ["id": .string(c.id)]) }
                    }
                }
            }
            HStack {
                TextField("Add a comment, or @claude to ask", text: $draft)
                    .fieldBox()
                    .onSubmit(add)
                Button("Comment", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .loads { await load() }
    }

    private func bubble(_ c: Comment, root: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Text(c.madeBy.isClaude ? (c.madeBy.name ?? "Claude") : "Luke").textStyle(.meta, medium: true, color: .ink)
                ClaudeMark(madeBy: c.madeBy)
                Text(Stamp.relative(c.createdAt)).textStyle(.meta, color: .mutedText)
                if root, c.resolved == true { Tag("Resolved", symbol: "checkmark") }
                Spacer()
                if root {
                    Button { replyingTo = replyingTo == c.id ? nil : c.id; reply = "" } label: { Image(systemName: "arrowshape.turn.up.left") }
                        .buttonStyle(.plain).foregroundStyle(Color.icon).help("Reply")
                }
            }
            if let q = c.quote, !q.isEmpty {
                Text(q).textStyle(.meta, color: .mutedText).italic().lineLimit(3)
                    .padding(.leading, Space.s)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.stroke).frame(width: 2) }
            }
            MarkdownView(text: c.body)
        }
    }

    private func load() async {
        let input: Input = ["targetType": .string(targetType), "targetId": .string(targetId)]
        if threads.isEmpty, let c = await Repo.cached("list_comments", input, as: [Comment].self) { threads = c }
        if let f = try? await Repo.fetch("list_comments", input, as: [Comment].self) { threads = f }
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        Task {
            await Repo.change("add_comment", ["targetType": .string(targetType), "targetId": .string(targetId), "body": .string(text)])
            await load()
        }
    }

    private func send(reply c: Comment) {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        reply = ""
        replyingTo = nil
        Task {
            await Repo.change("reply_to_comment", ["id": .string(c.id), "body": .string(text)])
            await load()
        }
    }
}
