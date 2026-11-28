import Foundation
import CoreGraphics

// The shapes of what the server sends, the same as in the iPhone app (ios/LukeOS/Features/*).

struct Project: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var color: String
    var area: Area?
    var openTasks: Int?
    var doneTasks: Int?
    var madeBy: MadeBy?
    var createdAt: String?

    var ref: ProjectRef { ProjectRef(id: id, name: name, color: color, hex: nil) }
}

struct Comment: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var quote: String?
    var body: String
    var resolved: Bool?
    var madeBy: MadeBy
    var createdAt: String
    var replies: [Comment]?
}

struct FocusStats: Codable, Sendable {
    struct DayTotal: Codable, Sendable, Hashable { var date: String; var seconds: Double }
    struct Session: Codable, Sendable, Hashable, Identifiable {
        var id: String
        var kind: String
        var label: String?
        var startedAt: String?
        var endedAt: String?
        var seconds: Double
        var day: String
    }
    var today: String
    var days: [DayTotal]
    var totalSeconds: Double
    var sessions: [Session]
}

struct Message: Codable, Hashable, Sendable, Identifiable {
    struct Attachment: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var kind: String
        var name: String
        var mimeType: String?
        var bytes: Int?
        var url: String
        var thumb: String?
        var width: Double?
        var height: Double?
    }
    struct Link: Codable, Hashable, Sendable { var type: String; var id: String; var title: String? }
    struct Reply: Codable, Hashable, Sendable { var id: String; var from: String; var snippet: String?; var unavailable: Bool? }

    var id: String
    var text: String
    var attachments: [Attachment]
    var from: String
    var link: Link?
    var createdAt: String
    var read: Bool?
    var answered: Bool?
    var editedAt: String?
    var unsent: Bool?
    var replyTo: Reply?
    /// Shown while it's still on its way.
    var sending: Bool?

    var mine: Bool { from == "luke" }
}

struct MessagesAnswer: Codable, Sendable {
    var messages: [Message]
    var unread: Int
    var nextCheckIn: String?
}

struct DocumentSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var excerpt: String?
    var project: ProjectRef?
    var madeBy: MadeBy?
    var updatedAt: String?
    var isNew: Bool?
    var openComments: Int?
    var pinned: Bool?
}
struct LukeDocument: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var content: String
    var project: ProjectRef?
    var madeBy: MadeBy?
    var updatedAt: String?
    var openComments: Int?
}

struct HealthDay: Codable, Hashable, Sendable, Identifiable {
    struct Sleep: Codable, Hashable, Sendable {
        var minutes: Double?
        var start: String?
        var end: String?
        var deepMinutes: Double?
        var lightMinutes: Double?
        var remMinutes: Double?
        var awakeMinutes: Double?
    }
    struct Workout: Codable, Hashable, Sendable {
        /// Google's exercise type: RUNNING, STRENGTH_TRAINING, OUTDOOR_BIKE…
        var type: String?
        /// The custom name from the Fitbit app, if Luke gave one.
        var name: String?
        var minutes: Double?
        var startedAt: String?
        var calories: Double?
        var distanceMeters: Double?
    }

    var date: String
    var steps: Double?
    var distanceMeters: Double?
    /// Active zone minutes.
    var activeMinutes: Double?
    var caloriesOut: Double?
    var restingHeartRate: Double?
    var hrvMs: Double?
    var breathingRate: Double?
    /// Percent.
    var spo2: Double?
    /// °C against the personal baseline.
    var skinTempDeviation: Double?
    var vo2Max: Double?
    var sleep: Sleep?
    var workouts: [Workout]?

    var id: String { date }
}
struct HealthAnswer: Codable, Sendable {
    var configured: Bool?
    var connected: Bool?
    var lastSyncAt: String?
    var today: String?
    var timeZone: String?
    var days: [HealthDay]?

    var isConnected: Bool { configured != false && connected == true }

    /// Connected, but not a single number in the range (the server sends every day, all null, until data arrives).
    var hasAnyData: Bool { (days ?? []).contains(where: \.hasData) }
}

struct HealthDayDetail: Codable, Sendable {
    struct HeartPoint: Codable, Hashable, Sendable {
        var time: String?
        var bpm: Double?
        var min: Double?
        var max: Double?
    }
    struct Stage: Codable, Hashable, Sendable {
        /// AWAKE, LIGHT, DEEP, REM; ASLEEP and RESTLESS for classic nights.
        var stage: String?
        var start: String?
        var end: String?
    }

    var date: String?
    var sleep: HealthDay.Sleep?
    /// 24 numbers from local midnight; null when nothing was recorded that hour.
    var stepsByHour: [Double?]?
    /// 5-minute buckets.
    var heartRate: [HeartPoint]?
    /// Every part of the night that ended that morning (it can be split in two with a gap).
    var sleepStages: [Stage]?
}

struct InspirationItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var title: String?
    var url: String?
    var site: String?
    var body: String?
    var note: String?
    var summary: String?
    var tags: [String]?
    var project: ProjectRef?
    var image: String?
    var thumb: String?
    var width: Double?
    var height: Double?
    var file: JSON?
    var madeBy: MadeBy?
    var createdAt: String?

    var ratio: CGFloat { CGFloat((height ?? 1) / max(width ?? 1, 1)) }
}
struct TagCount: Codable, Hashable, Sendable { var tag: String; var count: Int }

struct ProjectDetail: Codable, Sendable {
    var id: String
    var name: String
    var color: String
    var openTasks: Int?
    var doneTasks: Int?
    var pipelineColumns: [String]?
    var tasks: [LukeTask]
    var folders: [Folder]?
    var notes: [NoteSummary]?
    var documents: [DocumentSummary]?
}
struct SavedLink: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var url: String
    var title: String?
    var note: String?
    var site: String?
    var pinned: Bool?
}

