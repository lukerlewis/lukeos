import AppKit
import SwiftUI

/// Luke's design system on the Mac: the same grey scale and token names as the web and iPhone apps,
/// Geist in regular and medium only, and colour only where it means something.
/// Sizes are the Mac's (a 14 pt base), not the phone's.
enum Grey {
    static func step(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }

    static let g0 = step(0xFFFFFF, 0x121212)
    static let g50 = step(0xF8F8F8, 0x191919)
    static let g100 = step(0xF2F2F2, 0x222222)
    static let g200 = step(0xE8E8E8, 0x2B2B2B)
    static let g300 = step(0xD9D9D9, 0x353535)
    static let g400 = step(0xC1C1C1, 0x454545)
    static let g500 = step(0xA4A4A4, 0x5D5D5D)
    static let g600 = step(0x808080, 0x7D7D7D)
    static let g700 = step(0x636363, 0xA4A4A4)
    static let g800 = step(0x424242, 0xCECECE)
    static let g900 = step(0x262626, 0xE8E8E8)
    static let g950 = step(0x121212, 0xF5F5F5)
    static let onSolid = step(0xFFFFFF, 0x121212)
}

extension Color {
    /// The page behind the cards.
    static let page = Grey.step(0xFFFFFF, 0x121212)
    /// A card: white on the page with a hairline edge (dark: one step lighter).
    static let card = Grey.step(0xFFFFFF, 0x191919)
    /// Something raised inside a card (inputs, chips, table headers).
    static let raised = Grey.step(0xF5F5F5, 0x222222)
    static let muted = Grey.g100
    static let selected = Grey.g200
    static let hairline = Grey.g200
    static let stroke = Grey.g300
    static let strokeStrong = Grey.g400
    static let disabled = Grey.g500
    static let icon = Grey.g600
    static let mutedText = Grey.g700
    static let subtleText = Grey.g800
    static let text = Grey.g900
    static let ink = Grey.g950
    static let onSolid = Grey.onSolid
    static let notification = Color(nsColor: NSColor(hex: 0xD92D20))
    static let unread = Grey.step(0x2563EB, 0x4C8DF6)

    /// A project's colour by its stored name.
    static func project(_ name: String?) -> Color {
        let hex: UInt32 = switch name {
        case "orange": 0xEA580C
        case "blue": 0x2563EB
        case "violet": 0x7C3AED
        case "teal": 0x0D9488
        case "pink": 0xDB2777
        case "green": 0x16A34A
        case "amber": 0xD97706
        default: 0x64748B
        }
        return Color(nsColor: NSColor(hex: hex))
    }

    static let projectColorNames = ["orange", "blue", "violet", "teal", "pink", "green", "amber", "slate"]

    init(hex: UInt32) { self = Color(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }
    }
}

// MARK: Type

/// The type scale. Anything bigger than 16 pt is drawn 4% tighter, as on the web.
enum LukeType {
    case tag, meta, preview, control, body, heading, section, title, display

    var size: CGFloat {
        switch self {
        case .tag: 11
        case .meta: 12
        case .preview: 13
        case .control: 14
        case .body: 15
        case .heading: 16
        case .section: 20
        case .title: 26
        case .display: 40
        }
    }

    var tracking: CGFloat { size > 16 ? -0.04 * size : 0 }
}

extension Font {
    /// Geist at a step of the type scale. `medium` is the only heavier weight in the system.
    static func geist(_ style: LukeType, medium: Bool = false) -> Font {
        .custom(medium ? "Geist-Medium" : "Geist-Regular", fixedSize: style.size)
    }

    static func geist(size: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "Geist-Medium" : "Geist-Regular", fixedSize: size)
    }

    static func geistMono(size: CGFloat) -> Font { .custom("GeistMono-Regular", fixedSize: size) }
    static func geistMono(_ style: LukeType) -> Font { .custom("GeistMono-Regular", fixedSize: style.size) }
}

extension NSFont {
    static func geist(_ size: CGFloat, medium: Bool = false) -> NSFont {
        NSFont(name: medium ? "Geist-Medium" : "Geist-Regular", size: size) ?? .systemFont(ofSize: size, weight: medium ? .medium : .regular)
    }

    static func geistMono(_ size: CGFloat) -> NSFont {
        NSFont(name: "GeistMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

extension View {
    /// Text in a step of the type scale, with its tracking.
    func textStyle(_ style: LukeType, medium: Bool = false, color: Color? = nil) -> some View {
        self.font(.geist(style, medium: medium))
            .tracking(style.tracking)
            .foregroundStyle(color ?? (medium && style.size > 16 ? Color.ink : Color.subtleText))
    }
}

// MARK: Shape

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let section: CGFloat = 32
    /// Between a title and its second line.
    static let line: CGFloat = 5
    /// Above and below the text in a row.
    static let row: CGFloat = 10
    /// Card inner padding at the sides.
    static let inset: CGFloat = 16
    /// Page side margins.
    static let page: CGFloat = 32
    /// Height of a chip or tag.
    static let chip: CGFloat = 22
}

enum Size {
    static let tick: CGFloat = 18
    static let chip: CGFloat = 22
    static let rowMin: CGFloat = 40
    static let unreadDot: CGFloat = 8
    static let dotSmall: CGFloat = 6
    static let iconColumn: CGFloat = 22
    static let artworkRow: CGFloat = 44
    static let focusRing: CGFloat = 300
    static let focusRingStroke: CGFloat = 10
    static let focusTime: CGFloat = 64
    static let chartHeight: CGFloat = 200
    static let pinnedCard = CGSize(width: 220, height: 132)
    /// The widest a page's column of cards gets.
    static let pageWidth: CGFloat = 980
    static let readingWidth: CGFloat = 720
}

enum IconSize: CGFloat {
    case meta = 12
    case row = 15
    case bar = 17
    case transport = 22
    case hero = 30
}

extension Font {
    static func icon(_ size: IconSize, weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue, weight: weight)
    }
}

enum Radius {
    static let tag: CGFloat = 6
    static let tile: CGFloat = 8
    static let control: CGFloat = 10
    static let container: CGFloat = 14
    static let card: CGFloat = 14
    static let field: CGFloat = 10
    static let bubble: CGFloat = 18
    static let logo: CGFloat = 20
}

// MARK: Motion and feedback

enum Motion {
    static var snappy: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.25)
    }
}

/// The trackpad's small taps, where the phone would buzz.
enum Haptics {
    static func success() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default) }
    static func tap() { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default) }
    static func select() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }
}

extension View {
    /// A number that rolls when it changes (counts, totals).
    func rollingNumber(_ value: Int) -> some View {
        self.monospacedDigit()
            .contentTransition(.numericText(value: Double(value)))
            .animation(Motion.snappy, value: value)
    }
}
