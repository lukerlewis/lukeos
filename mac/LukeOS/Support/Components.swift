import AppKit
import SwiftUI

// MARK: Containers

/// A card: a rounded container on the page with a hairline edge. No shadow.
struct Card<Content: View>: View {
    var padding: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: .rect(cornerRadius: Radius.card))
            .clipShape(.rect(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
    }
}

/// A card's title row: icon, name, count, and anything at the far end.
struct CardHeader<Trailing: View>: View {
    var title: String
    var symbol: String?
    var count: Int?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, symbol: String? = nil, count: Int? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.symbol = symbol
        self.count = count
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Space.s) {
            if let symbol {
                Image(systemName: symbol).font(.icon(.row)).foregroundStyle(Color.icon)
            }
            Text(title).textStyle(.heading, medium: true, color: .ink)
            if let count {
                Text("\(count)").textStyle(.preview, color: .mutedText).rollingNumber(count)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, Space.inset)
        .frame(minHeight: 46)
    }
}

/// A thin line between rows.
struct Hairline: View {
    var inset: CGFloat = 0
    var body: some View { Rectangle().fill(Color.hairline).frame(height: 1).padding(.leading, inset) }
}

/// A scrolling page: one centred column, with room at the bottom for the music bar.
struct PageScroll<Content: View>: View {
    var width: CGFloat = Size.pageWidth
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) { content }
                .frame(maxWidth: width, alignment: .leading)
                .padding(.horizontal, Space.page)
                .padding(.top, Space.xl)
                .padding(.bottom, Space.section * 2)
                .frame(maxWidth: .infinity)
        }
        .background(Color.page)
    }
}

// MARK: Small pieces

/// The round tick: empty for To do, half filled for Doing, solid with a tick for Done.
struct StatusCircle: View {
    var status: TaskStatus
    var size: CGFloat = Size.tick

    var body: some View {
        ZStack {
            Circle().strokeBorder(status == .todo ? Color.icon : Color.ink, lineWidth: 1.4)
            if status == .doing {
                HalfCircle().fill(Color.ink).padding(size * 0.06)
            }
            if status == .done {
                Circle().fill(Color.ink)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(Color.onSolid)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .animation(Motion.snappy, value: status)
        .accessibilityLabel(status.label)
    }

    private struct HalfCircle: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                     startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            p.closeSubpath()
            return p
        }
    }
}

/// A small label: a folder, a tag.
struct Tag: View {
    var text: String
    var symbol: String?
    var dot: Color?

    init(_ text: String, symbol: String? = nil, dot: Color? = nil) {
        self.text = text
        self.symbol = symbol
        self.dot = dot
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            if let dot { Circle().fill(dot).frame(width: Size.dotSmall, height: Size.dotSmall) }
            if let symbol { Image(systemName: symbol).font(.icon(.meta)) }
            Text(text).lineLimit(1)
        }
        .font(.geist(.tag, medium: true))
        .foregroundStyle(Color.subtleText)
        .padding(.horizontal, 7)
        .frame(minHeight: Size.chip)
        .background(Color.raised, in: .rect(cornerRadius: Radius.tag))
        .overlay(RoundedRectangle(cornerRadius: Radius.tag).strokeBorder(Color.stroke, lineWidth: 1))
    }
}

/// The quiet mark on anything Claude made: a small faded sparkle.
struct ClaudeMark: View {
    var madeBy: MadeBy?
    var body: some View {
        if madeBy?.isClaude == true {
            Image(systemName: "sparkle")
                .font(.icon(.meta))
                .foregroundStyle(Color.mutedText.opacity(0.75))
                .help("Made by \(madeBy?.name ?? "Claude")")
        }
    }
}

/// Blue dot for something unread.
struct UnreadDot: View {
    var body: some View { Circle().fill(Color.unread).frame(width: Size.unreadDot, height: Size.unreadDot) }
}

/// Red count badge.
struct CountBadge: View {
    var count: Int
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.geist(.tag, medium: true))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Color.notification, in: .capsule)
        }
    }
}

/// A project's colour: a small rounded square, as in the web sidebar.
struct ProjectDot: View {
    var color: String?
    var size: CGFloat = 9
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3).fill(Color.project(color)).frame(width: size, height: size)
    }
}

/// Shown when a list has nothing in it. Minimal copy.
struct EmptyNote: View {
    var text: String
    var symbol: String?
    var body: some View {
        VStack(spacing: Space.m) {
            if let symbol {
                Image(systemName: symbol).font(.icon(.transport, weight: .light)).foregroundStyle(Color.disabled)
            }
            Text(text).textStyle(.control, color: .mutedText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.section)
    }
}

/// A spinner that only appears if loading takes longer than a moment.
struct DelayedSpinner: View {
    @State private var show = false
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .opacity(show ? 1 : 0)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.section)
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeIn(duration: 0.2)) { show = true }
            }
    }
}

