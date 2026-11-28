import AppKit
import Observation
import SwiftUI

/// The pages in the sidebar, in the same order and groups as the website on a computer.
enum Route: Hashable {
    case dashboard, focus, music, notes, documents, content, whiteboard
    case health, x, inspiration, archive, portfolio, agents, messages, allTasks
    case projects
    case project(String)
    case trash

    static let main: [Route] = [.dashboard, .focus, .music, .notes, .documents, .content, .whiteboard]
    static let more: [Route] = [.health, .x, .inspiration, .archive, .portfolio, .agents, .messages, .allTasks]

    var label: String {
        switch self {
        case .dashboard: "Dashboard"
        case .focus: "Focus"
        case .music: "Music"
        case .notes: "Notes"
        case .documents: "Documents"
        case .content: "Content"
        case .whiteboard: "Whiteboard"
        case .health: "Health"
        case .x: "X feed"
        case .inspiration: "Inspiration"
        case .archive: "Work archive"
        case .portfolio: "Portfolio"
        case .agents: "Agents"
        case .messages: "Messages"
        case .allTasks: "All tasks"
        case .projects: "Projects"
        case .project: "Project"
        case .trash: "Trash"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .focus: "timer"
        case .music: "music.note"
        case .notes: "square.and.pencil"
        case .documents: "doc.text"
        case .content: "film.stack"
        case .whiteboard: "square.on.circle"
        case .health: "heart"
        case .x: "at"
        case .inspiration: "lightbulb"
        case .archive: "archivebox"
        case .portfolio: "globe"
        case .agents: "sparkles"
        case .messages: "bubble.left.and.bubble.right"
        case .allTasks: "checkmark.square"
        case .projects: "folder"
        case .project: "folder"
        case .trash: "trash"
        }
    }

    /// The page's address on the website (for web pages and "Copy link").
    var webPath: String {
        switch self {
        case .dashboard: "/"
        case .focus: "/focus"
        case .music: "/listen"
        case .notes: "/notes"
        case .documents: "/documents"
        case .content: "/content"
        case .whiteboard: "/whiteboard"
        case .health: "/health"
        case .x: "/x"
        case .inspiration: "/inspiration"
        case .archive: "/archive"
        case .portfolio: "/portfolio"
        case .agents: "/agents"
        case .messages: "/messages"
        case .allTasks: "/tasks"
        case .projects: "/projects"
        case .project(let id): "/projects/\(id)"
        case .trash: "/trash"
        }
    }
}

/// A page opened from inside a section (pushed, with a back button in the toolbar).
enum Dest: Hashable {
    case note(String)
    case folder(Folder)
    case document(String)
    case package(String)
    case inspiration(String)
    case playlist(Playlist)
    case healthDay(String)
}

/// What the new-task sheet starts with.
struct NewTaskDraft: Identifiable {
    var id = UUID()
    var base: Input = [:]
}

