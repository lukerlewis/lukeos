import Charts
import SwiftUI

// MARK: Helpers

/// Small pure helpers, the same as the iPhone app's.
enum HealthMath {
    /// Average of the values that are there; nil when none are (a band not worn is not a zero).
    static func average(_ values: [Double?]) -> Double? {
        let v = values.compactMap { $0 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// The most recent night: sleep is filed under the day Luke woke up, so today's entry is last night.
    static func lastNight(_ days: [HealthDay], today: String) -> (sleep: HealthDay.Sleep, date: String)? {
        for date in [today, Day.add(today, days: -1)] {
            if let s = days.first(where: { $0.date == date })?.sleep, (s.minutes ?? 0) > 0 { return (s, date) }
        }
        return nil
    }

    /// A workout's title: the name Luke gave it, else Google's type made readable.
    static func workoutTitle(_ w: HealthDay.Workout) -> String {
        if let n = w.name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        return tidy(w.type ?? "")
    }

    private static let acronyms: Set<String> = ["HIIT", "SUP", "VO2"]

    static func tidy(_ raw: String) -> String {
        let words = raw.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map(String.init)
        guard !words.isEmpty else { return "Workout" }
        let joined = words.joined(separator: " ")
        guard joined == joined.uppercased() || joined == joined.lowercased() else { return joined }
        return words.enumerated().map { i, w in
            if acronyms.contains(w.uppercased()) { return w.uppercased() }
            let lower = w.lowercased()
            return i == 0 ? lower.prefix(1).uppercased() + lower.dropFirst() : lower
        }.joined(separator: " ")
    }

    static func workoutSymbol(_ type: String?) -> String {
        let t = (type ?? "").lowercased()
        let table: [(keys: [String], symbol: String)] = [
            (["hiit", "interval"], "figure.highintensity.intervaltraining"),
            (["elliptical"], "figure.elliptical"),
            (["hik"], "figure.hiking"),
            (["run", "jog"], "figure.run"),
            (["walk"], "figure.walk"),
            (["bike", "bik", "cycl", "spin"], "figure.outdoor.cycle"),
            (["swim"], "figure.pool.swim"),
            (["row"], "figure.rower"),
            (["strength", "weight"], "dumbbell"),
            (["yoga"], "figure.yoga"),
            (["pilates"], "figure.pilates"),
            (["tennis"], "figure.tennis"),
            (["soccer", "football"], "figure.soccer"),
            (["basketball"], "figure.basketball"),
            (["golf"], "figure.golf"),
            (["dance"], "figure.dance"),
        ]
        return table.first { $0.keys.contains { t.contains($0) } }?.symbol ?? "figure.mixed.cardio"
    }

    static func miles(_ meters: Double) -> String {
        let mi = meters / 1609.344
        return mi < 10 ? String(format: "%.1f mi", mi) : String(format: "%.0f mi", mi)
    }

    /// "7h 12m"
    static func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    /// Skin temperature against baseline in °F, signed: "+0.5°F".
    static func skinTemp(_ celsius: Double) -> String {
        let f = (celsius * 1.8 * 10).rounded() / 10
        if f == 0 { return "0.0°F" }
        return String(format: "%@%.1f°F", f > 0 ? "+" : "−", abs(f))
    }

    /// "Updated 2 min ago".
    static func updated(_ iso: String?, today: String?, timeZone: TimeZone, now: Date = .now) -> String {
        guard let d = Stamp.date(iso) else { return "Not synced yet" }
        let secs = max(0, now.timeIntervalSince(d))
        if secs < 60 { return "Updated just now" }
        if secs < 3600 { return "Updated \(Int(secs / 60)) min ago" }
        if secs < 12 * 3600 { return "Updated \(Int(secs / 3600)) hr ago" }
        let then = Day.today(in: timeZone, now: d)
        let today = Day.today(in: timeZone, now: now)
        if then == today { return "Updated \(Int(secs / 3600)) hr ago" }
        if Day.add(today, days: -1) == then { return "Updated yesterday" }
        return "Updated \(Day.friendly(then, today: today))"
    }

    /// "12a", "6a", "12p", "6p" for chart axes.
    static func hourLabel(_ h: Int) -> String {
        let h = ((h % 24) + 24) % 24
        return h == 0 ? "12a" : h == 12 ? "12p" : h < 12 ? "\(h)a" : "\(h - 12)p"
    }

    /// "6–7 PM", "11 AM–12 PM".
    static func hourRange(_ h: Int) -> String {
        func parts(_ h: Int) -> (Int, String) {
            let h = h % 24
            return (h % 12 == 0 ? 12 : h % 12, h < 12 ? "AM" : "PM")
        }
        let (a, am) = parts(h), (b, bm) = parts(h + 1)
        return am == bm ? "\(a)–\(b) \(bm)" : "\(a) \(am)–\(b) \(bm)"
    }

    /// The days labelled under a chart: every day for a week, every 7th for a month, counting back from today.
    static func axisDays(today: String, range: Int) -> [Date] {
        let step = range <= 7 ? 1 : 7
        return stride(from: 0, to: range, by: step).map { Day.toLocal(Day.add(today, days: -$0)) }.reversed()
    }
}

/// One number the Health page charts, and how to read and write it.
enum HealthMetric: String, CaseIterable, Identifiable {
    case sleep, steps, heartRate, hrv, activeMinutes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: "Sleep"
        case .steps: "Steps"
        case .heartRate: "Resting heart rate"
        case .hrv: "Heart rate variability"
        case .activeMinutes: "Active zone minutes"
        }
    }

