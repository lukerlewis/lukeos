import SwiftUI

/// The sidebar, laid out as on the website: search, the main pages, More, Projects, then Trash and Settings.
struct Sidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    @State private var store = TaskStore.shared
    @State private var home = Home.shared
    @State private var player = AudioPlayer.shared
    @State private var timer = FocusTimer.shared
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deleting: Project?

    var body: some View {
        @Bindable var app = app
        // No system selection: the open page gets a quiet grey row with dark text, as on the website.
        List {
            Section {
                ForEach(Route.main, id: \.self) { r in row(r) }
                DisclosureGroup(isExpanded: $app.moreOpen) {
                    ForEach(Route.more, id: \.self) { r in row(r) }
                } label: {
                    HStack {
                        Label("More", systemImage: "ellipsis")
                        Spacer()
                        if !app.moreOpen { CountBadge(count: home.unread) }
                    }
                }
            } header: {
                searchButton
                    .padding(.bottom, Space.s)
            }

            Section {
                ForEach(store.projects) { p in
                    HStack(spacing: Space.s) {
                        Label {
                            Text(p.name).lineLimit(1)
                        } icon: {
                            ProjectDot(color: p.color, size: 10)
                        }
                        Spacer()
                        if let n = p.openTasks, n > 0 {
                            Text("\(n)").font(.geist(.meta)).foregroundStyle(Color.mutedText).monospacedDigit()
                        }
                    }
                    .navRow(selected: app.route == .project(p.id)) { app.go(.project(p.id)) }
                    .contextMenu { projectMenu(p) }
                }
            } header: {
                HStack {
                    Button("Projects") { app.go(.projects) }
                        .buttonStyle(.plain)
                    Spacer()
                    Button {
                        app.showNewProject = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.plain)
                    .help("New project")
                }
            }
        }
        .listStyle(.sidebar)
        .font(.geist(.control))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 2) {
                FooterRow(label: "Trash", symbol: "trash", selected: app.route == .trash) { app.go(.trash) }
                FooterRow(label: "Settings", symbol: "slider.horizontal.3", selected: false) { openSettings() }
            }
            .padding(.horizontal, Space.row)
            .padding(.bottom, Space.row)
        }
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let p = renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                    Task {
                        await Repo.change("update_project", ["id": .string(p.id), "name": .string(newName)])
                        await store.refresh()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Move \"\(deleting?.name ?? "")\" and all its tasks and notes to Trash?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let p = deleting {
                    if app.route == .project(p.id) { app.go(.projects) }
                    Task {
                        await Repo.change("delete_project", ["id": .string(p.id)])
                        await store.refresh()
                    }
                }
            }
        } message: {
            Text("You can get them back within 30 days.")
        }
    }

    private var searchButton: some View {
        Button {
            app.showSearch = true
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.icon)
                Text("Search").foregroundStyle(Color.mutedText)
                Spacer()
                Text("⌘K").font(.geist(.tag)).foregroundStyle(Color.mutedText)
            }
            .font(.geist(.control))
            .padding(.horizontal, Space.row)
            .frame(height: 32)
            .contentShape(.capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .textCase(nil)
    }

    @ViewBuilder
    private func row(_ r: Route) -> some View {
        HStack {
            Label(r.label, systemImage: r.symbol)
            Spacer()
            if r == .messages { CountBadge(count: home.unread) }
            if r == .documents { CountBadge(count: home.newFromClaude) }
            if r == .music, player.isPlaying { PlayingBars() }
            if r == .focus, let clock = timer.runningClock {
                Text(clock).font(.geist(.meta)).foregroundStyle(Color.mutedText).monospacedDigit()
            }
        }
        .navRow(selected: app.route == r) { app.go(r) }
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right.square") { app.go(r) }
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL(r.webPath).absoluteString) }
        }
    }

    @ViewBuilder
    private func projectMenu(_ p: Project) -> some View {
        Button("Open", systemImage: "arrow.up.right.square") { app.go(.project(p.id)) }
        Button("New Task", systemImage: "plus") { app.newTask = NewTaskDraft(base: ["projectId": .string(p.id), "area": "work"]) }
        Divider()
        Button("Rename…", systemImage: "pencil") { newName = p.name; renaming = p }
        Menu("Colour", systemImage: "paintpalette") {
            ForEach(Color.projectColorNames, id: \.self) { c in
                Button(c.capitalized) {
                    Task {
                        await Repo.change("update_project", ["id": .string(p.id), "color": .string(c)])
                        await store.refresh()
                    }
                }
            }
        }
        Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/projects/\(p.id)").absoluteString) }
        AskClaudeButton(kind: "project", id: p.id, title: p.name)
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = p }
    }
}

private extension View {
    /// A sidebar row: the whole row clicks, and the open page sits on a soft grey with ink text.
    func navRow(selected: Bool, action: @escaping () -> Void) -> some View {
        self.foregroundStyle(selected ? Color.ink : Color.subtleText)
            .font(.geist(.control, medium: selected))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture(perform: action)
            .listRowBackground(
                RoundedRectangle(cornerRadius: Radius.tile)
                    .fill(selected ? Color.primary.opacity(0.08) : .clear)
                    .padding(.horizontal, Space.s)
            )
    }
}

/// Trash and Settings, pinned to the bottom of the sidebar.
private struct FooterRow: View {
    var label: String
    var symbol: String
    var selected: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(selected ? Color.ink : Color.icon)
                Text(label).foregroundStyle(selected ? Color.ink : Color.subtleText)
                Spacer()
            }
            .font(.geist(.control, medium: selected))
            .padding(.horizontal, Space.s)
            .frame(height: 30)
            .background(selected ? Color.primary.opacity(0.08) : hovering ? Color.primary.opacity(0.04) : .clear, in: .rect(cornerRadius: Radius.tile))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Little bouncing bars beside Music while something plays.
struct PlayingBars: View {
    @State private var up = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(Color.ink)
                    .frame(width: 2.5, height: up ? [10, 5, 8][i] : [4, 10, 5][i])
                    .animation(.easeInOut(duration: 0.45).repeatForever().delay(Double(i) * 0.12), value: up)
            }
        }
        .frame(height: 10)
        .onAppear { up = true }
    }
}

/// Makes a project.
struct NewProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = "blue"

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("New project").textStyle(.heading, medium: true, color: .ink)
            TextField("Name", text: $name)
                .fieldBox()
                .onSubmit(save)
            HStack(spacing: Space.s) {
                ForEach(Color.projectColorNames, id: \.self) { c in
                    Button { color = c } label: {
                        RoundedRectangle(cornerRadius: 6).fill(Color.project(c))
                            .frame(width: 24, height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ink, lineWidth: color == c ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .help(c.capitalized)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 380)
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        dismiss()
        Task {
            struct Made: Decodable { var id: String }
            if let made = try? await Repo.create("create_project", ["name": .string(n), "color": .string(color)], as: Made.self) {
                await TaskStore.shared.refresh()
                AppModel.shared.go(.project(made.id))
            }
        }
    }
}
