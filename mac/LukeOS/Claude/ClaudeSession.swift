import AppKit
import Observation
import SwiftUI

/// Something Luke pointed Claude at: a task, a note, a project.
struct ClaudeContext: Identifiable, Hashable {
    var kind: String
    var id: String
    var title: String
}

/// One thing in the conversation: what Luke said, what Claude said, a tool Claude used, or a question for Luke.
struct ChatItem: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, tool, permission, notice }
    enum ToolState: Equatable { case running, done, failed, denied }

    var id: String
    var kind: Kind
    var text = ""
    var toolName = ""
    var toolDetail = ""
    var toolState = ToolState.running
    var context: [ClaudeContext] = []
    /// For a permission question: the request to answer, and what Claude wants to run.
    var requestId = ""
    var rawTool = ""
    var answered: Bool?
}

/// Claude Code, running on this Mac under the app. The app starts the `claude` command line tool that's
/// already installed and signed in, talks to it in its streaming format, and draws the conversation natively.
/// Claude gets LukeOS's own tools through the app's sign-in, so it can read and change anything Luke can.
@MainActor @Observable
final class ClaudeSession {
    static let shared = ClaudeSession()

    enum Mode: String { case chat, terminal }

    var mode: Mode = .chat
    var items: [ChatItem] = []
    var isWorking = false
    var draft = ""
    var attached: [ClaudeContext] = []
    /// The page on screen rides along with each message unless Luke takes it off.
    var includePage = true
    /// Bumped to put the cursor in the message box.
    var focusTick = 0
    var model: String?
    var needsLogin = false
    var cliMissing = false
    var cliVersion: String?
    /// Whether LukeOS's tools reached Claude this session.
    var toolsConnected: Bool?
    /// Bumped to start the terminal again.
    var terminalRun = 0

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var stdin: FileHandle?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private var errors = ""
    @ObservationIgnored private(set) var sessionId: String?
    @ObservationIgnored private var blocks: [Int: String] = [:]
    @ObservationIgnored private var partial: [String: String] = [:]
    @ObservationIgnored private var streamed = false
    @ObservationIgnored private var pendingInputs: [String: Any] = [:]
    @ObservationIgnored private var generation = 0