    var symbol: String {
        switch self {
        case .sleep: "bed.double"
        case .steps: "figure.walk"
        case .heartRate: "heart"
        case .hrv: "waveform.path.ecg"
        case .activeMinutes: "flame"
        }
    }

    var isLine: Bool { self == .heartRate || self == .hrv }

    func value(_ d: HealthDay) -> Double? {
        switch self {
        case .sleep: d.sleep?.minutes.flatMap { $0 > 0 ? $0 / 60 : nil }
        case .steps: d.steps
        case .heartRate: d.restingHeartRate
        case .hrv: d.hrvMs
        case .activeMinutes: d.activeMinutes
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .sleep: HealthMath.hm(v * 60)
        case .steps: Int(v.rounded()).formatted()
        case .heartRate: "\(Int(v.rounded())) bpm"
        case .hrv: "\(Int(v.rounded())) ms"
        case .activeMinutes: "\(Int(v.rounded())) min"
        }
    }

    func axis(_ v: Double) -> String {
        switch self {
        case .sleep: "\(v.formatted(.number.precision(.fractionLength(0...1))))h"
        case .steps: v.formatted(.number.notation(.compactName))
        default: "\(Int(v))"
        }
    }
}

/// The health answer for the last 30 days, shared by the page and its day pages.
@MainActor @Observable
final class HealthModel {
    static let shared = HealthModel()

    var data: HealthAnswer?
    var offline = false
    var syncing = false

    var today: String { data?.today ?? AppModel.shared.today }
    var timeZone: TimeZone { data?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current }
    var days: [HealthDay] { data?.days ?? [] }

    /// Demo screenshots can open other states: `-healthState notconfigured` or `-healthState gaps`.
    private var input: Input {
        var i: Input = ["days": 30]
        let args = ProcessInfo.processInfo.arguments
        if SharedConfig.isDemo, let k = args.firstIndex(of: "-healthState"), k + 1 < args.count { i["demoState"] = .string(args[k + 1]) }
        return i
    }

    func load() async {
        if data == nil, let c = await Repo.cached("get_health", input, as: HealthAnswer.self) { data = c }
        do {
            let fresh = try await Repo.fetch("get_health", input, as: HealthAnswer.self)
            withAnimation(Motion.snappy) { data = fresh }
            offline = false
        } catch {
            offline = data == nil
        }
    }

    private struct SyncAnswer: Decodable { var synced: Bool?; var lastSyncAt: String? }

