import SwiftUI

/// The dashboard, as on the website: the date and a greeting, Work or Life, Today or Board,
/// project chips, then today's cards beside the scratch pad.
/// Work's Today is Signal and Noise; Life's is Morning, Day and Evening.
struct DashboardPage: View {
    @Environment(AppModel.self) private var app
    @State private var store = TaskStore.shared
    @State private var home = Home.shared
    @State private var picked: Set<String> = []

    private var board: Bool { store.view.layout == "board" }
    private var areaTasks: [LukeTask] {
        store.tasks.filter { $0.area == app.area && store.shows($0) && (picked.isEmpty || picked.contains($0.project?.id ?? "")) }
    }
    private var todays: [LukeTask] { areaTasks.filter { $0.bucket == .today } }

    @State private var wide = true

    var body: some View {
        @Bindable var app = app
        PageScroll(width: board ? 1400 : Size.pageWidth + 140) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .textStyle(.preview, color: .mutedText)
                Text(greeting).textStyle(.title, medium: true, color: .ink)
            }

            if app.area == .work {
                let all = store.tasks.filter { $0.area == .work && store.shows($0) && (board || $0.bucket == .today) }
                ProjectChips(allLabel: "All work", total: all.count, counts: ProjectChips.count(all) { $0.project }, picked: $picked)
            }

            if !store.loaded && store.tasks.isEmpty {
                DelayedSpinner()
            } else if let error = store.error, store.tasks.isEmpty {
                EmptyNote(text: error, symbol: "wifi.slash")
            } else if board {
                BoardView(tasks: areaTasks, newTask: ["area": .string(app.area.rawValue)])
            } else {
                // Side by side when there's room; with Claude open or a narrow window the scratch pad goes under the tasks.
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.xxl)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxl))
                layout {
                    VStack(spacing: Space.xxl) {
                        if app.area == .life {
                            ForEach(TimeOfDay.allCases, id: \.self) { time in
                                TaskCard(title: time.label, symbol: time.symbol,
                                         tasks: store.sorted(todays.filter { $0.timeOfDay == time }), columns: .life,
                                         newTask: ["timeOfDay": .string(time.rawValue), "area": "life", "bucket": "today"],
                                         dropChange: ["timeOfDay": .string(time.rawValue), "bucket": "today"])
                            }
                        } else {
                            ForEach(Lane.allCases, id: \.self) { lane in
                                TaskCard(title: lane.label, symbol: lane == .signal ? "cellularbars" : "waveform",
                                         tasks: store.sorted(todays.filter { $0.lane == lane }), columns: .work,
                                         newTask: ["lane": .string(lane.rawValue), "area": "work", "bucket": "today"],
                                         dropChange: ["lane": .string(lane.rawValue), "bucket": "today"])
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    if let pad = home.data?.scratchPad {
                        ScratchPadCard(noteId: pad.id, initial: pad.content)
                            .frame(width: wide ? 320 : nil)
                    }
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 940 } action: { wide = $0 }
        .navigationTitle("Dashboard")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Area", selection: $app.area.animation(Motion.snappy)) {
                    ForEach(Area.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .help("Work or Life (⌥⌘1, ⌥⌘2)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Layout", selection: Binding(get: { store.view.layout }, set: setLayout)) {
                    Label("Today", systemImage: "list.bullet").tag("list")
                    Label("Board", systemImage: "rectangle.split.3x1").tag("board")
                }
                .pickerStyle(.segmented)
                .help("Today or Board")
                DashboardFilters()
                Button {
                    app.newTask = NewTaskDraft(base: ["area": .string(app.area.rawValue)])
                } label: {
                    Label("New Task", systemImage: "plus")
                }
                .help("New task (⌘N)")
            }
        }
        .onChange(of: app.area) { _, _ in picked = [] }
        .loads {
            async let a: () = store.load()
            async let b: () = home.refresh()
            _ = await (a, b)
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: .now)
        return "Good \(h < 12 ? "morning" : h < 18 ? "afternoon" : "evening"), Luke"
    }

    private func setLayout(_ new: String) {
        withAnimation(Motion.snappy) { store.view.layout = new }
        Task { await Repo.change("set_dashboard_view", ["layout": .string(new)]) }
    }
}

