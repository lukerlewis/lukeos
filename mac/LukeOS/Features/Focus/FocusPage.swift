import Charts
import SwiftUI

/// Focus: Pomodoro, a count-up Timer and Sprints, with brown noise and stats.
struct FocusPage: View {
    @State private var timer = FocusTimer.shared
    @State private var showLengths = false

    var body: some View {
        @Bindable var timer = timer
        Group {
            if timer.showStats {
                FocusStatsView()
            } else {
                PageScroll(width: 460) {
                    VStack(spacing: Space.section) {
                        Picker("Mode", selection: $timer.state.mode) {
                            ForEach(FocusMode.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.large)
                        .disabled(timer.isRunning)

                        switch timer.state.mode {
                        case .pomodoro: PomodoroView()
                        case .timer: StopwatchView()
                        case .sprint: SprintView()
                        }

                        Card {
                            Toggle(isOn: $timer.brownNoise) {
                                Label { Text("Brown noise").textStyle(.control, color: .text) } icon: {
                                    Image(systemName: "waveform").foregroundStyle(Color.icon)
                                }
                            }
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .padding(.horizontal, Space.inset)
                            .frame(minHeight: 46)
                            Hairline()
                            HoverRow(action: { timer.showStats = true }) {
                                HStack {
                                    Label { Text("Stats").textStyle(.control, color: .text) } icon: {
                                        Image(systemName: "chart.bar").foregroundStyle(Color.icon)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.icon(.meta)).foregroundStyle(Color.icon)
                                }
                                .padding(.horizontal, Space.inset)
                                .frame(minHeight: 46)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .navigationTitle("Focus")
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { timer.showStats = true } label: { Label("Stats", systemImage: "chart.bar") }
                            .help("Stats")
                        if timer.state.mode == .pomodoro {
                            Button { showLengths.toggle() } label: { Label("Pomodoro lengths", systemImage: "slider.horizontal.3") }
                                .help("Pomodoro lengths")
                                .popover(isPresented: $showLengths, arrowEdge: .bottom) { FocusLengths() }
                        }
                    }
                }
            }
        }
        .loads {
            if let focus = try? await Repo.fetch("get_focus", as: AppHome.Focus.self) { timer.settings = focus.settings }
        }
    }
}

/// The ring that empties as time runs out, with the time in the middle.
struct FocusRing<Extra: View>: View {
    var progress: Double
    var time: String
    var caption: String
    @ViewBuilder var extra: Extra

    var body: some View {
        ZStack {
            Circle().stroke(Color.muted, lineWidth: Size.focusRingStroke)
            Circle()
                .trim(from: 0, to: max(0.0001, min(1, progress)))
                .stroke(Color.ink, style: StrokeStyle(lineWidth: Size.focusRingStroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            VStack(spacing: Space.s) {
                Text(caption).textStyle(.control, color: .mutedText)
                Text(time)
                    .font(.geist(size: Size.focusTime))
                    .monospacedDigit()
                    .tracking(-0.04 * Size.focusTime)
                    .foregroundStyle(Color.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Motion.snappy, value: time)
                extra.frame(height: 14)
            }
        }
        .frame(width: Size.focusRing, height: Size.focusRing)
        .padding(Size.focusRingStroke / 2)
        .accessibilityElement(children: .combine)
    }
}

/// A side button, the round Play/Pause on glass, and another side button.
struct FocusControls: View {
    var running: Bool
    var left: (symbol: String, help: String, action: (() -> Void)?)
    var onToggle: () -> Void
    var right: (symbol: String, help: String, action: (() -> Void)?)

    var body: some View {
        GlassEffectContainer(spacing: Space.xxl) {
            HStack(spacing: Space.xxl) {
                side(left)
                Button(action: onToggle) {
                    Image(systemName: running ? "pause.fill" : "play.fill")
                        .font(.icon(.transport))
                        .foregroundStyle(Color.onSolid)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 52, height: 52)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(.ink)
                .keyboardShortcut(.space, modifiers: [])
                .help(running ? "Pause" : "Start")
                side(right)
            }
        }
    }

    private func side(_ b: (symbol: String, help: String, action: (() -> Void)?)) -> some View {
        Button { b.action?() } label: {
            Image(systemName: b.symbol)
                .font(.icon(.bar))
                .foregroundStyle(b.action == nil ? Color.disabled : Color.ink)
                .frame(width: 40, height: 40)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(b.action == nil)
        .help(b.help)
    }
}

struct PomodoroView: View {
    @State private var timer = FocusTimer.shared

    var body: some View {
        let running = timer.state.pomodoro.endsAt != nil
        let started = running || timer.state.pomodoro.leftSeconds != nil
        let rounds = max(1, timer.settings.roundsBeforeLongBreak)
        VStack(spacing: Space.section) {
            FocusRing(progress: timer.pomodoroLeft / max(1, timer.pomodoroLength),
                      time: FocusTimer.clock(timer.pomodoroLeft), caption: timer.state.phase.label) {
                HStack(spacing: Space.s) {
                    ForEach(0..<rounds, id: \.self) { i in
                        Circle()
                            .fill(i < timer.state.round % rounds || (timer.state.phase == .long && i < rounds) ? Color.ink : Color.stroke)
                            .frame(width: 7, height: 7)
                    }
                }
                .accessibilityLabel("Round \(timer.state.round % rounds + 1) of \(rounds)")
            }
            FocusControls(
                running: running,
                left: ("arrow.counterclockwise", "Restart", started ? { timer.resetPomodoro() } : nil),
                onToggle: { running ? timer.pausePomodoro() : timer.startPomodoro() },
                right: ("forward.end.fill", timer.state.phase == .focus ? "Skip to break" : "Skip break", { timer.skipPomodoro() })
            )
        }
    }
}

struct StopwatchView: View {
    @State private var timer = FocusTimer.shared

    var body: some View {
        let running = timer.state.timerRunningSince != nil
        let started = timer.state.timerStartedAt != nil
        VStack(spacing: Space.section) {
            FocusRing(progress: timer.timerElapsed.truncatingRemainder(dividingBy: 3600) / 3600,
                      time: FocusTimer.clock(timer.timerElapsed), caption: "Timer") { EmptyView() }
            FocusControls(
                running: running,
                left: ("arrow.counterclockwise", "Restart", started ? { timer.stopTimer() } : nil),
                onToggle: { running ? timer.pauseTimer() : timer.startTimer() },
                right: ("checkmark", "Done", started ? { timer.stopTimer() } : nil)
            )
        }
    }
}

/// Pick tasks and a length, then a clean running view with the tasks to tick off and a scratch pad.
struct SprintView: View {
    @State private var timer = FocusTimer.shared
    @State private var picking = false
    @State private var typed = ""
    @State private var pad = ""
    @State private var padLoaded = false
    @State private var padSave: Task<Void, Never>?
    @State private var padState = ""

    var body: some View {
        let running = timer.state.sprint.endsAt != nil
        let started = running || timer.state.sprint.leftSeconds != nil
        let done = timer.state.sprintTasks.filter(\.done).count
        VStack(spacing: Space.section) {
            FocusRing(progress: timer.state.sprintFinished ? 0 : timer.sprintLeft / max(1, timer.sprintLength),
                      time: FocusTimer.clock(timer.state.sprintFinished ? 0 : timer.sprintLeft),
                      caption: timer.state.sprintFinished ? "Sprint done" : "Sprint") {
                if !timer.state.sprintTasks.isEmpty {
                    Text("\(done)/\(timer.state.sprintTasks.count)").textStyle(.preview, color: .mutedText).monospacedDigit()
                }
            }
            if timer.state.sprintFinished {
                Button("New sprint") { timer.newSprint() }
                    .buttonStyle(.glassProminent)
                    .tint(.ink)
                    .controlSize(.extraLarge)
            } else if started {
                FocusControls(
                    running: running,
                    left: ("arrow.counterclockwise", "Start over", { timer.newSprint() }),
                    onToggle: { running ? timer.pauseSprint() : timer.startSprint() },
                    right: ("stop.fill", "End sprint", { timer.finishSprint() })
                )
            } else {
                FocusControls(
                    running: false,
                    left: ("minus", "5 minutes less", timer.state.sprintMinutes > 5 ? { timer.state.sprintMinutes -= 5 } : nil),
                    onToggle: { timer.startSprint() },
                    right: ("plus", "5 minutes more", timer.state.sprintMinutes < 240 ? { timer.state.sprintMinutes += 5 } : nil)
                )
            }
            tasks
            scratchPad
        }
        .sheet(isPresented: $picking) { SprintPicker() }
    }

    private var tasks: some View {
        let locked = timer.state.sprintFinished
        return Card {
            CardHeader("Tasks", symbol: "checklist", count: timer.state.sprintTasks.isEmpty ? nil : timer.state.sprintTasks.count) {
                if !locked {
                    Button("Choose from tasks") { picking = true }
                        .buttonStyle(.plain)
                        .font(.geist(.preview, medium: true))
                        .foregroundStyle(Color.mutedText)
                }
            }
            ForEach(timer.state.sprintTasks) { t in
                Hairline()
                SprintTaskRow(task: t, locked: locked)
            }
            if !locked {
                Hairline()
                HStack(spacing: Space.m) {
                    Image(systemName: "plus").font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.tick)
                    TextField("Add a task", text: $typed)
                        .textFieldStyle(.plain)
                        .font(.geist(.control))
                        .onSubmit(addTyped)
                }
                .padding(.horizontal, Space.inset)
                .frame(minHeight: Size.rowMin)
            }
        }
    }

    private var scratchPad: some View {
        Card {
            CardHeader("Scratch pad", symbol: "square.and.pencil") {
                Text(padState).textStyle(.meta, color: .mutedText)
            }
            Hairline()
            TextEditor(text: $pad)
                .font(.geist(.body))
                .foregroundStyle(Color.text)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .lineSpacing(4)
                .frame(minHeight: 110)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.inset - 5)
                .padding(.vertical, Space.m)
                .onChange(of: pad) { _, new in
                    guard padLoaded else { return }
                    padState = "Saving…"
                    padSave?.cancel()
                    padSave = Task {
                        try? await Task.sleep(for: .milliseconds(800))
                        guard !Task.isCancelled else { return }
                        await Repo.change("update_scratch_pad", ["text": .string(new)])
                        padState = "Saved"
                    }
                }
        }
        .task {
            if let f = try? await Repo.fetch("get_focus", as: AppHome.Focus.self) { pad = f.scratchPad ?? "" }
            else { pad = Home.shared.data?.focus?.scratchPad ?? "" }
            try? await Task.sleep(for: .milliseconds(50))
            padLoaded = true
        }
    }

    private func addTyped() {
        let title = typed.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        typed = ""
        Task {
            let task = await TaskStore.shared.create(["title": .string(title), "area": .string(AppModel.shared.area.rawValue), "bucket": "today"])
            timer.state.sprintTasks.append(SprintTask(id: task.id, title: task.title, done: false))
        }
    }
}

private struct SprintTaskRow: View {
    var task: SprintTask
    var locked: Bool
    @Environment(AppModel.self) private var app
    @State private var timer = FocusTimer.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.m) {
            Button { timer.toggleSprintTask(task) } label: { StatusCircle(status: task.done ? .done : .todo) }
                .buttonStyle(.plain)
                .disabled(locked)
            Text(task.title)
                .textStyle(.control, color: task.done ? .mutedText : .text)
                .strikethrough(task.done, color: .mutedText)
                .lineLimit(2)
            Spacer(minLength: Space.s)
            if !locked {
                Button { remove() } label: { Image(systemName: "xmark").font(.icon(.meta)).frame(width: 22, height: 22).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.icon)
                    .opacity(hovering ? 1 : 0)
                    .help("Take out of the sprint")
            }
        }
        .padding(.horizontal, Space.inset)
        .frame(minHeight: Size.rowMin)
        .background(hovering ? Color.muted.opacity(0.6) : Color.clear)
        .onHover { hovering = $0 }
        .contextMenu {
            if let t = TaskStore.shared.task(task.id) {
                Button("Open", systemImage: "arrow.up.right.square") { app.editingTask = t }
            }
            Button(task.done ? "Mark not done" : "Mark done", systemImage: task.done ? "circle" : "checkmark.circle") { timer.toggleSprintTask(task) }
            if !locked {
                Divider()
                Button("Take out of the sprint", systemImage: "minus.circle") { remove() }
            }
        }
    }

    private func remove() {
        withAnimation(Motion.snappy) { timer.state.sprintTasks.removeAll { $0.id == task.id } }
    }
}

/// Open tasks to pull into a sprint: search, tick, add.
struct SprintPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @State private var timer = FocusTimer.shared
    @State private var store = TaskStore.shared
    @State private var picked: Set<String> = []
    @State private var search = ""

    private var open: [LukeTask] {
        let taken = Set(timer.state.sprintTasks.map(\.id))
        let words = search.lowercased().split(separator: " ")
        return store.sorted(store.tasks.filter { t in
            t.status != .done && !taken.contains(t.id) && t.area == app.area
                && words.allSatisfy { "\(t.title) \(t.project?.name ?? "")".lowercased().contains($0) }
        })
        .sorted { ($0.bucket == .today ? 0 : 1) < ($1.bucket == .today ? 0 : 1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").font(.icon(.row)).foregroundStyle(Color.icon)
                TextField("Search", text: $search).textFieldStyle(.plain).font(.geist(.control))
            }
            .padding(.horizontal, Space.l)
            .frame(height: 48)
            Hairline()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if open.isEmpty { EmptyNote(text: "No tasks") }
                    ForEach(Array(open.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Hairline() }
                        HoverRow(selected: picked.contains(t.id), action: {
                            if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) }
                        }) {
                            HStack(spacing: Space.m) {
                                Image(systemName: picked.contains(t.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.icon(.bar))
                                    .foregroundStyle(picked.contains(t.id) ? Color.ink : Color.icon)
                                Text(t.title).textStyle(.control, color: .text).lineLimit(1)
                                Spacer(minLength: Space.s)
                                if let e = t.effort { FocusChip(effort: e) }
                                if let p = t.priority { PriorityChip(priority: p) }
                                if let p = t.project { ProjectChip(name: p.name, color: p.color) }
                                Text(t.bucket.label).textStyle(.meta, color: .mutedText).frame(width: 70, alignment: .trailing)
                            }
                            .padding(.horizontal, Space.l)
                            .frame(minHeight: Size.rowMin)
                        }
                    }
                }
            }
            Hairline()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(picked.isEmpty ? "Add" : "Add \(picked.count)") {
                    timer.state.sprintTasks += open.filter { picked.contains($0.id) }.map { SprintTask(id: $0.id, title: $0.title, done: false) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(picked.isEmpty)
            }
            .padding(Space.m)
        }
        .frame(width: 680, height: 520)
        .background(Color.page)
    }
}

