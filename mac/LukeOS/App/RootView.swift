import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if app.signedIn {
                MainWindow().transition(.opacity)
            } else {
                SignInView().transition(.opacity)
            }
        }
        .animation(.smooth, value: app.signedIn)
    }
}

/// The window: the sidebar, the open page, and Claude on the right.
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @State private var player = AudioPlayer.shared
    @State private var web = WebPages.shared
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 236, max: 320)
        } detail: {
            NavigationStack(path: $app.path) {
                SectionRoot(route: app.route)
                    .navigationDestination(for: Dest.self) { dest in
                        switch dest {
                        case .note(let id): NotePage(noteId: id)
                        case .folder(let f): NotesPage(folder: f)
                        case .document(let id): DocumentPage(documentId: id)
                        case .package(let id): PackagePage(packageId: id)
                        case .inspiration(let id): InspirationItemPage(itemId: id)
                        case .playlist(let p): PlaylistPage(playlist: p)
                        case .healthDay(let d): HealthDayPage(date: d)
                        }
                    }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if player.current != nil {
                    PlayerBar().transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.snappy, value: player.current?.id)
            .overlay(alignment: .bottom) { ToastView().padding(.bottom, player.current == nil ? Space.xl : 92) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        app.claudeOpen.toggle()
                    } label: {
                        Label("Claude", systemImage: "sparkle")
                    }
                    .help("Claude (⌘J)")
                }
            }
        }
        .inspector(isPresented: $app.claudeOpen) {
            ClaudePanel()
                .inspectorColumnWidth(min: 340, ideal: 420, max: 720)
        }
        .sheet(item: $app.editingTask) { task in
            TaskEditor(taskId: task.id, fallback: task)
        }
        .sheet(item: $app.newTask) { draft in
            NewTaskSheet(base: draft.base)
        }
        .sheet(isPresented: $app.showSearch) { CommandMenu() }
        .sheet(isPresented: $app.showNewProject) { NewProjectSheet() }
        .sheet(item: $web.sheetPage) { page in
            WebSheet(path: page.path)
        }
        .task {
            async let a: () = Home.shared.refresh()
            async let b: () = TaskStore.shared.load()
            _ = await (a, b)
            await Outbox.shared.flush()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await Outbox.shared.flush()
                await Home.shared.refresh()
                await TaskStore.shared.refresh()
            }
        }
    }
}

/// The page for a sidebar row.
struct SectionRoot: View {
    var route: Route

    var body: some View {
        switch route {
        case .dashboard: DashboardPage()
        case .focus: FocusPage()
        case .music: MusicPage()
        case .notes: NotesPage(folder: nil)
        case .documents: DocumentsPage()
        case .content: ContentPage()
        case .whiteboard, .archive, .portfolio, .agents: WebSection(route: route)
        case .health: HealthPage()
        case .x: XFeedPage()
        case .inspiration: InspirationPage()
        case .messages: MessagesPage()
        case .allTasks: AllTasksPage()
        case .projects: ProjectsPage()
        case .project(let id): ProjectPage(projectId: id).id(id)
        case .trash: TrashPage()
        }
    }
}

/// The toast, floating on glass at the bottom of the page.
struct ToastView: View {
    @Environment(Toasts.self) private var toasts

    var body: some View {
        ZStack {
            if let toast = toasts.current {
                HStack(spacing: Space.m) {
                    Text(toast.text).textStyle(.preview, color: .text).lineLimit(2)
                    if let undo = toast.undo {
                        Button("Undo") {
                            undo()
                            toasts.current = nil
                        }
                        .buttonStyle(.plain)
                        .font(.geist(.preview, medium: true))
                        .foregroundStyle(Color.ink)
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.row)
                .glassEffect(.regular, in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
            }
        }
        .animation(Motion.snappy, value: toasts.current)
    }
}

/// Sign in with a code made on a signed-in device (Settings › Devices on the web).
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Image("Logo")
                .resizable()
                .frame(width: 88, height: 88)
                .clipShape(.rect(cornerRadius: Radius.logo))
                .padding(.bottom, Space.xl)
            Text("LukeOS").textStyle(.title, medium: true, color: .ink)
            Text("Enter the code from Settings › Devices.")
                .textStyle(.control, color: .mutedText)
                .padding(.top, Space.line)

            TextField("", text: $code, prompt: Text("ABCDE-23456").foregroundStyle(Color.disabled))
                .textFieldStyle(.plain)
                .font(.geistMono(.section))
                .multilineTextAlignment(.center)
                .focused($focused)
                .onSubmit(submit)
                .padding(.vertical, Space.m)
                .frame(width: 300)
                .background(Color.card, in: .rect(cornerRadius: Radius.field))
                .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.strokeStrong, lineWidth: 1))
                .padding(.top, Space.xxl)
                .onChange(of: code) { _, new in
                    error = nil
                    let f = format(new.contains("/") ? String(new.split(separator: "/").last ?? "") : new)
                    if f != new { code = f }
                }

            if let error {
                Text(error).textStyle(.meta, color: .notification).padding(.top, Space.m)
            }

            Button(action: submit) {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Text("Sign in") }
                }
                .frame(width: 276)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .disabled(code.filter { $0.isLetter || $0.isNumber }.count < 6 || busy)
            .padding(.top, Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page.ignoresSafeArea())
        .onAppear { focused = true }
    }

    /// Upper case, with the dash after five characters.
    private func format(_ s: String) -> String {
        let raw = s.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(10)
        return raw.count > 5 ? "\(raw.prefix(5))-\(raw.dropFirst(5))" : String(raw)
    }

    private func submit() {
        guard !busy else { return }
        busy = true
        Task {
            do {
                try await LukeAPI.shared.signIn(code: code)
                app.signedIn = true
            } catch {
                self.error = (error as? APIError) == .offline ? "You're offline." : "That code didn't work."
            }
            busy = false
        }
    }
}
