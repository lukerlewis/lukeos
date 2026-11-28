import Foundation

/// Settings for the Mac app. Same names as the iPhone app's, so the shared files work with both.
enum SharedConfig {
    /// The LukeOS server. Set per build with LUKEOS_BASE_URL; `-baseURL <url>` overrides it at launch.
    static var baseURL: URL {
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-baseURL"),
           i + 1 < ProcessInfo.processInfo.arguments.count,
           let url = URL(string: ProcessInfo.processInfo.arguments[i + 1]) {
            return url
        }
        let raw = Bundle.main.object(forInfoDictionaryKey: "LukeOSBaseURL") as? String ?? ""
        return URL(string: raw.isEmpty || raw.contains("$(") ? "https://lukeos-kappa.vercel.app" : raw)!
    }

    /// Demo mode serves bundled sample data instead of the network (launch with `-demo`).
    static var isDemo: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }

    static var defaults: UserDefaults { .standard }

    /// Where the app keeps its offline copy: ~/Library/Application Support/LukeOS (a separate folder for demo mode).
    static let containerURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appending(path: isDemo ? "LukeOS Demo" : "LukeOS", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
}

/// The sign-in token, kept in a file only Luke's account can read (as `gh` and `claude` keep theirs).
/// A file rather than the Keychain, so a rebuilt app never stops to ask for the Keychain password.
enum TokenStore {
    private static let file = SharedConfig.containerURL.appending(path: "session")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: String?
    nonisolated(unsafe) private static var read = false

    static var token: String? {
        lock.lock()
        defer { lock.unlock() }
        if !read {
            read = true
            cached = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            if cached?.isEmpty == true { cached = nil }
        }
        return cached
    }

    static func save(_ token: String) {
        lock.lock()
        defer { lock.unlock() }
        cached = token
        read = true
        FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        cached = nil
        read = true
        try? FileManager.default.removeItem(at: file)
    }
}