/// Filters and sort, as the website's two buttons: which statuses show and how tasks are ordered.
struct DashboardFilters: View {
    @State private var store = TaskStore.shared

    private static let sorts: [(String, String)] = [("priority", "Priority"), ("effort", "Focus type"), ("project", "Project"), ("name", "Name"), ("created", "Newest")]

    var body: some View {
        Menu {
            Section("Show") {
                ForEach(TaskStatus.allCases, id: \.self) { s in
                    Toggle(s.label, isOn: Binding(get: { store.view.show.contains(s) }, set: { on in
                        var show = store.view.show
                        if on { show.append(s) } else { show.removeAll { $0 == s } }
                        if show.isEmpty { return }
                        store.view.show = TaskStatus.allCases.filter(show.contains)
                        Task {
                            await Repo.change("set_dashboard_view", ["show": .array(store.view.show.map { .string($0.rawValue) })])
                            await store.refresh()
                        }
                    }))
                }
            }
            Section("Sort by") {
                Picker("Sort by", selection: Binding(get: { store.view.sort.first?.by ?? "priority" }, set: { by in
                    setSort([SortRule(by: by, dir: by == "name" || by == "project" ? "asc" : "desc")])
                })) {
                    ForEach(Self.sorts, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Button(store.view.sort.first?.dir == "asc" ? "Reverse Order (now ascending)" : "Reverse Order (now descending)") {
                    guard let first = store.view.sort.first else { return }
                    setSort([SortRule(by: first.by, dir: first.dir == "asc" ? "desc" : "asc")] + store.view.sort.dropFirst())
                }
            }
        } label: {
            Label("Filters", systemImage: "line.3.horizontal.decrease")
        }
        .help("Filters and sort")
    }

    private func setSort(_ sort: [SortRule]) {
        withAnimation(Motion.snappy) { store.view.sort = sort }
        Task {
            await Repo.change("set_dashboard_view", ["sort": .array(sort.map { .object(["by": .string($0.by), "dir": .string($0.dir)]) })])
        }
    }
}

/// The scratch pad: a note that's always on the dashboard. Saves a moment after typing stops.
struct ScratchPadCard: View {
    var noteId: String
    var initial: String
    @State private var text = ""
    @State private var saved = true
    @State private var saveTask: Task<Void, Never>?
    @State private var started = false

    var body: some View {
        Card {
            CardHeader("Scratch pad") {
                Button("@claude requests") { AppModel.shared.go(.agents) }
                    .buttonStyle(.plain)
                    .font(.geist(.meta))
                    .foregroundStyle(Color.mutedText)
            }
            Hairline()
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Jot things down…").textStyle(.control, color: .disabled)
                        .padding(.horizontal, Space.inset + 5).padding(.vertical, Space.m)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.geist(.control))
                    .foregroundStyle(Color.text)
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180)
                    .padding(.horizontal, Space.inset - 5 + 5)
                    .padding(.vertical, Space.m)
            }
            HStack {
                Spacer()
                Text(saved ? "Saved" : "Saving…").textStyle(.meta, color: .mutedText)
            }
            .padding(.horizontal, Space.inset)
            .padding(.bottom, Space.m)
        }
        .onAppear {
            if !started { text = initial; started = true }
        }
        .onChange(of: initial) { _, new in if saved { text = new } }
        .onChange(of: text) { _, new in
            guard started, new != initial else { return }
            saved = false
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                Home.shared.data?.scratchPad?.content = new
                await Repo.change("update_note", ["id": .string(noteId), "content": .string(new)])
                saved = true
            }
        }
    }
}