/// Medium-weight section title above a group.
struct SectionTitle: View {
    var text: String
    var body: some View { Text(text).textStyle(.preview, medium: true, color: .mutedText) }
}

// MARK: Task chips

/// A priority as one, two or three flames on a green, yellow or red tint.
struct PriorityChip: View {
    var priority: Priority
    @Environment(\.colorScheme) private var scheme

    private var colors: (bg: Color, fg: Color) {
        let dark = scheme == .dark
        switch priority {
        case .low: return dark ? (Color(hex: 0x16A34A).opacity(0.2), Color(hex: 0x4ADE80)) : (Color(hex: 0xDCFCE7), Color(hex: 0x16A34A))
        case .medium: return dark ? (Color(hex: 0xCA8A04).opacity(0.2), Color(hex: 0xFACC15)) : (Color(hex: 0xFEF3C7), Color(hex: 0xCA8A04))
        case .high: return dark ? (Color(hex: 0xDC2626).opacity(0.22), Color(hex: 0xF87171)) : (Color(hex: 0xFEE2E2), Color(hex: 0xDC2626))
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<priority.flames, id: \.self) { _ in
                Image(systemName: "flame").font(.icon(.meta, weight: .medium))
            }
        }
        .foregroundStyle(colors.fg)
        .padding(.horizontal, 6)
        .frame(minHeight: Size.chip)
        .background(colors.bg, in: .rect(cornerRadius: Radius.tag))
        .help("\(priority.label) priority")
    }
}

/// A project as a chip tinted with its colour.
struct ProjectChip: View {
    var name: String
    var color: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = Color.project(color)
        Text(name)
            .font(.geist(.tag, medium: true))
            .lineLimit(1)
            .foregroundStyle(scheme == .dark ? c.mix(with: .white, by: 0.45) : c.mix(with: .black, by: 0.25))
            .padding(.horizontal, 7)
            .frame(minHeight: Size.chip)
            .background(c.opacity(scheme == .dark ? 0.24 : 0.14), in: .rect(cornerRadius: Radius.tag))
    }
}

/// Focus type: Shallow (boat), Focus (target), Deep work (headphones).
struct FocusChip: View {
    var effort: Effort
    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: Self.symbol(effort)).font(.icon(.meta))
            Text(effort.label)
        }
        .font(.geist(.tag, medium: true))
        .foregroundStyle(Color.subtleText)
        .padding(.horizontal, 7)
        .frame(minHeight: Size.chip)
        .background(Color.raised, in: .rect(cornerRadius: Radius.tag))
        .overlay(RoundedRectangle(cornerRadius: Radius.tag).strokeBorder(Color.stroke, lineWidth: 1))
    }

    static func symbol(_ e: Effort) -> String {
        switch e {
        case .shallow: "sailboat"
        case .focus: "scope"
        case .deep: "headphones"
        }
    }
}

/// A due date. Late dates are medium-weight ink, not red.
struct DueLabel: View {
    var due: String
    var today: String
    var body: some View {
        let late = due < today
        HStack(spacing: Space.xs) {
            Image(systemName: "calendar").font(.icon(.meta))
            Text(Day.friendly(due, today: today))
        }
        .font(.geist(.meta, medium: late))
        .foregroundStyle(late ? Color.ink : Color.mutedText)
    }
}

/// A filter chip: "All", or a project with its dot and count.
struct ChipToggle: View {
    var label: String
    var count: Int?
    var color: String?
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.line) {
                if let color { ProjectDot(color: color, size: 8) }
                Text(label)
                if let count { Text("\(count)").foregroundStyle(Color.mutedText).monospacedDigit() }
            }
            .font(.geist(.preview, medium: true))
            .foregroundStyle(on ? Color.ink : Color.subtleText)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 28)
            .background(on ? Color.selected : Color.card, in: .capsule)
            .overlay(Capsule().strokeBorder(on ? Color.clear : Color.stroke, lineWidth: 1))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Project filter chips, as above the lists on the web: All, then each project that has something.
struct ProjectChips: View {
    var allLabel: String = "All"
    var total: Int
    var counts: [(project: ProjectRef, count: Int)]
    @Binding var picked: Set<String>

    var body: some View {
        if !counts.isEmpty {
            FlowRow(spacing: Space.s) {
                ChipToggle(label: allLabel, count: total, on: picked.isEmpty) { picked = [] }
                ForEach(counts, id: \.project.id) { c in
                    ChipToggle(label: c.project.name, count: c.count, color: c.project.color, on: picked.contains(c.project.id)) {
                        if picked.contains(c.project.id) { picked.remove(c.project.id) } else { picked.insert(c.project.id) }
                    }
                }
            }
        }
    }