    /// Sent now or not at all: a queued sync is pointless and a queued disconnect could fire later by itself.
    func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            _ = try await LukeAPI.shared.op("sync_health", [:], as: SyncAnswer.self, timeout: LukeAPI.longTimeout)
            await load()
        } catch { failed(error) }
    }

    func disconnect() async {
        do {
            _ = try await LukeAPI.shared.opData("disconnect_health")
            await load()
        } catch { failed(error) }
    }

    private func failed(_ error: Error) {
        switch error {
        case APIError.offline: Toasts.shared.show("You're offline.")
        case APIError.signedOut: NotificationCenter.default.post(name: .lukeOSSignedOut, object: nil)
        default: Toasts.shared.show(error.localizedDescription)
        }
    }

    func clock(_ d: Date) -> String {
        var f = Date.FormatStyle(date: .omitted, time: .shortened)
        f.timeZone = timeZone
        return d.formatted(f)
    }
}

// MARK: Health

/// Health from Luke's Fitbit: today's numbers, charts for the last week or month, body measurements and workouts.
struct HealthPage: View {
    @Environment(AppModel.self) private var app
    @State private var model = HealthModel.shared
    @AppStorage("healthRange") private var range = 7
    @State private var confirmDisconnect = false

    private var days: [HealthDay] { Array(model.days.suffix(range)) }
    private var todayData: HealthDay? { model.days.first { $0.date == model.today } }
    private var lastWeek: [HealthDay] { Array(model.days.suffix(7)) }