/// The pomodoro lengths, in a popover under the toolbar button.
struct FocusLengths: View {
    @State private var timer = FocusTimer.shared

    var body: some View {
        Form {
            stepper("Focus", \.focusMinutes, 5...120, unit: "min")
            stepper("Short break", \.shortBreakMinutes, 1...30, unit: "min")
            stepper("Long break", \.longBreakMinutes, 5...60, unit: "min")
            stepper("Rounds before a long break", \.roundsBeforeLongBreak, 2...8, unit: "")
        }
        .font(.geist(.control))
        .padding(Space.l)
        .frame(width: 320)
        .onDisappear(perform: save)
    }

    private func stepper(_ label: String, _ key: WritableKeyPath<AppHome.FocusSettings, Int>, _ range: ClosedRange<Int>, unit: String) -> some View {
        Stepper(value: Binding(get: { timer.settings[keyPath: key] }, set: { timer.settings[keyPath: key] = $0 }), in: range) {
            HStack {
                Text(label)
                Spacer()
                Text("\(timer.settings[keyPath: key])\(unit.isEmpty ? "" : " \(unit)")").foregroundStyle(Color.mutedText).monospacedDigit()
            }
        }
    }

    private func save() {
        let s = timer.settings
        Task {
            await Repo.change("update_focus_settings", [
                "focusMinutes": .number(Double(s.focusMinutes)), "shortBreakMinutes": .number(Double(s.shortBreakMinutes)),
                "longBreakMinutes": .number(Double(s.longBreakMinutes)), "roundsBeforeLongBreak": .number(Double(s.roundsBeforeLongBreak)),
            ])
        }
    }
}