struct SearchHit: Codable, Hashable, Sendable, Identifiable {
    var type: String
    var id: String
    var title: String
    var snippet: String?
    var status: String?
    var dueDate: String?
    var project: ProjectRef?
    var madeBy: MadeBy?
}
struct TrashItem: Codable, Hashable, Sendable, Identifiable {
    var type: String
    var id: String
    var title: String?
    var project: ProjectRef?
    var deletedAt: String?
    var deletesOn: String?
}

struct XPersonRef: Codable, Hashable, Sendable {
    var id: String
    var handle: String
    var name: String?
    var company: String?
    var avatarUrl: String?
    /// Following them on X: pending until Claude does it at the next check-in.
    var follow: XActionState?
    /// They replied to or mentioned Luke on X lately.
    var engaged: XEngaged?
    var display: String { name?.isEmpty == false ? name! : handle }
}
struct XPerson: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var handle: String
    var name: String?
    var company: String?
    var avatarUrl: String?
    var url: String
    var checkedAt: String?
    var display: String { name?.isEmpty == false ? name! : "@\(handle)" }
}
struct XReply: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var postId: String
    /// reply: under their post. quote: Luke's own post quoting theirs.
    var kind: String?
    var text: String
    /// draft (written by Claude, waits for Luke), queued, sent, failed.
    var status: String
    var error: String?
    var replyUrl: String?
    var madeBy: MadeBy?
}
struct XContext: Codable, Hashable, Sendable {
    var author: String?
    var text: String?
    var url: String?
    /// The other post's pictures (and video thumbnails).
    var media: [String]?
}
struct XPost: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var url: String
    var text: String
    var kind: String
    var context: XContext?
    var media: [String]
    var postedAt: String
    var isNew: Bool
    var person: XPersonRef
    var replies: [XReply]
    var actions: [String: XActionState]?
}
struct XActionState: Codable, Hashable, Sendable {
    var on: Bool
    var pending: Bool
    var error: String?
    /// What it is on X now.
    var done: Bool?
}
struct XEngaged: Codable, Hashable, Sendable {
    var count: Int
    var lastAt: String
    var lastUrl: String
    var lastText: String
}
struct XFeed: Codable, Hashable, Sendable {
    var people: [XPerson]
    var posts: [XPost]
    var more: String?
    var checkedAt: String?
    var companies: [String]?
    /// How many posts are still on the catch-up pile.
    var toCatchUp: Int?
}

struct Episode: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var title: String
    var show: String?
    var src: String?
    var artworkUrl: String?
    var description: String?
    var durationSeconds: Double?
    var positionSeconds: Double?
    var lastPlayedAt: String?
    var finishedAt: String?
    var kept: Bool?
    var bytes: Int?
    var madeBy: MadeBy?

    var isPodcast: Bool { kind == "podcast" }
    var isFinished: Bool { finishedAt != nil }

    /// "12 min left", "45 min", "3:20".
    var lengthLabel: String {
        let total = durationSeconds ?? 0
        if isPodcast, let pos = positionSeconds, pos > 5, total > 0, pos < total - 10 {
            return "\(max(1, Int((total - pos) / 60))) min left"
        }
        return Self.time(total, long: total >= 3600 || isPodcast)
    }

    static func time(_ s: Double, long: Bool = false) -> String {
        guard s.isFinite, s > 0 else { return long ? "" : "0:00" }
        let secs = Int(s)
        if long, secs >= 60 { return secs >= 3600 ? "\(secs / 3600) hr \((secs % 3600) / 60) min" : "\(secs / 60) min" }
        return secs >= 3600 ? String(format: "%d:%02d:%02d", secs / 3600, (secs % 3600) / 60, secs % 60) : String(format: "%d:%02d", secs / 60, secs % 60)
    }
}
struct EpisodeList: Codable, Sendable { var episodes: [Episode] }
struct Playlist: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var icon: String?
    var count: Int?
    var seconds: Double?
    var artworkUrl: String?
    var excludedFromShuffle: Bool?
    var episodes: [Episode]?
}
struct PlaylistList: Codable, Sendable { var playlists: [Playlist] }

struct AppHome: Codable, Sendable {
    struct ScratchPad: Codable, Sendable { var id: String; var content: String; var updatedAt: String? }
    struct FocusSettings: Codable, Sendable, Equatable {
        var focusMinutes: Int
        var shortBreakMinutes: Int
        var longBreakMinutes: Int
        var roundsBeforeLongBreak: Int
        static let standard = FocusSettings(focusMinutes: 25, shortBreakMinutes: 5, longBreakMinutes: 15, roundsBeforeLongBreak: 4)
    }
    struct Focus: Codable, Sendable { var settings: FocusSettings; var scratchPad: String? }

    var today: String
    var timeZone: String
    var unreadMessages: Int
    var newFromClaude: Int?
    var scratchPad: ScratchPad?
    var dashboardView: DashboardView?
    var focus: Focus?
    var nextCheckIn: String?
}

extension HealthDay {
    /// Anything at all was recorded this day.
    var hasData: Bool {
        let numbers = [steps, distanceMeters, activeMinutes, caloriesOut, restingHeartRate, hrvMs, breathingRate, spo2, skinTempDeviation, vo2Max]
        return numbers.contains { $0 != nil } || (sleep?.minutes ?? 0) > 0 || !(workouts ?? []).isEmpty
    }
}

/// A line in the activity log: something Claude did through the connector.
struct ActivityItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var at: String
    var name: String?
    var routine: String?
    var tool: String?
    var summary: String
}
