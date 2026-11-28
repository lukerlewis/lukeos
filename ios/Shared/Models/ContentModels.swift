import Foundation

// What the Content section's operations answer (src/core/content.ts). Shared with the Mac app.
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
