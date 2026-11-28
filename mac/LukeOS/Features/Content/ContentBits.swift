import SwiftUI

/// A thumbnail idea: a few words on a plain black, grey or white tile, like a video thumbnail. Always 16:9.
struct ThumbTile: View {
    var text: String
    var tone: String = "dark"
    var fontSize: CGFloat = 26
    var radius: CGFloat = Radius.control

    private var fill: Color {
        switch tone {
        case "light": Color(hex: 0xF2F2F2)
        case "mid": Color(hex: 0x636363)
        default: Color(hex: 0x121212)
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(fill)
            .overlay { if tone == "light" { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.black.opacity(0.1)) } }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Text(text)
                    .font(.custom("Geist-Medium", fixedSize: fontSize))
                    .tracking(-fontSize * 0.04)
                    .lineSpacing(-fontSize * 0.1)
                    .foregroundStyle(tone == "light" ? Color(hex: 0x121212) : .white)
                    .minimumScaleFactor(0.5)
                    .padding(fontSize * 0.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .accessibilityLabel(Text(text))
    }
}

/// Three dots: packaging, draft, formats.
struct ProgressDots: View {
    var progress: PackageProgress
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array([progress.packaging, progress.draft, progress.formats].enumerated()), id: \.offset) { _, on in
                Circle().fill(on ? Color.ink : Color.stroke).frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The lock on an idea: locked ones stay when Claude makes more.
struct LockToggle: View {
    var locked: Bool
    var label = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                if label { Text(locked ? "Locked" : "Lock") }
            }
            .font(.geist(.tag, medium: true))
            .foregroundStyle(locked ? Color.onSolid : Color.subtleText)
            .padding(.horizontal, label ? 8 : 0)
            .frame(minWidth: 26, minHeight: 26)
            .background(locked ? Color.ink : Color.card, in: RoundedRectangle(cornerRadius: 7))
            .overlay { if !locked { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.stroke) } }
        }
        .buttonStyle(.plain)
        .help(locked ? "Unlock" : "Lock so it stays")
        .accessibilityLabel(locked ? "Unlock" : "Lock so it stays")
    }
}

struct WaitingLine: View {
    var text = "Waiting for Claude's next check-in"
    var body: some View {
        HStack(spacing: Space.s) {
            Circle().fill(Color.icon).frame(width: 6, height: 6)
            Text(text).textStyle(.meta, color: .mutedText)
        }
    }
}

/// Luke's asks and Claude's answers, oldest first, with Cancel on the ones still waiting.
struct AskThreadView: View {
    var asks: [ContentAsk]
    var onCancel: ((ContentAsk) -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(asks.reversed()) { a in
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack {
                        Spacer(minLength: Space.section)
                        Text(a.label)
                            .textStyle(.preview, color: .text)
                            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                            .background(Color.muted, in: RoundedRectangle(cornerRadius: Radius.control))
                    }
                    if a.isOpen {
                        HStack {
                            WaitingLine()
                            if let onCancel {
                                Button("Cancel") { onCancel(a) }.buttonStyle(.plain).textStyle(.meta, color: .mutedText)
                            }
                        }
                    } else if let reply = a.reply {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Image(systemName: "sparkle").font(.icon(.meta)).foregroundStyle(Color.icon)
                            Text(reply).textStyle(.preview, color: .text).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
}

/// A one line "ask Claude" box: what Luke types is sent as the ask.
struct AskBox: View {
    var placeholder: String
    var onSend: (String) async -> Void
    @State private var text = ""
    @State private var busy = false

    var body: some View {
        HStack(spacing: Space.s) {
            TextField(placeholder, text: $text)
                .fieldBox()
                .onSubmit(send)
            Button(action: send) { Label("Ask Claude", systemImage: "sparkles") }
                .controlSize(.large)
                .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        busy = true
        Task {
            await onSend(t)
            text = ""
            busy = false
        }
    }
}

/// A small sparkle button that asks Claude for something.
struct AskButton: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { Label(title, systemImage: "sparkles") }
            .buttonStyle(.bordered)
    }
}
