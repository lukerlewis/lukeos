import AppKit
import SwiftTerm
import SwiftUI

/// The full Claude Code command line tool in a real terminal, for everything the chat doesn't draw
/// (slash commands, /login, long coding sessions). It carries on the chat's conversation where there is one.
struct ClaudeTerminal: View {
    @State private var claude = ClaudeSession.shared
    @State private var ended = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            TerminalHost(command: claude.terminalCommand(), dark: scheme == .dark, ended: $ended)
                .id(claude.terminalRun)
                .padding(.leading, Space.s)
                .padding(.vertical, Space.xs)
            if ended {
                VStack(spacing: Space.m) {
                    Text("Claude Code has closed.").textStyle(.control, color: .mutedText)
                    Button("Start Again") { ended = false; claude.terminalRun += 1 }
                        .buttonStyle(.glassProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.page.opacity(0.92))
            }
        }
        .background(Color.page)
    }
}

private struct TerminalHost: NSViewRepresentable {
    var command: String
    var dark: Bool
    @Binding var ended: Bool

    func makeCoordinator() -> Coordinator { Coordinator(ended: $ended) }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: .zero)
        view.processDelegate = context.coordinator
        view.font = NSFont.geistMono(13)
        paint(view)
        view.startProcess(executable: "/bin/zsh", args: ["-lic", command], environment: nil, execName: nil)
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {
        paint(view)
    }

    private func paint(_ view: LocalProcessTerminalView) {
        view.nativeBackgroundColor = NSColor(hex: dark ? 0x121212 : 0xFFFFFF)
        view.nativeForegroundColor = NSColor(hex: dark ? 0xE8E8E8 : 0x262626)
        view.caretColor = NSColor(hex: dark ? 0xF5F5F5 : 0x121212)
    }

    final class Coordinator: NSObject, LocalProcessTerminalViewDelegate {
        @Binding var ended: Bool
        init(ended: Binding<Bool>) { _ended = ended }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func processTerminated(source: TerminalView, exitCode: Int32?) {
            DispatchQueue.main.async {
                self.ended = true
                // Signing in may just have happened: let the chat try again.
                Task { @MainActor in
                    ClaudeSession.shared.needsLogin = false
                    ClaudeSession.shared.stopProcess()
                    await ClaudeSession.shared.checkCLI()
                }
            }
        }
    }
}
