import AppKit
import SwiftUI

@main
struct LukeOSMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppModel.shared
    @State private var toasts = Toasts.shared
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        Window("LukeOS", id: "main") {
            RootView()
                .environment(app)
                .environment(toasts)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .tint(.ink)
                .frame(minWidth: 940, minHeight: 600)
                .onOpenURL { app.handle(url: $0) }
        }
        .defaultSize(width: 1360, height: 880)
        .windowToolbarStyle(.unified)
        .commands { LukeCommands() }

        Settings {
            SettingsView()
                .environment(app)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .tint(.ink)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        Task { @MainActor in ShotTour.runIfAsked() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { sender.windows.first { $0.identifier?.rawValue.contains("main") == true }?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            ClaudeSession.shared.stopProcess()
            FocusTimer.shared.save()
        }
    }
}

extension Notification.Name {
    /// Asks every open page to fetch again (⌘R, or after Claude changed something).
    static let lukeOSRefresh = Notification.Name("lukeOSRefresh")
}

extension View {
    /// Loads when the page opens, and again on ⌘R, after Claude's turn, and when offline changes have been sent.
    func loads(_ load: @escaping () async -> Void) -> some View {
        self.task { await load() }
            .onReceive(NotificationCenter.default.publisher(for: .lukeOSRefresh)) { _ in Task { await load() } }
            .onReceive(NotificationCenter.default.publisher(for: .lukeOSSynced)) { _ in Task { await load() } }
    }
}

/// The menu bar: everything the window can do, with keyboard shortcuts.
struct LukeCommands: Commands {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let app = AppModel.shared

        CommandGroup(replacing: .newItem) {
            Button("New Task") { app.newTask = NewTaskDraft(base: Self.newTaskBase()) }
                .keyboardShortcut("n")
            Button("New Note") { Task { await NotesModel.newNote(folder: nil, project: nil) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Document") { Task { await DocumentsModel.newDocument() } }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Project…") { app.showNewProject = true }
        }

        CommandGroup(after: .sidebar) {
            Button(app.claudeOpen ? "Hide Claude" : "Show Claude") { app.claudeOpen.toggle() }
                .keyboardShortcut("j")
            Divider()
            Button("Work") { app.area = .work }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Life") { app.area = .life }.keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button("Reload") {
                NotificationCenter.default.post(name: .lukeOSRefresh, object: nil)
                Task { await TaskStore.shared.refresh(); await Home.shared.refresh() }
            }
            .keyboardShortcut("r")
            Divider()
        }

        SwiftUI.CommandMenu("Go") {
            Button("Search…") { app.showSearch = true }.keyboardShortcut("k")
            Button("Back") { if !app.path.isEmpty { app.path.removeLast() } }
                .keyboardShortcut("[")
                .disabled(app.path.isEmpty)
            Divider()
            ForEach(Array(Route.main.enumerated()), id: \.element) { i, r in
                Button(r.label) { app.go(r) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            ForEach(Route.more, id: \.self) { r in
                if r == .messages {
                    Button(r.label) { app.go(r) }.keyboardShortcut("7")
                } else if r == .allTasks {
                    Button(r.label) { app.go(r) }.keyboardShortcut("8")
                } else {
                    Button(r.label) { app.go(r) }
                }
            }
            Divider()
            Button("Projects") { app.go(.projects) }.keyboardShortcut("9")
            Button("Trash") { app.go(.trash) }
        }

        SwiftUI.CommandMenu("Focus") {
            let timer = FocusTimer.shared
            Button(timer.isRunning ? "Pause" : "Start") { timer.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Reset") { timer.reset() }
            Divider()
            Button("Stats") { app.go(.focus); FocusTimer.shared.showStats = true }
        }

        SwiftUI.CommandMenu("Music") {
            let player = AudioPlayer.shared
            Button(player.isPlaying ? "Pause" : "Play") { player.toggle() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(player.current == nil)
            Button("Next") { player.next() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(player.current == nil)
            Button("Previous") { player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(player.current == nil)
            Divider()
            Button("Skip Forward 30 Seconds") { player.skip(30) }.disabled(player.current == nil)
            Button("Skip Back 15 Seconds") { player.skip(-15) }.disabled(player.current == nil)
        }

        SwiftUI.CommandMenu("Claude") {
            let claude = ClaudeSession.shared
            Button("Ask Claude…") { claude.focusComposer() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Button("Ask About This Page") { claude.attachPage() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("New Chat") { claude.newChat() }
                .keyboardShortcut("n", modifiers: [.command, .control])
            Button("Stop") { claude.interrupt() }
                .keyboardShortcut(".")
                .disabled(!claude.isWorking)
            Divider()
            Button("Chat") { app.claudeOpen = true; claude.mode = .chat }
            Button("Terminal") { app.claudeOpen = true; claude.mode = .terminal }
        }

        // The app keeps running with its window closed (music, timers), so there's a way back to it.
        CommandGroup(before: .windowArrangement) {
            Button("Main Window") { openWindow(id: "main") }.keyboardShortcut("0")
        }

        CommandGroup(replacing: .help) {
            Button("Open LukeOS on the Web") { NSWorkspace.shared.open(SharedConfig.baseURL) }
        }
    }

    /// A new task starts in the area on screen, and in the open project.
    @MainActor static func newTaskBase() -> Input {
        let app = AppModel.shared
        if case .project(let id) = app.route { return ["projectId": .string(id), "area": "work"] }
        return ["area": .string(app.area.rawValue)]
    }
}
