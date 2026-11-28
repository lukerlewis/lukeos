import SwiftUI

/// Settings (⌘,): how the app looks, Claude on this Mac, what's waiting to sync, and signing out.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("appearance") private var appearance = "system"
    @State private var claude = ClaudeSession.shared
    @State private var outbox = Outbox.shared
    @State private var confirmSignOut = false
    @State private var checked = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section("Claude") {
                LabeledContent("Claude Code") {
                    if !checked {
                        ProgressView().controlSize(.small)
                    } else if let v = claude.cliVersion {
                        Text(v).foregroundStyle(Color.mutedText)
                    } else {
                        Button("Get Claude Code") { openInBrowser("https://claude.com/claude-code") }
                    }
                }
                LabeledContent("Folder") {
                    Button("~/LukeOS") { NSWorkspace.shared.open(ClaudeSession.folder) }.buttonStyle(.link)
                }
                Button("Sign In or Switch Account…") {
                    app.claudeOpen = true
                    claude.terminalRun += 1
                    claude.mode = .terminal
                    NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true }?.makeKeyAndOrderFront(nil)
                }
                Button("Ask Again Before Running Things") {
                    UserDefaults.standard.removeObject(forKey: "claudeAlwaysAllow")
                    Toasts.shared.show("Claude will ask again")
                }
            }
            Section("Sync") {
                LabeledContent("Time zone", value: TimeZone.current.identifier)
                LabeledContent("Waiting to send", value: outbox.items.isEmpty ? "Nothing" : "\(outbox.items.count)")
                Button("Clear Saved Copies") { Task { await ResponseCache.shared.clear(); Toasts.shared.show("Cleared") } }
            }
            Section {
                Button("Devices, Notifications and Claude Connector…") { WebPages.shared.openWindowPath = "/settings" }
                Button("Sign Out…", role: .destructive) { confirmSignOut = true }
            } footer: {
                Text("LukeOS \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))\(SharedConfig.isDemo ? " · Demo" : "")")
                    .font(.geist(.meta))
                    .foregroundStyle(Color.mutedText)
            }
        }
        .formStyle(.grouped)
        .font(.geist(.control))
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Sign out of LukeOS on this Mac?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) {
                ClaudeSession.shared.stopProcess()
                Task { await app.signOut() }
            }
        }
        .task {
            await claude.checkCLI()
            checked = true
        }
    }
}