    private var alwaysAllow: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "claudeAlwaysAllow") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "claudeAlwaysAllow") }
    }

    private init() {}

    // MARK: Where Claude works

    /// Claude's folder on this Mac: ~/LukeOS, with a short note about where it is.
    static let folder: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: "LukeOS", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let note = dir.appending(path: "CLAUDE.md")
        if !FileManager.default.fileExists(atPath: note.path(percentEncoded: false)) {
            try? brief.write(to: note, atomically: true, encoding: .utf8)
        }
        return dir
    }()

    private static let brief = """
    # LukeOS

    You are Claude inside Luke's LukeOS Mac app. LukeOS is his personal app for projects, tasks, notes and documents.

    - Use the LukeOS tools to read and change his things. Never use the website for that.
    - Each message starts with a line in square brackets saying what Luke is looking at in the app. Treat "this", "here" and "it" as that.
    - Luke is not technical. Answer in plain words, short, with the outcome first.
    - Write about Luke in the third person in anything you save to LukeOS.
    - This folder (~/LukeOS) is yours for scratch files.
    """

    /// LukeOS's own tools, reached with the app's sign-in, so there is nothing for Luke to set up.
    private static func toolsFile() -> URL? {
        guard !SharedConfig.isDemo, let token = TokenStore.token else { return nil }
        let file = SharedConfig.containerURL.appending(path: "claude-tools.json")
        let config: [String: Any] = ["mcpServers": ["LukeOS": [
            "type": "http",
            "url": SharedConfig.baseURL.appending(path: "api/mcp").absoluteString,
            "headers": ["Authorization": "Bearer \(token)"],
        ]]]
        guard let data = try? JSONSerialization.data(withJSONObject: config) else { return nil }
        FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: data, attributes: [.posixPermissions: 0o600])
        return file
    }

    private static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The options every run of `claude` gets, chat or terminal.
    static func sharedOptions() -> String {
        var s = ""
        if let tools = toolsFile() {
            s += " --mcp-config \(quote(tools.path(percentEncoded: false))) --allowedTools mcp__LukeOS"
        }
        return s
    }

    /// The command the terminal runs: the full Claude Code, carrying on the chat where there is one.
    func terminalCommand() -> String {
        let base = "cd \(Self.quote(Self.folder.path(percentEncoded: false))) && "
        let options = Self.sharedOptions()
        if let id = sessionId, !needsLogin { return base + "(claude --resume \(id)\(options) || claude\(options))" }
        return base + "claude\(options)"
    }

    // MARK: Talking

    func focusComposer() {
        AppModel.shared.claudeOpen = true
        mode = .chat
        focusTick += 1
    }

    func attachPage() {
        includePage = true
        focusComposer()
    }

    func attach(kind: String, id: String, title: String) {
        let c = ClaudeContext(kind: kind, id: id, title: title.isEmpty ? "Untitled" : title)
        if !attached.contains(c) { attached.append(c) }
        focusComposer()
    }

    func send(_ text: String? = nil) {
        let body = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !isWorking else { return }
        if text == nil { draft = "" }
        AppModel.shared.claudeOpen = true
        mode = .chat

        var lines: [String] = []
        if includePage { lines.append("[Luke is looking at: \(AppModel.shared.contextLine)]") }
        for c in attached { lines.append("[Luke is asking about the \(c.kind) \"\(c.title)\" (id \(c.id))]") }
        lines.append(body)
        items.append(ChatItem(id: UUID().uuidString, kind: .user, text: body, context: attached))
        attached = []
        isWorking = true
        needsLogin = false

        // `-claudeLive` runs the real command line tool even on demo data (for checking the bridge).
        if SharedConfig.isDemo, !ProcessInfo.processInfo.arguments.contains("-claudeLive") { demoReply(to: body); return }
        guard ensureProcess() else { return }
        write(["type": "user", "message": ["role": "user", "content": lines.joined(separator: "\n\n")]])
    }

    func newChat() {
        stopProcess()
        sessionId = nil
        items = []
        isWorking = false
        needsLogin = false
        focusComposer()
    }

    /// Stops Claude mid-answer.
    func interrupt() {
        guard isWorking else { return }
        write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
        let mine = generation
        Task {
            try? await Task.sleep(for: .seconds(3))
            // It didn't stop on its own: end the process. The next message carries the conversation on.
            if isWorking, mine == generation { stopProcess(); finishTurn(note: "Stopped.") }
        }
    }

    /// A run that only said "not logged in" has nothing to carry on: the next message starts fresh, signed in.
    private func forgetSignedOutRun() {
        stopProcess()
        sessionId = nil
    }

    func stopProcess() {
        generation += 1
        process?.terminationHandler = nil
        if let h = process?.standardOutput as? Pipe { h.fileHandleForReading.readabilityHandler = nil }
        if let h = process?.standardError as? Pipe { h.fileHandleForReading.readabilityHandler = nil }
        try? stdin?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil
        stdin = nil
        buffer = Data()
    }

    /// Answers one of Claude's "may I?" questions.
    func answer(_ item: ChatItem, allow: Bool, always: Bool = false) {
        guard let i = items.firstIndex(where: { $0.id == item.id }), items[i].answered == nil else { return }
        items[i].answered = allow
        if always { alwaysAllow.insert(item.rawTool) }
        respond(item.requestId, allow: allow, input: pendingInputs.removeValue(forKey: item.requestId))
    }

    private func respond(_ requestId: String, allow: Bool, input: Any?) {
        let response: [String: Any] = allow
            ? ["behavior": "allow", "updatedInput": input ?? [String: Any]()]
            : ["behavior": "deny", "message": "Luke said no."]
        write(["type": "control_response", "response": ["subtype": "success", "request_id": requestId, "response": response]])
    }

    // MARK: The process

    private func ensureProcess() -> Bool {
        if let process, process.isRunning { return true }
        stopProcess()
        let p = Process()
        var command = "exec claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --permission-prompt-tool stdio"
        command += Self.sharedOptions()
        if let sessionId { command += " --resume \(sessionId)" }
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // A login shell, so `claude` is found wherever Luke's own Terminal finds it.
        p.arguments = ["-lic", command]
        p.currentDirectoryURL = Self.folder
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        p.environment = env
        let input = Pipe(), output = Pipe(), error = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = error
        let mine = generation
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in if ClaudeSession.shared.generation == mine { ClaudeSession.shared.received(data) } }
        }
        error.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in if ClaudeSession.shared.generation == mine { ClaudeSession.shared.errors += s } }
        }
        p.terminationHandler = { proc in
            let code = proc.terminationStatus
            Task { @MainActor in if ClaudeSession.shared.generation == mine { ClaudeSession.shared.ended(code) } }
        }
        errors = ""
        do {
            try p.run()
        } catch {
            cliMissing = true
            finishTurn(note: "Claude Code couldn't be started on this Mac.")
            return false
        }
        process = p
        stdin = input.fileHandleForWriting
        return true
    }

    private func write(_ object: [String: Any]) {
        guard let stdin, var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        try? stdin.write(contentsOf: data)
    }

    private func ended(_ code: Int32) {
        process = nil
        stdin = nil
        guard isWorking else { return }
        if code == 127 || errors.contains("command not found") {
            cliMissing = true
            finishTurn(note: "Claude Code isn't installed on this Mac yet.")
        } else if errors.localizedCaseInsensitiveContains("login") {
            needsLogin = true
            finishTurn(note: nil)
        } else {
            let last = errors.split(separator: "\n").last.map(String.init) ?? ""
            finishTurn(note: last.isEmpty ? "Claude stopped unexpectedly." : last)
        }
    }

    private func finishTurn(note: String?) {
        isWorking = false
        for i in items.indices where items[i].kind == .tool && items[i].toolState == .running { items[i].toolState = .failed }
        for i in items.indices where items[i].kind == .permission && items[i].answered == nil { items[i].answered = false }
        if let note { items.append(ChatItem(id: UUID().uuidString, kind: .notice, text: note)) }
    }

    private func received(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard line.first == UInt8(ascii: "{"), let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            handle(object)
        }
    }

    // MARK: What Claude sends

    private func handle(_ o: [String: Any]) {
        switch o["type"] as? String {
        case "system":
            guard o["subtype"] as? String == "init" else { return }
            sessionId = o["session_id"] as? String ?? sessionId
            model = (o["model"] as? String).map(Self.modelName)
            if let servers = o["mcp_servers"] as? [[String: Any]] {
                toolsConnected = servers.contains { ($0["name"] as? String ?? "").lowercased().contains("lukeos") && $0["status"] as? String == "connected" }
            }
        case "stream_event":
            guard o["parent_tool_use_id"] is NSNull || o["parent_tool_use_id"] == nil, let e = o["event"] as? [String: Any] else { return }
            stream(e)
        case "assistant":
            guard o["parent_tool_use_id"] is NSNull || o["parent_tool_use_id"] == nil,
                  let message = o["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return }
            for block in content {
                switch block["type"] as? String {
                case "text":
                    let text = block["text"] as? String ?? ""
                    if text.contains("Please run /login") || text.contains("Invalid API key") { needsLogin = true; continue }
                    if !streamed, !text.isEmpty { items.append(ChatItem(id: UUID().uuidString, kind: .assistant, text: text)) }
                case "tool_use":
                    guard let id = block["id"] as? String else { continue }
                    let name = block["name"] as? String ?? ""
                    let detail = Self.detail(name, block["input"] as? [String: Any] ?? [:])
                    if let i = items.firstIndex(where: { $0.id == id }) {
                        items[i].toolDetail = detail
                    } else {
                        items.append(ChatItem(id: id, kind: .tool, toolName: Self.toolTitle(name), toolDetail: detail, rawTool: name))
                    }
                default: break
                }
            }
        case "user":
            guard let message = o["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return }
            for block in content where block["type"] as? String == "tool_result" {
                guard let id = block["tool_use_id"] as? String, let i = items.firstIndex(where: { $0.id == id }) else { continue }
                if items[i].toolState == .running { items[i].toolState = block["is_error"] as? Bool == true ? .failed : .done }
            }
        case "control_request":
            guard let id = o["request_id"] as? String, let request = o["request"] as? [String: Any] else { return }
            guard request["subtype"] as? String == "can_use_tool" else { return }
            let name = request["tool_name"] as? String ?? ""
            let input = request["input"] ?? [String: Any]()
            if name.lowercased().contains("lukeos") || alwaysAllow.contains(name) {
                respond(id, allow: true, input: input)
                return
            }
            pendingInputs[id] = input
            var item = ChatItem(id: "ask-\(id)", kind: .permission)
            item.requestId = id
            item.rawTool = name
            item.toolName = request["display_name"] as? String ?? Self.toolTitle(name)
            item.toolDetail = Self.detail(name, input as? [String: Any] ?? [:], full: true)
            item.text = request["description"] as? String ?? ""
            items.append(item)
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        case "result":
            let text = o["result"] as? String ?? ""
            if o["is_error"] as? Bool == true {
                if text.contains("/login") || text.localizedCaseInsensitiveContains("not logged in") || text.contains("Invalid API key") {
                    needsLogin = true
                    finishTurn(note: nil)
                    forgetSignedOutRun()
                } else {
                    finishTurn(note: text.isEmpty ? "Something went wrong." : text)
                }
            } else {
                finishTurn(note: nil)
                if needsLogin { forgetSignedOutRun() }
            }
            // Claude may have changed things: every open page fetches again.
            NotificationCenter.default.post(name: .lukeOSRefresh, object: nil)
            Task { await TaskStore.shared.refresh(); await Home.shared.refresh() }
        default: break
        }
    }

    private func stream(_ e: [String: Any]) {
        switch e["type"] as? String {
        case "message_start":
            blocks = [:]
            streamed = true
        case "content_block_start":
            guard let index = e["index"] as? Int, let block = e["content_block"] as? [String: Any] else { return }
            if block["type"] as? String == "text" {
                let id = UUID().uuidString
                blocks[index] = id
                items.append(ChatItem(id: id, kind: .assistant, text: block["text"] as? String ?? ""))
            } else if block["type"] as? String == "tool_use", let id = block["id"] as? String {
                let name = block["name"] as? String ?? ""
                blocks[index] = id
                partial[id] = ""
                items.append(ChatItem(id: id, kind: .tool, toolName: Self.toolTitle(name), rawTool: name))
            }
        case "content_block_delta":
            guard let index = e["index"] as? Int, let id = blocks[index], let delta = e["delta"] as? [String: Any],
                  let i = items.lastIndex(where: { $0.id == id }) else { return }
            if let text = delta["text"] as? String {
                items[i].text += text
            } else if let json = delta["partial_json"] as? String {
                partial[id, default: ""] += json
            }
        case "content_block_stop":
            guard let index = e["index"] as? Int, let id = blocks[index], let i = items.lastIndex(where: { $0.id == id }) else { return }
            if items[i].kind == .tool, let raw = partial.removeValue(forKey: id)?.data(using: .utf8),
               let input = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
                items[i].toolDetail = Self.detail(items[i].rawTool, input)
            }
            if items[i].kind == .assistant, items[i].text.contains("Please run /login") {
                items.remove(at: i)
                needsLogin = true
            }
        default: break
        }
    }

    // MARK: Words for tools

    private static func modelName(_ id: String) -> String {
        let parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "[").first.map(String.init) ?? id
        let words = parts.split(separator: "-")
        guard let family = words.first else { return id }
        let version = words.dropFirst().prefix(2).filter { $0.count <= 2 }.joined(separator: ".")
        return family.capitalized + (version.isEmpty ? "" : " \(version)")
    }

    /// "mcp__LukeOS__create_task" reads "Create task"; "Bash" stays "Bash".
    static func toolTitle(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else {
            switch name {
            case "Bash": return "Run a command"
            case "Read": return "Read a file"
            case "Write": return "Write a file"
            case "Edit", "MultiEdit": return "Edit a file"
            case "Glob", "Grep": return "Search files"
            case "WebSearch": return "Search the web"
            case "WebFetch": return "Read a web page"
            case "Task", "Agent": return "Hand off to a helper"
            case "TodoWrite": return "Update its plan"
            default: return name
            }
        }
        let last = name.components(separatedBy: "__").last ?? name
        let words = last.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The one detail worth showing for a tool: the command, the file, the title.
    static func detail(_ name: String, _ input: [String: Any], full: Bool = false) -> String {
        let keys = ["command", "file_path", "path", "pattern", "query", "url", "title", "name", "text", "description", "prompt", "id"]
        for key in keys {
            if let v = input[key] as? String, !v.isEmpty {
                let one = full ? v : v.replacingOccurrences(of: "\n", with: " ")
                return full || one.count <= 90 ? one : String(one.prefix(90)) + "…"
            }
        }
        if full, let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys]), let s = String(data: data, encoding: .utf8), s != "{\n\n}" {
            return s
        }
        return ""
    }

    // MARK: Checking the Mac

    /// Looks for the `claude` command (for Settings).
    func checkCLI() async {
        let version = await Task.detached { () -> String? in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lic", "claude --version"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            guard (try? p.run()) != nil else { return nil }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) }
        }.value
        cliVersion = version
        cliMissing = version == nil
    }

    // MARK: Demo

    /// In demo mode there is no Claude to run; a short made-up answer shows how the panel looks.
    private func demoReply(to text: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            let tool = ChatItem(id: UUID().uuidString, kind: .tool, toolName: "Get today", toolDetail: "", rawTool: "mcp__LukeOS__get_today")
            items.append(tool)
            try? await Task.sleep(for: .milliseconds(700))
            if let i = items.firstIndex(where: { $0.id == tool.id }) { items[i].toolState = .done }
            let reply = "Here's today at a glance:\n\n- **Signal:** 3 tasks, starting with the portfolio case study.\n- **Noise:** 4 small ones, about 40 minutes in all.\n\nWant me to move anything to tomorrow?"
            let id = UUID().uuidString
            items.append(ChatItem(id: id, kind: .assistant))
            for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                try? await Task.sleep(for: .milliseconds(18))
                if let i = items.firstIndex(where: { $0.id == id }) { items[i].text += (items[i].text.isEmpty ? "" : " ") + String(word) }
            }
            isWorking = false
        }
    }
}

/// "Ask Claude" in a right-click menu: opens the panel with this thing attached.
struct AskClaudeButton: View {
    var kind: String
    var id: String
    var title: String

    var body: some View {
        Button("Ask Claude", systemImage: "sparkle") {
            ClaudeSession.shared.attach(kind: kind, id: id, title: title)
        }
    }
}