    var body: some View {
        PageScroll(width: 900) {
            if let data = model.data, !data.isConnected {
                Card {
                    VStack(spacing: Space.m) {
                        EmptyNote(text: "Fitbit isn't connected.", symbol: "heart.text.square")
                        Button("Connect Fitbit") { openInBrowser(LukeAPI.shared.fileURL("/health").absoluteString) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .padding(.bottom, Space.section)
                    }
                }
            } else if let data = model.data {
                if !data.hasAnyData {
                    Card { EmptyNote(text: "No data yet.", symbol: "heart.text.square") }
                } else {
                    content
                }
            } else if model.offline {
                Card { EmptyNote(text: "You're offline.", symbol: "wifi.slash") }
            } else {
                DelayedSpinner()
            }
        }
        .navigationTitle("Health")
        .navigationSubtitle(model.data?.isConnected == true ? (model.syncing ? "Updating…" : HealthMath.updated(model.data?.lastSyncAt, today: model.data?.today, timeZone: model.timeZone)) : "")
        .toolbar {
            if model.data?.isConnected == true {
                ToolbarItem(placement: .principal) {
                    Picker("Range", selection: $range) {
                        Text("7 days").tag(7)
                        Text("30 days").tag(30)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { Task { await model.sync() } } label: {
                        if model.syncing { ProgressView().controlSize(.small) } else { Label("Update", systemImage: "arrow.clockwise") }
                    }
                    .help("Update now")
                    .disabled(model.syncing)
                    Menu {
                        Button("Open Fitbit settings on the web", systemImage: "safari") { openInBrowser(LukeAPI.shared.fileURL("/health").absoluteString) }
                        Divider()
                        Button("Disconnect Fitbit", systemImage: "link.badge.minus", role: .destructive) { confirmDisconnect = true }
                    } label: {
                        Label("Fitbit", systemImage: "ellipsis")
                    }
                }
            }
        }
        .loads { await model.load() }
        .confirmationDialog("Disconnect Fitbit?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
        }
    }

    @ViewBuilder
    private var content: some View {
        let night = HealthMath.lastNight(model.days, today: model.today)
        let d = todayData
        let week = lastWeek

        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle(text: "Today")
            Grid(horizontalSpacing: Space.m, verticalSpacing: Space.m) {
                GridRow {
                    HealthTile(title: "Sleep", symbol: "bed.double", value: night?.sleep.minutes.map(HealthMath.hm),
                               detail: HealthMath.average(week.map { $0.sleep?.minutes }).map { "7-day avg \(HealthMath.hm($0))" }) {
                        open(night?.date ?? model.today)
                    }
                    HealthTile(title: "Steps", symbol: "figure.walk", value: d?.steps.map { Int($0).formatted() },
                               detail: HealthMath.average(week.map(\.steps)).map { "7-day avg \(Int($0).formatted())" }) { open(model.today) }
                    HealthTile(title: "Resting heart rate", symbol: "heart", value: d?.restingHeartRate.map { "\(Int($0)) bpm" },
                               detail: HealthMath.average(week.map(\.restingHeartRate)).map { "7-day avg \(Int($0.rounded()))" }) { open(model.today) }
                    HealthTile(title: "Active zone minutes", symbol: "flame", value: d?.activeMinutes.map { "\(Int($0)) min" },
                               detail: HealthMath.average(week.map(\.activeMinutes)).map { "7-day avg \(Int($0.rounded()))" }) { open(model.today) }
                }
            }
        }

        if let night {
            SleepCard(sleep: night.sleep, title: night.date == model.today ? "Last night" : "Sleep · Yesterday") { open(night.date) }
        }

        LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.l), GridItem(.flexible(), spacing: Space.l)], spacing: Space.l) {
            ForEach(HealthMetric.allCases.filter { m in days.contains { m.value($0) != nil } }) { m in
                HealthChartCard(metric: m, days: days, today: model.today, range: range) { open($0) }
            }
        }

        if !bodyRows.isEmpty {
            Card {
                CardHeader("Body", symbol: "figure")
                ForEach(bodyRows, id: \.title) { row in
                    Hairline()
                    HStack(spacing: Space.m) {
                        Image(systemName: row.symbol).font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.iconColumn)
                        Text(row.title).textStyle(.control, color: .text)
                        Spacer()
                        if let a = row.average { Text("avg \(a)").textStyle(.meta, color: .mutedText).monospacedDigit() }
                        Text(row.latest).textStyle(.control, medium: true, color: .ink).monospacedDigit()
                            .frame(minWidth: 84, alignment: .trailing)
                    }
                    .padding(.horizontal, Space.inset)
                    .frame(minHeight: Size.rowMin)
                }
            }
        }

        let workouts = Array(model.days.reversed().flatMap { d in (d.workouts ?? []).map { (d.date, $0) } }.prefix(8))
        if !workouts.isEmpty {
            Card {
                CardHeader("Workouts", symbol: "figure.run", count: workouts.count)
                ForEach(Array(workouts.enumerated()), id: \.offset) { _, item in
                    Hairline()
                    HoverRow(action: { open(item.0) }) {
                        WorkoutRow(date: item.0, workout: item.1, today: model.today)
                    }
                }
            }
        }
    }

    private func open(_ date: String) { app.push(.healthDay(date)) }

    /// Extra daily numbers, only those with data in the range.
    private var bodyRows: [(title: String, symbol: String, latest: String, average: String?)] {
        func row(_ title: String, _ symbol: String, _ key: KeyPath<HealthDay, Double?>, _ format: (Double) -> String) -> (String, String, String, String?)? {
            let values = days.map { $0[keyPath: key] }
            guard let latest = values.last(where: { $0 != nil }) ?? nil else { return nil }
            return (title, symbol, format(latest), HealthMath.average(values).map(format))
        }
        return [
            row("Breathing rate", "lungs", \.breathingRate) { String(format: "%.1f /min", $0) },
            row("Blood oxygen", "drop", \.spo2) { String(format: "%.1f%%", $0) },
            row("Skin temperature", "thermometer.medium", \.skinTempDeviation, HealthMath.skinTemp),
            row("Cardio fitness (VO₂ max)", "figure.run", \.vo2Max) { String(format: "%.0f", $0) },
        ].compactMap { $0.map { (title: $0.0, symbol: $0.1, latest: $0.2, average: $0.3) } }
    }
}

/// One number for today, with its weekly average under it. A missing value shows a dash, never 0.
struct HealthTile: View {
    var title: String
    var symbol: String
    var value: String?
    var detail: String?
    var action: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.xs) {
                Image(systemName: symbol).font(.icon(.meta)).foregroundStyle(Color.icon)
                Text(title).textStyle(.meta, color: .mutedText).lineLimit(1)
            }
            Text(value ?? "–").textStyle(.section, medium: true, color: .ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(detail ?? " ").textStyle(.tag, color: .mutedText).monospacedDigit().lineLimit(1)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovering && action != nil ? Color.raised : Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
        .contentShape(.rect(cornerRadius: Radius.card))
        .onHover { hovering = $0 }
        .onTapGesture { action?() }
        .accessibilityElement(children: .combine)
    }
}