    /// Counts the things in each project, most first.
    static func count<T>(_ items: [T], project: (T) -> ProjectRef?) -> [(project: ProjectRef, count: Int)] {
        var seen: [String: (ProjectRef, Int)] = [:]
        for i in items { if let p = project(i) { seen[p.id] = (p, (seen[p.id]?.1 ?? 0) + 1) } }
        return seen.values.sorted { $0.0.name < $1.0.name }.map { (project: $0.0, count: $0.1) }
    }
}

/// Lays chips out in rows, wrapping when they run out of room.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Pinned notes, documents or links as a sideways row of cards.
struct PinnedRow: View {
    struct Item: Identifiable, Hashable {
        var id: String
        var title: String
        var excerpt: String?
        var project: ProjectRef?
        var madeBy: MadeBy?
        var symbol = "note.text"
    }

    var items: [Item]
    var onOpen: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.m) {
                ForEach(items) { item in
                    Button { onOpen(item.id) } label: {
                        VStack(alignment: .leading, spacing: Space.line) {
                            HStack {
                                Image(systemName: item.symbol).font(.icon(.row)).foregroundStyle(Color.icon)
                                Spacer()
                                Image(systemName: "pin.fill").font(.icon(.meta)).foregroundStyle(Color.ink)
                            }
                            .padding(.bottom, Space.xs)
                            HStack(spacing: Space.xs) {
                                Text(item.title).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                                ClaudeMark(madeBy: item.madeBy)
                            }
                            if let ex = item.excerpt, !ex.isEmpty {
                                Text(ex).textStyle(.meta, color: .mutedText).lineLimit(2).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            if let p = item.project {
                                HStack(spacing: Space.xs) {
                                    ProjectDot(color: p.color, size: 7)
                                    Text(p.name).textStyle(.tag, color: .mutedText).lineLimit(1)
                                }
                            }
                        }
                        .padding(Space.l)
                        .frame(width: Size.pinnedCard.width, height: Size.pinnedCard.height, alignment: .topLeading)
                        .background(Color.card, in: .rect(cornerRadius: Radius.card))
                        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
                        .contentShape(.rect(cornerRadius: Radius.card))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// A row that lights up under the pointer, for lists inside cards.
struct HoverRow<Content: View>: View {
    var selected = false
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.selected : hovering ? Color.muted.opacity(0.6) : Color.clear)
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
    }
}

// MARK: Pictures

/// Loads pictures LukeOS serves (`/api/images/<id>`, `/api/stored/<id>`) with the sign-in token,
/// keeping them on the Mac for good, since they never change.
actor ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, NSImage>()
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "com.lewisdesign.lukeos.mac/Images")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func file(_ path: String) -> URL {
        dir.appending(path: String(path.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression).suffix(180)))
    }

    func cached(_ path: String) -> NSImage? { memory.object(forKey: path as NSString) }

    func image(_ path: String) async -> NSImage? {
        if let hit = memory.object(forKey: path as NSString) { return hit }
        var data: Data?
        if SharedConfig.isDemo, let local = await DemoServer.shared.localFile(path) {
            data = try? Data(contentsOf: local)
        } else if let saved = try? Data(contentsOf: file(path)) {
            data = saved
        } else if !SharedConfig.isDemo || path.hasPrefix("http") {
            let url = LukeAPI.shared.fileURL(path)
            var req = URLRequest(url: url)
            if url.host() == LukeAPI.shared.baseURL.host(), let token = TokenStore.token {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
            }
            if let (d, r) = try? await LukeAPI.shared.session.data(for: req), ((r as? HTTPURLResponse)?.statusCode ?? 0) < 300 {
                data = d
                try? d.write(to: file(path))
            }
        }
        guard let data, let image = NSImage(data: data) else { return nil }
        memory.setObject(image, forKey: path as NSString)
        return image
    }
}

/// A picture from LukeOS, fading in once loaded.
struct RemoteImage: View {
    var path: String?
    var contentMode: ContentMode = .fit
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                Rectangle().fill(Color.muted)
                    .aspectRatio(contentMode == .fit ? 4 / 3 : nil, contentMode: .fit)
            }
        }
        .task(id: path) {
            guard let path, !path.isEmpty else { return }
            if let hit = await ImageStore.shared.cached(path) { image = hit; return }
            let loaded = await ImageStore.shared.image(path)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}

// MARK: Helpers

extension View {
    /// A text field drawn as a LukeOS field: a rounded box with a stronger edge.
    func fieldBox() -> some View {
        self.textFieldStyle(.plain)
            .font(.geist(.control))
            .padding(.horizontal, Space.m)
            .frame(minHeight: 34)
            .background(Color.card, in: .rect(cornerRadius: Radius.field))
            .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.strokeStrong, lineWidth: 1))
    }
}

enum Pasteboard {
    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// Opens a web address in the browser.
func openInBrowser(_ s: String?) {
    guard let s, let url = URL(string: s) else { return }
    NSWorkspace.shared.open(url)
}
