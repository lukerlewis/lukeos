import SwiftUI

// What the Content section's operations answer (src/core/content.ts).

struct ContentThumb: Codable, Hashable, Sendable {
    var text: String
    var tone: String
}

struct PackageProgress: Codable, Hashable, Sendable {
    var packaging: Bool
    var draft: Bool
    var formats: Bool
    var next: String
}

struct PackageSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var stage: String
    var source: String?
    var why: String?
    var thumbnail: ContentThumb?
    var progress: PackageProgress
    var isNew: Bool
    var waiting: Int
    var madeBy: MadeBy?
    var updatedAt: String?
}

struct ContentAsk: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var packageId: String?
    var about: String
    var target: String?
    var text: String
    var status: String
    var reply: String?
    var createdAt: String?
    var isOpen: Bool { status == "open" }

    var label: String {
        if !text.isEmpty { return text }
        switch about {
        case "ideas": return "More ideas"
        case "package": return "Package this"
        case "thumbnails": return "More thumbnails"
        case "titles": return "More titles"
        case "outlines": return "More outlines"
        case "draft": return "Write a draft"
        case "format": return "Write this format"
        default: return "More stories"
        }
    }
}

struct RadarLink: Codable, Hashable, Sendable {
    var title: String
    var url: String
    var site: String?
}

struct RadarStory: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var category: String
    var headline: String
    var summary: String
    var why: String
    var links: [RadarLink]
    var storyAt: String?
    var packageId: String?
}

struct ContentHome: Codable, Sendable {
    var packages: [PackageSummary]
    var ideas: [PackageSummary]
    var radar: [RadarStory]
    var asks: [ContentAsk]
}

struct PackageThumbnail: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var text: String
    var tone: String
    var locked: Bool
    var isNew: Bool?
}

struct PackageTitle: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var text: String
    var locked: Bool
    var isNew: Bool?
}

struct PackageOutline: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var angle: String
    var pitch: String
    var beats: [String]
    var fits: [String]
    var locked: Bool
    var isNew: Bool?
}

struct PackageDraft: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var outlineId: String?
    var name: String
    var body: String
    var updatedAt: String
    var isNew: Bool?
}

struct PackageFormat: Codable, Hashable, Sendable, Identifiable {
    var key: String
    var name: String
    var shown: Bool
    var text: String
    var status: String
    var postOn: String?
    var by: String?
    var updatedAt: String?
    var id: String { key }
}

struct ContentPackage: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var stage: String
    var source: String?
    var why: String?
    var notes: String?
    var progress: PackageProgress
    var thumbnailId: String?
    var thumbnails: [PackageThumbnail]
    var titles: [PackageTitle]
    var outlines: [PackageOutline]
    var drafts: [PackageDraft]
    var formats: [PackageFormat]
    var asks: [ContentAsk]

    var hero: PackageThumbnail? { thumbnails.first { $0.id == thumbnailId } ?? thumbnails.first }
    func waiting(_ abouts: Set<String>, target: String? = nil) -> Bool {
        asks.contains { $0.isOpen && abouts.contains($0.about) && (target == nil || $0.target == target) }
    }
}

enum PackageStage {
    static func label(_ s: String) -> String {
        switch s {
        case "idea": "Fresh idea"
        case "ready": "Ready to post"
        case "posted": "Posted"
        default: "In progress"
        }
    }
}

/// A thumbnail idea: a few words on a plain black, grey or white tile, like a video thumbnail.
struct ThumbTile: View {
    var text: String
    var tone: String = "dark"
    var fontSize: CGFloat = 26
    var radius: CGFloat = Radius.control

    private var fill: Color {
        switch tone {
        case "light": Color(UIColor(hex: 0xF2F2F2))
        case "mid": Color(UIColor(hex: 0x636363))
        default: Color(UIColor(hex: 0x121212))
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(fill)
            .overlay {
                if tone == "light" { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.black.opacity(0.1)) }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Text(text)
                    .font(.custom("Geist-Medium", size: fontSize))
                    .tracking(-fontSize * 0.04)
                    .lineSpacing(-fontSize * 0.1)
                    .foregroundStyle(tone == "light" ? Color(UIColor(hex: 0x121212)) : .white)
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
            ForEach([progress.packaging, progress.draft, progress.formats].indices, id: \.self) { i in
                Circle()
                    .fill([progress.packaging, progress.draft, progress.formats][i] ? Color.ink : Color.stroke)
                    .frame(width: 7, height: 7)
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
            .padding(.horizontal, label ? 10 : 0)
            .frame(minWidth: 32, minHeight: 32)
            .background(locked ? Color.ink : Color.card, in: RoundedRectangle(cornerRadius: 9))
            .overlay { if !locked { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.stroke) } }
        }
        .buttonStyle(.plain)
        .frame(minWidth: Size.tap, minHeight: Size.tap)
        .contentShape(Rectangle())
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

/// Luke's asks and Claude's answers.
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
                            if let onCancel { Button("Cancel") { onCancel(a) }.textStyle(.meta, color: .mutedText) }
                        }
                    } else if let reply = a.reply {
                        Label { Text(reply).textStyle(.preview, color: .text) } icon: {
                            Image(systemName: "sparkle").foregroundStyle(Color.icon)
                        }
                    }
                }
            }
        }
    }
}