/// A night: the total, when Luke slept, and the stages as a bar.
struct SleepCard: View {
    var sleep: HealthDay.Sleep
    var title: String
    var action: (() -> Void)?
    @State private var model = HealthModel.shared

    static let stages: [(name: String, key: KeyPath<HealthDay.Sleep, Double?>, color: Color)] = [
        ("Deep", \.deepMinutes, .ink), ("REM", \.remMinutes, .mutedText), ("Light", \.lightMinutes, .strokeStrong), ("Awake", \.awakeMinutes, .stroke),
    ]

    var body: some View {
        Card {
            CardHeader(title, symbol: "moon") {
                if let a = Stamp.date(sleep.start), let b = Stamp.date(sleep.end) {
                    Text("\(model.clock(a)) – \(model.clock(b))").textStyle(.meta, color: .mutedText)
                }
            }
            VStack(alignment: .leading, spacing: Space.m) {
                Text(HealthMath.hm(sleep.minutes ?? 0)).textStyle(.title, medium: true, color: .ink).monospacedDigit()
                let total = max(1, Self.stages.reduce(0) { $0 + (sleep[keyPath: $1.key] ?? 0) })
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(Self.stages, id: \.name) { s in
                            let m = sleep[keyPath: s.key] ?? 0
                            if m > 0 {
                                RoundedRectangle(cornerRadius: 3).fill(s.color).frame(width: max(2, (geo.size.width - 6) * m / total))
                            }
                        }
                    }
                }
                .frame(height: 12)
                HStack(spacing: Space.xxl) {
                    ForEach(Self.stages, id: \.name) { s in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                Circle().fill(s.color).frame(width: 8, height: 8)
                                Text(s.name).textStyle(.tag, color: .mutedText)
                            }
                            Text(sleep[keyPath: s.key].map(HealthMath.hm) ?? "–").textStyle(.preview, medium: true, color: .text).monospacedDigit()
                        }
                    }
                }
            }
            .padding(.horizontal, Space.inset)
            .padding(.bottom, Space.l)
        }
        .contentShape(.rect)
        .onTapGesture { action?() }
    }
}