/// App-wide state: signed in or not, the open page, Work or Life, and what's open on top.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var signedIn: Bool = SharedConfig.isDemo || TokenStore.token != nil
    var route: Route = .dashboard {
        didSet { if route != oldValue { Home.shared.opened(route) } }
    }
    /// The pushed pages in each section, so coming back to a section reopens where Luke was.
    var paths: [Route: [Dest]] = [:]
    var path: [Dest] {
        get { paths[route] ?? [] }
        set { paths[route] = newValue }
    }

    /// Work or Life is chosen on each device; a computer starts on Work.
    var area: Area = Area(rawValue: UserDefaults.standard.string(forKey: "area") ?? "") ?? .work {
        didSet { UserDefaults.standard.set(area.rawValue, forKey: "area") }
    }
    /// Luke's "today" from the server (his time zone).
    var today: String = Day.today()

    var editingTask: LukeTask?
    var newTask: NewTaskDraft?
    var showSearch = false
    var showNewProject = false
    var moreOpen: Bool = UserDefaults.standard.bool(forKey: "sidebarMore") {
        didSet { UserDefaults.standard.set(moreOpen, forKey: "sidebarMore") }
    }
    var claudeOpen: Bool = UserDefaults.standard.bool(forKey: "claudeOpen") {
        didSet { UserDefaults.standard.set(claudeOpen, forKey: "claudeOpen") }
    }

    private init() {
        NotificationCenter.default.addObserver(forName: .lukeOSSignedOut, object: nil, queue: .main) { _ in
            Task { @MainActor in AppModel.shared.handleSignedOut() }
        }
        if signedIn { LukeAPI.shared.installCookie() }
        let args = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let a = value("-area").flatMap(Area.init(rawValue:)) { area = a }
        if args.contains("-claude") { claudeOpen = true }
        if args.contains("-noClaude") { claudeOpen = false }
        if let link = value("-link") { open(link) }
    }

    func handleSignedOut() {
        guard !SharedConfig.isDemo, signedIn else { return }
        TokenStore.clear()
        signedIn = false
    }

    func signOut() async {
        await LukeAPI.shared.signOut()
        await ResponseCache.shared.clear()
        signedIn = false
    }

    func go(_ route: Route) {
        if self.route == route { paths[route] = [] } else { self.route = route }
        if Route.more.contains(route) { moreOpen = true }
    }

    func push(_ dest: Dest) { path.append(dest) }

    /// Opens something by its type and id, wherever it lives (search results, messages, Claude's links).
    func open(type: String, id: String) {
        switch type {
        case "task": editingTask = TaskStore.shared.task(id) ?? LukeTask(id: id, title: "")
        case "note": route = .notes; paths[.notes] = [.note(id)]
        case "document": route = .documents; paths[.documents] = [.document(id)]
        case "package": route = .content; paths[.content] = [.package(id)]
        case "project": go(.project(id))
        case "inspiration": go(.inspiration); paths[.inspiration] = [.inspiration(id)]
        case "entry": go(.archive); WebPages.shared.open("/archive/\(id)", in: .archive)
        case "card": WebPages.shared.openWindowPath = "/cards/\(id)"
        case "whiteboard": go(.whiteboard); WebPages.shared.open("/whiteboard/\(id)", in: .whiteboard)
        case "routine": go(.agents); WebPages.shared.open("/agents/routines/\(id)", in: .agents)
        default: break
        }
    }

    /// Opens a LukeOS path (`/notes/<id>`, `/messages`, `/?task=<id>`), from a link or `lukeos://`.
    func open(_ path: String) {
        let clean = path.components(separatedBy: "?").first ?? path
        let parts = clean.split(separator: "/").map(String.init)
        if let q = URLComponents(string: path)?.queryItems, let id = q.first(where: { $0.name == "task" })?.value {
            route = .dashboard
            open(type: "task", id: id)
            return
        }
        guard let first = parts.first else { go(.dashboard); return }
        let id = parts.count > 1 ? parts[1] : nil
        switch first {
        case "notes": if let id { open(type: "note", id: id) } else { go(.notes) }
        case "documents": if let id { open(type: "document", id: id) } else { go(.documents) }
        case "content": if let id { open(type: "package", id: id) } else { go(.content) }
        case "projects": if let id { go(.project(id)) } else { go(.projects) }
        case "inspiration": if let id { open(type: "inspiration", id: id) } else { go(.inspiration) }
        case "messages": go(.messages)
        case "focus": go(.focus)
        case "listen": go(.music)
        case "health": go(.health)
        case "x": go(.x)
        case "tasks": go(.allTasks)
        case "trash": go(.trash)
        case "whiteboard": go(.whiteboard); if id != nil { WebPages.shared.open(path, in: .whiteboard) }
        case "archive": go(.archive); if id != nil { WebPages.shared.open(path, in: .archive) }
        case "portfolio": go(.portfolio)
        case "agents": go(.agents); if id != nil { WebPages.shared.open(path, in: .agents) }
        default: go(.dashboard)
        }
    }

    func handle(url: URL) {
        if url.scheme == "lukeos" {
            if let p = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value {
                open(p)
            } else if url.host() == "add-task" {
                newTask = NewTaskDraft()
            } else if let host = url.host() {
                let id = url.pathComponents.dropFirst().first ?? ""
                if ["task", "note", "document", "project"].contains(host) { open(type: host, id: id) } else { open("/\(host)") }
            }
        } else {
            var p = url.path()
            if let q = url.query() { p += "?\(q)" }
            open(p.isEmpty ? "/" : p)
        }
    }

    /// A short line saying what Luke is looking at, given to Claude with each message.
    var contextLine: String {
        var s = route.label
        if case .project(let id) = route, let p = TaskStore.shared.projects.first(where: { $0.id == id }) {
            s = "the project \"\(p.name)\" (project id \(id))"
        }
        if route == .dashboard { s = "Dashboard (\(area.label))" }
        switch path.last {
        case .note(let id): s += ", with the note \(id) open"
        case .document(let id): s += ", with the document \(id) open"
        case .folder(let f): s += ", in the notes folder \"\(f.name)\" (\(f.id))"
        case .inspiration(let id): s += ", with the Inspiration item \(id) open"
        case .playlist(let p): s += ", in the playlist \"\(p.title)\" (\(p.id))"
        default: break
        }
        if let t = editingTask { s += ", with the task \"\(t.title)\" (\(t.id)) open" }
        return s
    }
}

/// What the app reads as it opens (`/api/app/home`): today, unread counts, the scratch pad, settings.
@MainActor @Observable
final class Home {
    static let shared = Home()

    var data: AppHome?
    var unread: Int { data?.unreadMessages ?? 0 }
    var newFromClaude: Int { data?.newFromClaude ?? 0 }

    private init() {}

    func refresh() async {
        if data == nil, let cached = await ResponseCache.shared.read("app-home"),
           let home = try? LukeAPI.decoder.decode(AppHome.self, from: cached) {
            apply(home)
        }
        do {
            let raw = try await LukeAPI.shared.getData("api/app/home")
            let home = try LukeAPI.decoder.decode(AppHome.self, from: raw)
            await ResponseCache.shared.write("app-home", raw)
            apply(home)
            // The website keeps Luke's time zone in step with his device; so does the app.
            let zone = TimeZone.current.identifier
            if !SharedConfig.isDemo, home.timeZone != zone {
                await Repo.change("set_time_zone", ["timeZone": .string(zone)])
            }
        } catch APIError.signedOut {
            NotificationCenter.default.post(name: .lukeOSSignedOut, object: nil)
        } catch {}
    }

    private func apply(_ home: AppHome) {
        data = home
        AppModel.shared.today = home.today
        if let view = home.dashboardView { TaskStore.shared.view = view }
        if let settings = home.focus?.settings { FocusTimer.shared.settings = settings }
        NSApp.dockTile.badgeLabel = home.unreadMessages > 0 ? "\(home.unreadMessages)" : nil
    }

    /// Opening Messages or Documents clears its count, as on the web.
    func opened(_ route: Route) {
        if route == .messages, unread > 0 {
            data?.unreadMessages = 0
            NSApp.dockTile.badgeLabel = nil
            Task { await Repo.change("mark_messages_read", [:]) }
        }
        if route == .documents, newFromClaude > 0 {
            Task {
                try? await Task.sleep(for: .seconds(2))
                data?.newFromClaude = 0
                await Repo.change("mark_from_claude_seen", [:])
            }
        }
    }
}
