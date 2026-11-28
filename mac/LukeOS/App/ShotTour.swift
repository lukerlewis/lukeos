import AppKit
import SwiftUI

/// `-demo -shots <folder>`: walks every page in light and dark, saves a picture of each, then quits.
/// The pictures are taken from the window server (so Liquid Glass shows as it does on screen); if that
/// isn't allowed, the window draws itself into a bitmap instead (no glass blur).
enum ShotTour {
    private static var folder: URL?
    private static var count = 0
    private(set) static var method = ""

    @MainActor static func runIfAsked() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-shots"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        folder = dir
        Task { @MainActor in
            await run()
            try? "capture: \(method)\n".write(to: dir.appending(path: "capture-method.txt"), atomically: true, encoding: .utf8)
            UserDefaults.standard.removeObject(forKey: "appearance")
            NSApp.terminate(nil)
        }
    }

    private static let noteId = "a1f44d5d-8de9-4b1f-8446-cbcd463bf195"
    private static let documentId = "93e1e741-f28f-4cf3-840e-362a0c87314b"
    private static let projectId = "12ac250b-2a67-434d-a1c3-73eaca86549a"
    private static let inspirationId = "fa3d0929-d7aa-42a6-9660-4ab77e9dec5a"
    private static let packageId = "a03841a3-f51f-4fe5-9636-6ab81e7c31ae"

    @MainActor private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true } ?? NSApp.windows.first { $0.contentView != nil && $0.isVisible }
    }

    @MainActor private static func run() async {
        let app = AppModel.shared
        let only = ProcessInfo.processInfo.arguments.firstIndex(of: "-shotsOnly").flatMap { i -> String? in
            let a = ProcessInfo.processInfo.arguments
            return i + 1 < a.count ? a[i + 1] : nil
        }
        NSApp.activate(ignoringOtherApps: true)
        await wait(1.5)
        if ProcessInfo.processInfo.arguments.contains("-shotsDebug") {
            for w in NSApp.windows {
                print("window", w.windowNumber, w.identifier?.rawValue ?? "-", type(of: w), w.frame, "visible", w.isVisible, "screen", w.screen?.frame ?? .zero)
            }
            print("screens", NSScreen.screens.map(\.frame))
        }
        // `-demo -shots <folder>` makes AppKit read the folder as a file to open, which skips the first window: open it with Window › Main Window.
        for _ in 0..<12 where NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true }) == nil {
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            if let item = menus.flatMap(\.items).first(where: { $0.title == "Main Window" && $0.action != nil && !$0.hasSubmenu }), let action = item.action {
                NSApp.sendAction(action, to: item.target, from: item)
            }
            await wait(0.8)
        }
        if let w = mainWindow {
            let screen = w.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let size = NSSize(width: min(1440, screen.width), height: min(900, screen.height))
            w.setFrame(NSRect(x: screen.minX + (screen.width - size.width) / 2, y: screen.maxY - size.height, width: size.width, height: size.height), display: true)
            w.makeKeyAndOrderFront(nil)
        }
        app.claudeOpen = false
        app.moreOpen = true
        UserDefaults.standard.set(7, forKey: "healthRange")
        UserDefaults.standard.set(7, forKey: "focusStatsDays")
        await TaskStore.shared.load()
        await MusicModel.shared.load()

        for dark in [false, true] {
            setAppearance(dark: dark)
            await wait(0.8)
            let mode = dark ? "dark" : "light"
            func shot(_ name: String, wait seconds: Double = 1.6, _ set: () -> Void) async {
                if let only, !name.contains(only) { return }
                set()
                await wait(seconds)
                capture("\(name)-\(mode)")
            }

            // The main pages, in the sidebar's order.
            await shot("dashboard-work") { app.go(.dashboard); app.area = .work; TaskStore.shared.view.layout = "list" }
            await shot("dashboard-life") { app.area = .life }
            await shot("dashboard-board") { app.area = .work; TaskStore.shared.view.layout = "board" }
            TaskStore.shared.view.layout = "list"
            await shot("focus-pomodoro") { app.go(.focus); FocusTimer.shared.showStats = false; FocusTimer.shared.state.mode = .pomodoro }
            await shot("focus-sprint") {
                FocusTimer.shared.state.mode = .sprint
                if FocusTimer.shared.state.sprintTasks.isEmpty {
                    let today = TaskStore.shared.tasks.filter { $0.bucket == .today && $0.status != .done && $0.area == .work }.prefix(3)
                    FocusTimer.shared.state.sprintTasks = today.enumerated().map { SprintTask(id: $1.id, title: $1.title, done: $0 == 0) }
                }
            }
            await shot("focus-stats") { FocusTimer.shared.showStats = true }
            FocusTimer.shared.showStats = false
            FocusTimer.shared.state.mode = .pomodoro
            await shot("music-library") { app.go(.music); UserDefaults.standard.set("library", forKey: "musicTab"); AudioPlayer.shared.cue(MusicModel.shared.songs) }
            await shot("music-playlists") { UserDefaults.standard.set("playlists", forKey: "musicTab") }
            if let p = MusicModel.shared.playlists.first(where: { ($0.count ?? 0) > 0 }) ?? MusicModel.shared.playlists.first {
                await shot("music-playlist") { app.paths[.music] = [.playlist(p)] }
            }
            app.paths[.music] = []
            UserDefaults.standard.set("library", forKey: "musicTab")
            AudioPlayer.shared.stop()
            await shot("notes") { app.go(.notes) }
            await shot("note") { app.paths[.notes] = [.note(noteId)] }
            app.paths[.notes] = []
            await shot("documents") { app.go(.documents) }
            await shot("document") { app.paths[.documents] = [.document(documentId)] }
            app.paths[.documents] = []
            await shot("content-packages") { UserDefaults.standard.set("Packages", forKey: "contentTab"); app.go(.content) }
            await shot("content-ideas") { UserDefaults.standard.set("Ideas", forKey: "contentTab") }
            await shot("content-radar") { UserDefaults.standard.set("Radar", forKey: "contentTab") }
            UserDefaults.standard.set("Packages", forKey: "contentTab")
            await shot("package") { app.paths[.content] = [.package(packageId)] }
            app.paths[.content] = []
            await shot("whiteboard", wait: 3) { app.go(.whiteboard) }
            await shot("health") { app.go(.health) }
            await shot("health-day") { app.paths[.health] = [.healthDay(HealthModel.shared.today)] }
            app.paths[.health] = []
            await shot("x-feed") { app.go(.x) }
            await shot("inspiration", wait: 2.2) { app.go(.inspiration) }
            await shot("inspiration-item") { app.paths[.inspiration] = [.inspiration(inspirationId)] }
            app.paths[.inspiration] = []
            await shot("work-archive", wait: 3) { app.go(.archive) }
            await shot("portfolio", wait: 3) { app.go(.portfolio) }
            await shot("agents", wait: 3) { app.go(.agents) }
            await shot("messages") { app.go(.messages) }
            await shot("all-tasks") { app.go(.allTasks) }
            await shot("projects") { app.go(.projects) }
            await shot("project-list") { UserDefaults.standard.set("list", forKey: "projectTab"); app.go(.project(projectId)) }
            await shot("project-board") { UserDefaults.standard.set("board", forKey: "projectTab") }
            await shot("project-notes") { UserDefaults.standard.set("notes", forKey: "projectTab") }
            await shot("project-links") { UserDefaults.standard.set("links", forKey: "projectTab") }
            UserDefaults.standard.set("list", forKey: "projectTab")
            await shot("trash") { app.go(.trash) }

            // Things that open on top.
            await shot("task-editor") {
                app.go(.dashboard)
                app.editingTask = TaskStore.shared.task("7ffc6a13-a2cd-4d97-b954-1ad110ff931f") ?? TaskStore.shared.tasks.first { $0.area == .work && $0.bucket == .today }
            }
            app.editingTask = nil
            await wait(0.6)
            await shot("new-task") { app.newTask = NewTaskDraft(base: ["area": "work"]) }
            app.newTask = nil
            await wait(0.6)
            await shot("command-menu") { app.showSearch = true }
            app.showSearch = false
            await wait(0.6)
            await shot("claude-panel", wait: 4.5) {
                app.claudeOpen = true
                ClaudeSession.shared.mode = .chat
                if ClaudeSession.shared.items.isEmpty { ClaudeSession.shared.send("What should I do first today?") }
            }
            if ProcessInfo.processInfo.arguments.contains("-claudeLive") {
                // The real command line tool: signed out, this shows the sign-in card.
                await shot("claude-live", wait: 14) {
                    ClaudeSession.shared.newChat()
                    ClaudeSession.shared.send("What should I do first today?")
                }
                print("claude live: needsLogin \(ClaudeSession.shared.needsLogin) cliMissing \(ClaudeSession.shared.cliMissing) working \(ClaudeSession.shared.isWorking) model \(ClaudeSession.shared.model ?? "-") items \(ClaudeSession.shared.items.map { "\($0.kind):\($0.text.prefix(60))" })")
                await shot("claude-terminal", wait: 8) { ClaudeSession.shared.mode = .terminal }
                ClaudeSession.shared.mode = .chat
                ClaudeSession.shared.newChat()
            }
            app.claudeOpen = false
            await wait(0.6)
            if only == nil || "settings".contains(only!) {
                openSettings()
                await wait(1.2)
                if let w = NSApp.windows.first(where: { $0.isVisible && $0 !== mainWindow && $0.sheetParent == nil && $0.parent == nil && $0.contentView != nil && $0.styleMask.contains(.titled) }) {
                    capture("settings-\(mode)", window: w)
                    w.close()
                }
            }
            await shot("sign-in") { app.signedIn = false }
            app.signedIn = true
            await wait(0.8)
        }
    }

    @MainActor private static func setAppearance(dark: Bool) {
        UserDefaults.standard.set(dark ? "dark" : "light", forKey: "appearance")
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    @MainActor private static func openSettings() {
        let item = NSApp.mainMenu?.items.first?.submenu?.items.first { $0.title.hasPrefix("Settings") || $0.title.hasPrefix("Preferences") }
        if let item, let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        }
    }

    private static func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    // MARK: Taking the picture

    @MainActor private static func capture(_ name: String, window: NSWindow? = nil) {
        guard let folder, let window = window ?? mainWindow else { print("shot \(name): no window"); return }
        count += 1
        let file = folder.appending(path: String(format: "%02d-%@.png", count, name))
        // Sheets and popovers are windows of their own: draw them over the main one.
        let onTop = NSApp.windows.filter { w in
            w !== window && w.isVisible && (w.sheetParent === window || w.parent === window || w.parent?.sheetParent === window || w.parent?.parent === window)
        }
        if let base = serverImage(of: window) {
            let scale = CGFloat(base.width) / max(window.frame.width, 1)
            var image = base
            if !onTop.isEmpty, let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
                for w in onTop {
                    guard let top = serverImage(of: w) else { continue }
                    let x = (w.frame.minX - window.frame.minX) * scale
                    let y = (w.frame.minY - window.frame.minY) * scale
                    ctx.draw(top, in: CGRect(x: x, y: y, width: CGFloat(top.width), height: CGFloat(top.height)))
                }
                image = ctx.makeImage() ?? base
            }
            method = "window server (CGWindowListCreateImage)"
            write(NSBitmapImageRep(cgImage: image), to: file)
            return
        }
        // No picture from the window server: let the window draw itself.
        guard let rep = drawn(window) else { print("shot \(name): couldn't draw"); return }
        method = "the window draws itself (CALayer.render); used when the screen is locked"
        if !onTop.isEmpty, let base = rep.cgImage,
           let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let scale = CGFloat(base.width) / max(window.frame.width, 1)
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
            // A sheet dims what's behind it.
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.18))
            ctx.fill(CGRect(x: 0, y: 0, width: base.width, height: base.height))
            for w in onTop {
                guard let top = drawn(w)?.cgImage else { continue }
                ctx.draw(top, in: CGRect(x: (w.frame.minX - window.frame.minX) * scale, y: (w.frame.minY - window.frame.minY) * scale,
                                         width: CGFloat(top.width), height: CGFloat(top.height)))
            }
            if let image = ctx.makeImage() { write(NSBitmapImageRep(cgImage: image), to: file); return }
        }
        write(rep, to: file)
    }

    /// The window drawing itself: its layer tree rendered into a bitmap at 2x (`-shotsCache` uses NSView.cacheDisplay instead).
    @MainActor private static func drawn(_ window: NSWindow) -> NSBitmapImageRep? {
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        if !ProcessInfo.processInfo.arguments.contains("-shotsCache"), let layer = view.layer {
            let scale: CGFloat = 2
            let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
            if w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.scaleBy(x: scale, y: scale)
                if layer.isGeometryFlipped || view.isFlipped {
                    ctx.translateBy(x: 0, y: view.bounds.height)
                    ctx.scaleBy(x: 1, y: -1)
                }
                layer.render(in: ctx)
                if let image = ctx.makeImage() { return NSBitmapImageRep(cgImage: image) }
            }
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private static func write(_ rep: NSBitmapImageRep, to file: URL) {
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// One flat colour all over: what the window server hands back while the screen is locked or recording isn't allowed.
    private static func isBlank(_ image: CGImage) -> Bool {
        let n = 24
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = ctx.data else { return false }
        let px = data.bindMemory(to: UInt32.self, capacity: n * n)
        let first = px[n + 1]
        var same = 0
        for i in 0..<(n * n) where px[i] == first { same += 1 }
        return same > n * n * 97 / 100
    }

    private typealias WindowImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// The window as the window server draws it. The call was taken out of the SDK's headers but still exists,
    /// and an app may always picture its own windows. Nil if it's gone or comes back blank.
    @MainActor private static func serverImage(of window: NSWindow) -> CGImage? {
        guard window.windowNumber > 0, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(symbol, to: WindowImage.self)
        // .optionIncludingWindow = 1 << 3; .boundsIgnoreFraming = 1 << 0, .bestResolution = 1 << 3.
        guard let image = fn(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue(),
              image.width > 8, image.height > 8, !isBlank(image) else { return nil }
        return image
    }
}