/// A chart of one number by day: bars or a line, a dashed average, and the day under the pointer. Click a day to open it.
struct HealthChartCard: View {
    var metric: HealthMetric
    var days: [HealthDay]
    var today: String
    var range: Int
    var onOpen: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        let values = days.map { (date: $0.date, value: metric.value($0)) }
        let average = HealthMath.average(values.map(\.value))
        let shown = hovered.flatMap { h in values.first { $0.date == h } }
        Card {
            CardHeader(metric.title, symbol: metric.symbol) {
                if let shown {
                    Text("\(Day.friendly(shown.date, today: today)) · \(shown.value.map(metric.format) ?? "–")")
                        .textStyle(.meta, medium: true, color: .ink).monospacedDigit()
                } else if let average {
                    Text("avg \(metric.format(average))").textStyle(.meta, color: .mutedText).monospacedDigit()
                }
            }
            Chart {
                ForEach(values, id: \.date) { v in
                    if let value = v.value {
                        if metric.isLine {
                            LineMark(x: .value("Day", Day.toLocal(v.date), unit: .day), y: .value(metric.title, value), series: .value("Run", run(of: v.date, in: values)))
                                .foregroundStyle(Color.ink)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            PointMark(x: .value("Day", Day.toLocal(v.date), unit: .day), y: .value(metric.title, value))
                                .foregroundStyle(Color.ink)
                                .symbolSize(v.date == hovered ? 70 : range <= 7 ? 28 : 12)
                        } else {
                            BarMark(x: .value("Day", Day.toLocal(v.date), unit: .day), y: .value(metric.title, value))
                                .foregroundStyle(v.date == hovered || (hovered == nil && v.date == today) ? Color.ink : Color.strokeStrong)
                                .clipShape(.rect(cornerRadius: 3))
                        }
                    }
                }
                if let average {
                    RuleMark(y: .value("Average", average))
                        .foregroundStyle(Color.icon)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXScale(domain: Day.toLocal(days.first?.date ?? today)...Day.toLocal(Day.add(days.last?.date ?? today, days: 1)))
            .chartYScale(domain: .automatic(includesZero: !metric.isLine))
            .chartXAxis {
                AxisMarks(values: HealthMath.axisDays(today: days.last?.date ?? today, range: range)) {
                    AxisValueLabel(format: range <= 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated), centered: true)
                        .font(.geist(.tag))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel { if let n = v.as(Double.self) { Text(metric.axis(n)).font(.geist(.tag)) } }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(.rect)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): hovered = day(at: p, proxy: proxy, geo: geo)
                            case .ended: hovered = nil
                            }
                        }
                        .onTapGesture { location in
                            if let d = day(at: location, proxy: proxy, geo: geo) { onOpen(d) }
                        }
                }
            }
            .frame(height: 170)
            .padding(.horizontal, Space.inset)
            .padding(.bottom, Space.l)
            .accessibilityLabel("\(metric.title), average \(average.map(metric.format) ?? "none")")
        }
    }

    private func day(at point: CGPoint, proxy: ChartProxy, geo: GeometryProxy) -> String? {
        guard let frame = proxy.plotFrame else { return nil }
        let x = point.x - geo[frame].origin.x
        guard let date: Date = proxy.value(atX: x) else { return nil }
        let d = Day.fromLocal(date)
        return days.contains { $0.date == d } ? d : nil
    }

    /// Days without a value break the line: each unbroken stretch is its own series.
    private func run(of date: String, in values: [(date: String, value: Double?)]) -> Int {
        var n = 0
        for v in values {
            if v.date == date { return n }
            if v.value == nil { n += 1 }
        }
        return n
    }
}

struct WorkoutRow: View {
    var date: String
    var workout: HealthDay.Workout
    var today: String

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: HealthMath.workoutSymbol(workout.type)).font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.iconColumn)
            VStack(alignment: .leading, spacing: 2) {
                Text(HealthMath.workoutTitle(workout)).textStyle(.control, color: .text).lineLimit(1)
                Text([Day.friendly(date, today: today), workout.distanceMeters.flatMap { $0 > 0 ? HealthMath.miles($0) : nil },
                      workout.calories.flatMap { $0 > 0 ? "\(Int($0)) cal" : nil }].compactMap { $0 }.joined(separator: " · "))
                    .textStyle(.meta, color: .mutedText)
            }
            Spacer()
            if let m = workout.minutes { Text(HealthMath.hm(m)).textStyle(.preview, medium: true, color: .text).monospacedDigit() }
        }
        .padding(.horizontal, Space.inset)
        .frame(minHeight: 50)
    }
}

// MARK: One day

/// One day in detail: its numbers, the night's stages by time, steps by hour and the heart rate across the day.
struct HealthDayPage: View {
    var date: String
    @Environment(AppModel.self) private var app
    @State private var model = HealthModel.shared
    @State private var detail: HealthDayDetail?
    @State private var loaded = false

    private var day: HealthDay? { model.days.first { $0.date == date } }