// MARK: Stats

/// Focus time per day, the totals, and every session (click to change its length, right-click to delete).
struct FocusStatsView: View {
    @State private var timer = FocusTimer.shared
    @AppStorage("focusStatsDays") private var days = 7
    @State private var stats: FocusStats?
    @State private var editing: FocusStats.Session?
    @State private var minutes = 25
    @State private var hovered: String?

    var body: some View {
        PageScroll(width: 680) {
            Picker("Range", selection: $days) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)

            if let stats {
                let todaySeconds = stats.days.first { $0.date == stats.today }?.seconds ?? 0
                HStack(spacing: Space.m) {
                    FocusStatCard(label: "Today", value: Self.hours(todaySeconds))
                    FocusStatCard(label: "\(days) days", value: Self.hours(stats.totalSeconds))
                    FocusStatCard(label: "Average", value: Self.hours(stats.totalSeconds / Double(max(1, stats.days.count))))
                }

                Card(padding: Space.l) {
                    Chart(stats.days, id: \.date) { d in
                        BarMark(x: .value("Day", Day.toLocal(d.date), unit: .day), y: .value("Hours", d.seconds / 3600))
                            .foregroundStyle(d.date == stats.today ? Color.ink : Color.strokeStrong)
                            .clipShape(.rect(cornerRadius: 3))
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: days == 7 ? 1 : 7)) {
                            AxisValueLabel(format: days == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated), centered: true)
                                .font(.geist(.tag))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing) { v in
                            AxisGridLine().foregroundStyle(Color.hairline)
                            AxisValueLabel {
                                if let h = v.as(Double.self) { Text(h == 0 ? "0" : "\(h.formatted(.number.precision(.fractionLength(0...1))))h").font(.geist(.tag)) }
                            }
                        }
                    }
                    .frame(height: Size.chartHeight)
                }

                Card {
                    CardHeader("Sessions", count: stats.sessions.count)
                    if stats.sessions.isEmpty { Hairline(); EmptyNote(text: "Nothing here yet.") }
                    ForEach(stats.sessions.reversed()) { s in
                        Hairline()
                        HoverRow(action: { minutes = Int(s.seconds / 60); editing = s }) {
                            HStack(spacing: Space.m) {
                                Image(systemName: s.kind == "sprint" ? "bolt" : s.kind == "timer" ? "stopwatch" : "timer")
                                    .font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.iconColumn)
                                Text(Self.name(s)).textStyle(.control, color: .text).lineLimit(1)
                                Spacer(minLength: Space.m)
                                Text(Day.friendly(s.day, today: stats.today) + (Stamp.date(s.endedAt).map { " · " + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
                                    .textStyle(.meta, color: .mutedText)
                                Text(Self.hours(s.seconds)).textStyle(.preview, medium: true, color: .text).monospacedDigit()
                                    .frame(width: 64, alignment: .trailing)
                            }
                            .padding(.horizontal, Space.inset)
                            .frame(minHeight: Size.rowMin)
                        }
                        .contextMenu {
                            Button("Change length…", systemImage: "pencil") { minutes = Int(s.seconds / 60); editing = s }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(s) }
                        }
                    }
                }
            } else {
                DelayedSpinner()
            }
        }
        .navigationTitle("Stats")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { timer.showStats = false } label: { Label("Focus", systemImage: "chevron.left") }
                    .help("Back to Focus")
            }
        }
        .task(id: days) { await load() }
        .alert("Minutes focused", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Minutes", value: $minutes, format: .number)
            Button("Save") {
                if let s = editing {
                    Task { await Repo.change("update_focus_session", ["id": .string(s.id), "seconds": .number(Double(max(1, minutes) * 60))]); await load() }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func delete(_ s: FocusStats.Session) {
        withAnimation(Motion.snappy) { stats?.sessions.removeAll { $0.id == s.id } }
        Task { await Repo.change("delete_focus_session", ["id": .string(s.id)]); await load() }
    }

    private func load() async {
        let input: Input = ["days": .number(Double(days))]
        if let c = await Repo.cached("get_focus_stats", input, as: FocusStats.self) { stats = c }
        if let f = try? await Repo.fetch("get_focus_stats", input, as: FocusStats.self) { stats = f }
    }

    static func name(_ s: FocusStats.Session) -> String {
        let kind = s.kind == "sprint" ? "Sprint" : s.kind == "timer" ? "Timer" : "Pomodoro"
        if let label = s.label, !label.isEmpty { return s.kind == "sprint" ? "Sprint: \(label)" : label }
        return kind
    }

    static func hours(_ s: Double) -> String {
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

private struct FocusStatCard: View {
    var label: String
    var value: String

    var body: some View {
        Card(padding: Space.l) {
            Text(label).textStyle(.meta, color: .mutedText)
            Text(value).textStyle(.section, medium: true, color: .ink).monospacedDigit().padding(.top, Space.xs)
        }
    }
}
