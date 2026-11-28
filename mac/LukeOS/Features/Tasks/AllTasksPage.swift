import SwiftUI

/// All tasks: every task in both areas as one table, with search, an area filter and Done on request.
struct AllTasksPage: View {
    @Environment(AppModel.self) private var app
    @State private var tasks: [LukeTask] = []
    @State private var loaded = false
    @State private var query = ""
    @State private var area: Area?
    @State private var showDone = false
    @State private var byStatus = false
    @State private var store = TaskStore.shared

    private var shown: [LukeTask] {
        // The dashboard's copy is newer for anything it holds (a tick made a second ago).
        let merged = tasks.map { store.task($0.id) ?? $0 }
        return merged.filter { t in
            (area == nil || t.area == area) && (showDone || t.status != .done)
                && (query.isEmpty || t.title.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        PageScroll(width: byStatus ? 1400 : Size.pageWidth + 140) {
            if !loaded && tasks.isEmpty {
                DelayedSpinner()
            } else if byStatus {
                BoardView(tasks: shown, byStatus: true, newTask: ["area": .string((area ?? app.area).rawValue)])
            } else {
                ForEach(Bucket.allCases, id: \.self) { b in
                    let here = shown.filter { $0.bucket == b }.sorted(by: TaskStore.standardOrder)
                    if !here.isEmpty || b == .today {
                        TaskCard(title: b.label, tasks: here, columns: TaskColumns(effort: true),
                                 newTask: ["bucket": .string(b.rawValue), "area": .string((area ?? app.area).rawValue)],
                                 dropChange: ["bucket": .string(b.rawValue)])
                    }
                }
            }
        }
        .navigationTitle("All tasks")
        .searchable(text: $query, placement: .toolbar, prompt: "Filter tasks")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Area", selection: $area) {
                    Text("All").tag(Area?.none)
                    ForEach(Area.allCases, id: \.self) { Text($0.label).tag(Area?.some($0)) }
                }
                .pickerStyle(.segmented)
                Picker("Layout", selection: $byStatus) {
                    Label("List", systemImage: "list.bullet").tag(false)
                    Label("Status board", systemImage: "rectangle.split.3x1").tag(true)
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $showDone) { Label("Show Done", systemImage: "checkmark.circle") }
                    .help("Show done tasks")
            }
        }
        .loads { await load() }
        .onChange(of: store.revision) { _, _ in Task { await load() } }
    }

    private func load() async {
        if tasks.isEmpty, let c = await Repo.cached("list_tasks", ["includeDone": true], as: [LukeTask].self) { tasks = c }
        if let f = try? await Repo.fetch("list_tasks", ["includeDone": true], as: [LukeTask].self) { tasks = f }
        store.adopt(tasks)
        loaded = true
    }
}