    var body: some View {
        PageScroll(width: 900) {
            let d = day
            Grid(horizontalSpacing: Space.m, verticalSpacing: Space.m) {
                GridRow {
                    HealthTile(title: "Sleep", symbol: "bed.double", value: (detail?.sleep ?? d?.sleep)?.minutes.flatMap { $0 > 0 ? HealthMath.hm($0) : nil })
                    HealthTile(title: "Steps", symbol: "figure.walk", value: d?.steps.map { Int($0).formatted() },
                               detail: d?.distanceMeters.map(HealthMath.miles))
                    HealthTile(title: "Resting heart rate", symbol: "heart", value: d?.restingHeartRate.map { "\(Int($0)) bpm" },
                               detail: d?.hrvMs.map { "HRV \(Int($0.rounded())) ms" })
                    HealthTile(title: "Active zone minutes", symbol: "flame", value: d?.activeMinutes.map { "\(Int($0)) min" },
                               detail: d?.caloriesOut.map { "\(Int($0).formatted()) cal" })
                }
            }

            if let detail {
                if let sleep = detail.sleep ?? d?.sleep, (sleep.minutes ?? 0) > 0 {
                    SleepCard(sleep: sleep, title: "Sleep")
                    let spans = Self.spans(detail.sleepStages ?? [])
                    if !spans.isEmpty { stagesCard(spans) }
                }
                if let hours = detail.stepsByHour, hours.contains(where: { ($0 ?? 0) > 0 }) { stepsCard(hours) }
                let samples = Self.samples(detail.heartRate ?? [])
                if !samples.isEmpty { heartCard(samples) }
            } else if !loaded {
                Card {
                    RoundedRectangle(cornerRadius: Radius.tile).fill(Color.muted).frame(height: 170).padding(Space.inset)
                        .phaseAnimator([0.5, 1]) { v, o in v.opacity(o) } animation: { _ in .easeInOut(duration: 0.8) }
                }
            }

            if let workouts = d?.workouts, !workouts.isEmpty {
                Card {
                    CardHeader("Workouts", symbol: "figure.run")
                    ForEach(Array(workouts.enumerated()), id: \.offset) { _, w in
                        Hairline()
                        WorkoutRow(date: date, workout: w, today: model.today)
                    }
                }
            }
        }
        .navigationTitle(Day.friendly(date, today: model.today))
        .navigationSubtitle(Day.toLocal(date).formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { step(-1) } label: { Label("Day before", systemImage: "chevron.left") }
                    .help("Day before")
                    .disabled(!canStep(-1))
                Button { step(1) } label: { Label("Day after", systemImage: "chevron.right") }
                    .help("Day after")
                    .disabled(!canStep(1))
            }
        }
        .loads { await load() }
    }

    private func canStep(_ n: Int) -> Bool {
        let to = Day.add(date, days: n)
        return to <= model.today && (model.days.isEmpty || model.days.contains { $0.date == to })
    }

    private func step(_ n: Int) {
        guard canStep(n), !app.path.isEmpty else { return }
        app.path[app.path.count - 1] = .healthDay(Day.add(date, days: n))
    }

    private func load() async {
        if model.data == nil { await model.load() }
        let input: Input = ["date": .string(date)]
        if detail == nil, let c = await Repo.cached("get_health_day", input, as: HealthDayDetail.self) { detail = c }
        if let f = try? await Repo.fetch("get_health_day", input, as: HealthDayDetail.self) { withAnimation(Motion.snappy) { detail = f } }
        loaded = true
    }

    // MARK: Sleep stages

    struct Span: Hashable { var stage: String; var start: Date; var end: Date }

    static func spans(_ stages: [HealthDayDetail.Stage]) -> [Span] {
        stages.compactMap { s in
            guard let st = s.stage?.uppercased(), let a = Stamp.date(s.start), let b = Stamp.date(s.end), b > a else { return nil }
            return Span(stage: st, start: a, end: b)
        }.sorted { $0.start < $1.start }
    }

    private static let stageRows: [(keys: [String], name: String, color: Color)] = [
        (["AWAKE", "RESTLESS"], "Awake", .stroke), (["REM"], "REM", .mutedText), (["LIGHT", "ASLEEP"], "Light", .strokeStrong), (["DEEP"], "Deep", .ink),
    ]

    private func stagesCard(_ spans: [Span]) -> some View {
        let rows = Self.stageRows.filter { r in spans.contains { r.keys.contains($0.stage) } }
        return Card {
            CardHeader("Stages", symbol: "chart.bar.xaxis")
            Chart {
                ForEach(rows, id: \.name) { row in
                    ForEach(spans.filter { row.keys.contains($0.stage) }, id: \.self) { s in
                        BarMark(xStart: .value("From", s.start), xEnd: .value("To", s.end), y: .value("Stage", row.name), height: .fixed(18))
                            .foregroundStyle(row.color)
                            .clipShape(.rect(cornerRadius: 3))
                    }
                }
            }
            .chartYScale(domain: rows.map(\.name))
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 2)) { _ in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel(format: hourFormat).font(.geist(.tag))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisValueLabel(centered: true) { if let s = v.as(String.self) { Text(s).font(.geist(.tag)).foregroundStyle(Color.mutedText) } }
                }
            }
            .frame(height: CGFloat(rows.count) * 34 + 28)
            .padding(.horizontal, Space.inset)
            .padding(.bottom, Space.l)
        }
    }

    private var hourFormat: Date.FormatStyle {
        var f = Date.FormatStyle.dateTime.hour()
        f.timeZone = model.timeZone
        return f
    }

    // MARK: Steps by hour

    private func stepsCard(_ hours: [Double?]) -> some View {
        let best = hours.enumerated().max { ($0.element ?? 0) < ($1.element ?? 0) }.flatMap { ($0.element ?? 0) > 0 ? $0.offset : nil }
        return Card {
            CardHeader("Steps by hour", symbol: "figure.walk") {
                if let best {
                    Text("Busiest hour \(HealthMath.hourRange(best)) · \(Int(hours[best] ?? 0).formatted()) steps").textStyle(.meta, color: .mutedText)
                }
            }
            Chart(Array(hours.enumerated()), id: \.offset) { h in
                BarMark(x: .value("Hour", h.offset), y: .value("Steps", h.element ?? 0), width: .fixed(16))
                    .foregroundStyle(h.offset == best ? Color.ink : Color.strokeStrong)
                    .clipShape(.rect(cornerRadius: 3))
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { v in
                    AxisValueLabel { if let h = v.as(Int.self) { Text(HealthMath.hourLabel(h)).font(.geist(.tag)) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel { if let n = v.as(Double.self) { Text(n.formatted(.number.notation(.compactName))).font(.geist(.tag)) } }
                }
            }
            .frame(height: 170)
            .padding(.horizontal, Space.inset)
            .padding(.bottom, Space.l)
        }
    }

    // MARK: Heart rate

    struct Sample: Hashable { var time: Date; var bpm: Double; var min: Double; var max: Double; var run: Int }

    /// Heart-rate buckets as times, in order; the line breaks where the watch was off for more than 20 minutes.
    static func samples(_ points: [HealthDayDetail.HeartPoint]) -> [Sample] {
        var out: [Sample] = []
        var run = 0
        for p in points.sorted(by: { ($0.time ?? "") < ($1.time ?? "") }) {
            guard let t = Stamp.date(p.time), let bpm = p.bpm else { continue }
            if let last = out.last, t.timeIntervalSince(last.time) > 20 * 60 { run += 1 }
            out.append(Sample(time: t, bpm: bpm, min: p.min ?? bpm, max: p.max ?? bpm, run: run))
        }
        return out
    }

    private func heartCard(_ samples: [Sample]) -> some View {
        let low = samples.min { $0.min < $1.min }
        let high = samples.max { $0.max < $1.max }
        return Card {
            CardHeader("Heart rate", symbol: "heart") {
                if let low, let high {
                    Text("Lowest \(Int(low.min)) at \(model.clock(low.time)) · Highest \(Int(high.max)) at \(model.clock(high.time))")
                        .textStyle(.meta, color: .mutedText)
                }
            }
            Chart(samples, id: \.self) { s in
                AreaMark(x: .value("Time", s.time), yStart: .value("Min", s.min), yEnd: .value("Max", s.max), series: .value("Band", s.run))
                    .foregroundStyle(Color.selected)
                LineMark(x: .value("Time", s.time), y: .value("Heart rate", s.bpm), series: .value("Run", s.run))
                    .foregroundStyle(Color.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel(format: hourFormat).font(.geist(.tag))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel { if let n = v.as(Double.self) { Text("\(Int(n))").font(.geist(.tag)) } }
                }
            }
            .frame(height: 190)
            .padding(.horizontal, Space.inset)
            .padding(.bottom, Space.l)
        }
    }
}
