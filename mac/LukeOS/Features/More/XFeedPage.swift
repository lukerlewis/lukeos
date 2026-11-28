import SwiftUI

/// Follow clicks made in the app, by person, so every post of theirs shows the same state at once.
/// A click counts only until the server's copy changes (then the server knows better).
@MainActor @Observable
final class XFollowTaps {
    static let shared = XFollowTaps()
    private var taps: [String: (state: XActionState, base: XActionState?)] = [:]

    func state(for person: XPersonRef) -> XActionState {
        if let tap = taps[person.id], tap.base == person.follow { return tap.state }
        return person.follow ?? XActionState(on: false, pending: false)
    }

    func set(_ person: XPersonRef, _ state: XActionState) {
        taps[person.id] = (state, person.follow)
    }
}

/// X feed: posts from the people Luke picks on X, and his replies to them.
/// Claude posts the replies on X at the next check-in, exactly as he wrote them.
struct XFeedPage: View {
    @State private var feed: XFeed?
    @State private var view: String?
    @State private var company: String?
    @State private var person: String?
    @State private var composing: Composer?
    @State private var showingPeople = false
    @State private var sawNew = false
    @State private var loadingMore = false
    @State private var viewing: XPhotos?

    struct Composer: Identifiable {
        var id: String { reply?.id ?? "\(post.id)-\(kind)" }
        var post: XPost
        var reply: XReply?
        var kind = "reply"
    }

    private static let views: [(id: String?, label: String)] = [
        (nil, "All"), ("day", "Last 24 hours"), ("engaged", "Replied to you"), ("unreplied", "Not replied"), ("replied", "Replied"), ("pictures", "With pictures"),
    ]

    private var input: Input {
        var i: Input = [:]
        if let view { i["view"] = .string(view) }
        if let company { i["company"] = .string(company) }
        if let person { i["personId"] = .string(person) }
        return i
    }

    private var filtered: Bool { view != nil || company != nil || person != nil }

    var body: some View {
        PageScroll(width: 680) {
            if let feed {
                if !feed.people.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        FlowRow(spacing: Space.s) {
                            ForEach(Self.views, id: \.label) { v in
                                ChipToggle(label: v.label, on: view == v.id) { pick { view = v.id } }
                            }
                        }
                        let companies = feed.companies ?? []
                        let picked = person.flatMap { id in feed.people.first { $0.id == id } }
                        if companies.count > 1 || picked != nil {
                            FlowRow(spacing: Space.s) {
                                if let picked {
                                    ChipToggle(label: "\(picked.display)  ✕", on: true) { pick { person = nil } }
                                }
                                ForEach(companies, id: \.self) { c in
                                    ChipToggle(label: c, on: company == c) { pick { company = company == c ? nil : c } }
                                }
                            }
                        }
                    }
                }
                if feed.people.isEmpty {
                    Card { EmptyNote(text: "Add people to follow.", symbol: "at") }
                } else if feed.posts.isEmpty {
                    Card { EmptyNote(text: filtered ? "No posts here." : "No posts yet.", symbol: "at") }
                }
                VStack(spacing: Space.m) {
                    ForEach(feed.posts) { post in
                        Card(padding: Space.l) {
                            XPostRow(post: post,
                                     onWrite: { composing = Composer(post: post, kind: $0) },
                                     onEdit: { composing = Composer(post: post, reply: $0, kind: $0.kind ?? "reply") },
                                     onChanged: { Task { await load() } },
                                     onPhoto: { viewing = XPhotos(urls: post.media.filter { !XMedia.isVideo($0) }, index: $0, postURL: post.url) })
                        }
                        .contextMenu {
                            Button("Reply", systemImage: "bubble.left") { composing = Composer(post: post) }
                            Button("Quote", systemImage: "quote.bubble") { composing = Composer(post: post, kind: "quote") }
                            Divider()
                            Button("Open on X", systemImage: "arrow.up.right.square") { openInBrowser(post.url) }
                            Button("Copy Link", systemImage: "link") { Pasteboard.copy(post.url) }
                            Button("Copy Text", systemImage: "doc.on.doc") { Pasteboard.copy(post.text) }
                            Button("Only \(post.person.display)", systemImage: "line.3.horizontal.decrease") { pick { person = post.person.id } }
                            Divider()
                            Button("Remove from feed", systemImage: "trash", role: .destructive) { remove(post) }
                        }
                    }
                    if feed.more != nil {
                        Button { Task { await loadMore() } } label: {
                            Text("Older posts").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(loadingMore)
                    }
                }
            } else {
                DelayedSpinner()
            }
        }
        .navigationTitle("X feed")
        .navigationSubtitle(feed?.checkedAt.map { "Checked \(Stamp.relative($0))" } ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingPeople = true } label: { Label("People", systemImage: "person.2") }
                    .help("People")
            }
        }
        .sheet(isPresented: $showingPeople, onDismiss: { Task { await load() } }) {
            XPeopleSheet(people: feed?.people ?? [])
        }
        .sheet(item: $composing) { c in
            XReplySheet(post: c.post, reply: c.reply, kind: c.kind) { Task { await load() } }
        }
        .sheet(item: $viewing) { XPhotoViewer(photos: $0) }
        .loads { await load(cachedFirst: feed == nil) }
        .onDisappear {
            if sawNew { Task { await Repo.change("mark_x_feed_seen", [:]) } }
        }
    }

    private func pick(_ change: () -> Void) {
        change()
        feed?.posts = []
        feed?.more = nil
        Task { await load(cachedFirst: true) }
    }

    private func load(cachedFirst: Bool = false) async {
        let asked = input
        if cachedFirst, let c = await Repo.cached("get_x_feed", asked, as: XFeed.self), asked == input { feed = c }
        if let f = try? await Repo.fetch("get_x_feed", asked, as: XFeed.self), asked == input {
            feed = f
            if f.posts.contains(where: \.isNew) { sawNew = true }
        }
    }

    private func loadMore() async {
        guard let before = feed?.more else { return }
        loadingMore = true
        defer { loadingMore = false }
        var more = input
        more["before"] = .string(before)
        if let f = try? await Repo.fetch("get_x_feed", more, as: XFeed.self) {
            let have = Set(feed?.posts.map(\.id) ?? [])
            feed?.posts += f.posts.filter { !have.contains($0.id) }
            feed?.more = f.more
        }
    }

    private func remove(_ post: XPost) {
        withAnimation(Motion.snappy) { feed?.posts.removeAll { $0.id == post.id } }
        Task { await Repo.change("delete_x_post", ["id": .string(post.id)]) }
    }
}

/// One post: who, when, the text, pictures, what it quotes or answers, Luke's replies, and the actions.
struct XPostRow: View {
    var post: XPost
    var onWrite: (String) -> Void
    var onEdit: (XReply) -> Void
    var onChanged: () -> Void
    var onPhoto: (Int) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            XAvatar(url: post.person.avatarUrl, name: post.person.display)
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.line) {
                    Text(post.person.display).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                        .layoutPriority(2)
                    if let engaged = post.person.engaged {
                        Button { openInBrowser(engaged.lastUrl) } label: {
                            Label("Replied to you", systemImage: "arrowshape.turn.up.left.fill")
                                .font(.geist(.tag, medium: true))
                                .foregroundStyle(Color.ink)
                                .padding(.horizontal, 6)
                                .frame(height: Size.chip)
                                .background(Color.selected, in: .rect(cornerRadius: Radius.tag))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help(engaged.lastText)
                    }
                    if let company = post.person.company, !company.isEmpty {
                        Tag(company).fixedSize()
                    }
                    Text("@\(post.person.handle)").textStyle(.preview, color: .mutedText).lineLimit(1)
                    Text("· \(Stamp.relative(post.postedAt))").textStyle(.preview, color: .mutedText).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    if post.isNew { UnreadDot().help("New") }
                    XFollowButton(person: post.person)
                }
                if !post.text.isEmpty {
                    Text(Self.linked(post.text))
                        .font(.geist(.body))
                        .foregroundStyle(Color.text)
                        .lineSpacing(4)
                        .tint(Color.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !post.media.isEmpty {
                    XMediaGrid(urls: post.media, onPhoto: onPhoto, onVideo: { openInBrowser(post.url) })
                }
                if let q = post.context, q.text != nil || q.author != nil || !(q.media ?? []).isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Label(post.kind == "reply" ? "Replying to \(q.author ?? "")" : (q.author ?? "Quoted post"),
                              systemImage: post.kind == "reply" ? "bubble.left" : "arrow.2.squarepath")
                            .textStyle(.meta, medium: true, color: .text)
                        if let t = q.text {
                            Text(t).textStyle(.preview, color: .subtleText).lineSpacing(3).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                        }
                        if let m = q.media, !m.isEmpty {
                            XMediaGrid(urls: m, onPhoto: { _ in openInBrowser(q.url ?? post.url) }, onVideo: { openInBrowser(q.url ?? post.url) })
                        }
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.stroke, lineWidth: 1))
                    .contentShape(.rect)
                    .onTapGesture { openInBrowser(q.url ?? post.url) }
                }
                ForEach(post.replies) { r in
                    XReplyBox(reply: r, onEdit: { onEdit(r) }, onChanged: onChanged)
                }
                XActionBar(post: post, onWrite: onWrite)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Links and @names in a post open in the browser.
    static func linked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        let pattern = #/(https?:\/\/[^\s]+)|(@[A-Za-z0-9_]{1,15})/#
        for match in text.matches(of: pattern) {
            let word = String(text[match.range])
            guard let range = out.range(of: word) else { continue }
            out[range].link = word.hasPrefix("@") ? URL(string: "https://x.com/\(word.dropFirst())") : URL(string: word)
            out[range].foregroundColor = Color.ink
            out[range].underlineStyle = .single
        }
        return out
    }
}

struct XAvatar: View {
    var url: String?
    var name: String
    var size: CGFloat = 40
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.muted)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).clipShape(.circle)
            } else {
                Text(String(name.prefix(1)).uppercased()).font(.geist(size: size * 0.4, medium: true)).foregroundStyle(Color.mutedText)
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            guard let url, !url.isEmpty else { return }
            image = await ImageStore.shared.image(url)
        }
    }
}

/// A reply or quote Luke (or Claude) wrote under a post, and where it stands.
struct XReplyBox: View {
    var reply: XReply
    var onEdit: () -> Void
    var onChanged: () -> Void

    private var status: (symbol: String, label: String) {
        switch reply.status {
        case "draft": ("sparkle", "Draft by Claude")
        case "sent": ("checkmark", "Posted")
        case "failed": ("exclamationmark.triangle", "Couldn't post")
        default: ("clock", "Waiting to post")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if reply.kind == "quote" {
                Label("Quote post", systemImage: "quote.bubble").textStyle(.meta, color: .mutedText)
            }
            Text(reply.text).textStyle(.control, color: .text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if reply.status == "failed", let e = reply.error { Text(e).textStyle(.meta, color: .notification) }
            HStack(spacing: Space.s) {
                if reply.status == "sent", let u = reply.replyUrl {
                    Button { openInBrowser(u) } label: { Label(status.label, systemImage: status.symbol) }
                        .buttonStyle(.plain)
                        .textStyle(.meta, color: .mutedText)
                } else {
                    Label(status.label, systemImage: status.symbol).textStyle(.meta, color: .mutedText)
                }
                Spacer(minLength: 0)
                if reply.status != "sent" {
                    Button("Edit", action: onEdit).buttonStyle(.bordered)
                    Button(reply.kind == "quote" ? "Cancel quote" : "Cancel reply") { cancel() }.buttonStyle(.bordered)
                }
                if reply.status == "draft" || reply.status == "failed" {
                    Button(reply.status == "failed" ? "Try again" : "Send") {
                        Task {
                            await Repo.change("update_x_reply", ["id": .string(reply.id), "send": true])
                            Toasts.shared.show("Posts at the next check-in")
                            onChanged()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.small)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: .rect(cornerRadius: Radius.control))
        .contextMenu {
            if reply.status != "sent" {
                Button("Edit", systemImage: "pencil", action: onEdit)
                Button(reply.kind == "quote" ? "Cancel quote" : "Cancel reply", systemImage: "trash", role: .destructive) { cancel() }
            }
            Button("Copy Text", systemImage: "doc.on.doc") { Pasteboard.copy(reply.text) }
        }
    }

    private func cancel() {
        Task { await Repo.change("delete_x_reply", ["id": .string(reply.id)]); onChanged() }
    }
}

/// Reply, quote, repost, like and bookmark. Claude does them on X at the next check-in; a small clock shows what's waiting.
struct XActionBar: View {
    var post: XPost
    var onWrite: (String) -> Void
    @State private var state: [String: XActionState] = [:]

    private static let kinds: [(kind: String, off: String, on: String, label: String)] = [
        ("repost", "arrow.2.squarepath", "arrow.2.squarepath", "Repost"),
        ("like", "heart", "heart.fill", "Like"),
        ("bookmark", "bookmark", "bookmark.fill", "Bookmark"),
    ]

    var body: some View {
        HStack(spacing: Space.xs) {
            XBarButton(symbol: "bubble.left", label: "Reply", showLabel: true) { onWrite("reply") }
            XBarButton(symbol: "quote.bubble", label: "Quote") { onWrite("quote") }
            ForEach(Self.kinds, id: \.kind) { k in
                let a = state[k.kind] ?? post.actions?[k.kind] ?? XActionState(on: false, pending: false)
                XBarButton(symbol: a.on ? k.on : k.off, label: k.label, on: a.on, pending: a.pending, failed: a.error != nil) { toggle(k.kind, a) }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, -6)
    }

    private func toggle(_ kind: String, _ was: XActionState) {
        let on = !was.on
        let done = was.done ?? false
        withAnimation(Motion.snappy) { state[kind] = XActionState(on: on, pending: on != done, done: done) }
        Task { await Repo.change("set_x_post_action", ["postId": .string(post.id), "kind": .string(kind), "on": .bool(on)]) }
    }
}

private struct XBarButton: View {
    var symbol: String
    var label: String
    var showLabel = false
    var on = false
    var pending = false
    var failed = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Image(systemName: symbol)
                    .font(.icon(.row))
                    .contentTransition(.symbolEffect(.replace))
                    .overlay(alignment: .topTrailing) {
                        if failed {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8)).foregroundStyle(Color.notification).offset(x: 7, y: -5)
                        } else if pending {
                            Image(systemName: "clock").font(.system(size: 8)).foregroundStyle(Color.mutedText).offset(x: 7, y: -5)
                        }
                    }
                if showLabel { Text(label).font(.geist(.preview)) }
            }
            .foregroundStyle(on ? Color.ink : hovering ? Color.text : Color.icon)
            .opacity(pending ? 0.6 : 1)
            .padding(.horizontal, 6)
            .frame(minWidth: 30, minHeight: 28)
            .background(hovering ? Color.muted : Color.clear, in: .rect(cornerRadius: Radius.tile))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(pending ? "\(label) · waiting for the next check-in" : label)
    }
}

struct XFollowButton: View {
    var person: XPersonRef

    var body: some View {
        let f = XFollowTaps.shared.state(for: person)
        XBarButton(symbol: f.on ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus",
                   label: f.on ? "Following on X" : "Follow on X", on: f.on, pending: f.pending, failed: f.error != nil) {
            let on = !f.on
            let done = f.done ?? false
            withAnimation(Motion.snappy) { XFollowTaps.shared.set(person, XActionState(on: on, pending: on != done, done: done)) }
            Task { await Repo.change("set_x_follow", ["personId": .string(person.id), "on": .bool(on)]) }
        }
        .fixedSize()
    }
}

// MARK: Pictures

enum XMedia {
    static func isVideo(_ url: String) -> Bool {
        ["/ext_tw_video_thumb/", "/amplify_video_thumb/", "/tweet_video_thumb/"].contains { url.contains($0) }
    }

    static func large(_ url: String) -> String {
        url.replacingOccurrences(of: #"name=\w+"#, with: "name=large", options: .regularExpression)
    }
}

struct XPhotos: Identifiable {
    var urls: [String]
    var index: Int
    var postURL: String
    var id: String { postURL }
}

struct XMediaGrid: View {
    var urls: [String]
    var onPhoto: (Int) -> Void
    var onVideo: () -> Void

    var body: some View {
        let rows = stride(from: 0, to: urls.count, by: 2).map { Array(urls[$0 ..< min($0 + 2, urls.count)]) }
        VStack(spacing: 2) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 2) {
                    ForEach(rows[r], id: \.self) { url in cell(url, height: urls.count == 1 ? 300 : 190) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.hairline, lineWidth: 1))
    }

    private func cell(_ url: String, height: CGFloat) -> some View {
        let video = XMedia.isVideo(url)
        return Color.muted
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay { RemoteImage(path: url, contentMode: .fill) }
            .overlay {
                if video {
                    Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(.black.opacity(0.6), in: .circle)
                }
            }
            .clipped()
            .contentShape(.rect)
            .onTapGesture {
                if video { onVideo() } else if let i = urls.filter({ !XMedia.isVideo($0) }).firstIndex(of: url) { onPhoto(i) }
            }
    }
}

/// A post's pictures, large. Arrow keys move between them.
struct XPhotoViewer: View {
    @State var photos: XPhotos
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            RemoteImage(path: XMedia.large(photos.urls[min(photos.index, photos.urls.count - 1)]))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(Space.l)
                .id(photos.index)
            Hairline()
            HStack(spacing: Space.s) {
                if photos.urls.count > 1 {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .disabled(photos.index == 0)
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(photos.index >= photos.urls.count - 1)
                    Text("\(photos.index + 1) of \(photos.urls.count)").textStyle(.meta, color: .mutedText).monospacedDigit()
                }
                Spacer()
                Button("Open on X") { openInBrowser(photos.postURL) }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(Space.m)
        }
        .frame(width: 860, height: 660)
        .background(Color.page)
    }

    private func step(_ n: Int) {
        photos.index = max(0, min(photos.urls.count - 1, photos.index + n))
    }
}

// MARK: Writing

/// Write or edit a reply or quote. ⌘Return saves, Esc closes.
struct XReplySheet: View {
    var post: XPost
    var reply: XReply?
    var kind = "reply"
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private let limit = 280
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var title: String {
        if reply != nil { return kind == "quote" ? "Edit quote" : "Edit reply" }
        return kind == "quote" ? "Quote \(post.person.display)" : "Reply to \(post.person.display)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).textStyle(.heading, medium: true, color: .ink)
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.xl)
            HStack(alignment: .top, spacing: Space.s) {
                XAvatar(url: post.person.avatarUrl, name: post.person.display, size: 24)
                Text(post.text.isEmpty ? "@\(post.person.handle)" : post.text)
                    .textStyle(.preview, color: .mutedText)
                    .lineLimit(3)
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.m)
            TextEditor(text: $text)
                .font(.geist(.body))
                .foregroundStyle(Color.text)
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .padding(Space.s)
                .frame(minHeight: 130)
                .background(Color.card, in: .rect(cornerRadius: Radius.field))
                .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.strokeStrong, lineWidth: 1))
                .padding(.horizontal, Space.xl)
            HStack(spacing: Space.s) {
                Text("\(limit - trimmed.count)")
                    .textStyle(.meta, color: trimmed.count > limit ? .notification : .mutedText)
                    .monospacedDigit()
                    .opacity(trimmed.count > limit - 40 ? 1 : 0)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(reply == nil ? (kind == "quote" ? "Quote" : "Reply") : "Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(trimmed.isEmpty)
            }
            .padding(Space.xl)
        }
        .frame(width: 520)
        .background(Color.page)
        .onAppear {
            text = reply?.text ?? ""
            focused = true
        }
    }

    private func save() {
        let words = trimmed
        dismiss()
        Task {
            if let reply {
                if words != reply.text { await Repo.change("update_x_reply", ["id": .string(reply.id), "text": .string(words)]) }
            } else {
                await Repo.change("write_x_reply", ["postId": .string(post.id), "text": .string(words), "kind": .string(kind)])
                Toasts.shared.show("Posts at the next check-in")
            }
            onDone()
        }
    }
}

/// The people Luke follows here: add by @username, set a company, remove.
struct XPeopleSheet: View {
    @State var people: [XPerson]
    @Environment(\.dismiss) private var dismiss
    @State private var handle = ""
    @State private var company = ""
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                TextField("@username", text: $handle).fieldBox().onSubmit(add)
                TextField("Company", text: $company).fieldBox().frame(width: 150).onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(handle.trimmingCharacters(in: .whitespaces).isEmpty || adding)
            }
            .padding(Space.l)
            if let error {
                Text(error).textStyle(.meta, color: .notification)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.l)
                    .padding(.bottom, Space.s)
            }
            Hairline()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if people.isEmpty { EmptyNote(text: "Add people to follow.") }
                    ForEach($people) { $p in
                        HStack(spacing: Space.m) {
                            XAvatar(url: p.avatarUrl, name: p.name ?? p.handle, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.display).textStyle(.control, color: .text).lineLimit(1)
                                if p.name?.isEmpty == false { Text("@\(p.handle)").textStyle(.meta, color: .mutedText).lineLimit(1) }
                            }
                            Spacer(minLength: Space.s)
                            TextField("Company", text: Binding(get: { p.company ?? "" }, set: { p.company = $0.isEmpty ? nil : $0 }))
                                .fieldBox()
                                .frame(width: 150)
                                .onSubmit { saveCompany(p) }
                            Button { remove(p) } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.icon)
                                .help("Remove")
                        }
                        .padding(.horizontal, Space.l)
                        .frame(minHeight: 52)
                        .contextMenu {
                            Button("Open on X", systemImage: "arrow.up.right.square") { openInBrowser(p.url) }
                            Button("Remove", systemImage: "trash", role: .destructive) { remove(p) }
                        }
                        Hairline()
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(Space.m)
        }
        .frame(width: 520, height: 540)
        .background(Color.page)
    }

    private func remove(_ p: XPerson) {
        withAnimation(Motion.snappy) { people.removeAll { $0.id == p.id } }
        Task { await Repo.change("unfollow_x_person", ["id": .string(p.id)]) }
    }

    private func saveCompany(_ p: XPerson) {
        let c = (p.company ?? "").trimmingCharacters(in: .whitespaces)
        Task { await Repo.change("update_x_person", ["id": .string(p.id), "company": c.isEmpty ? .null : .string(c)]) }
    }

    private func add() {
        let h = handle.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, !adding else { return }
        adding = true
        error = nil
        Task {
            defer { adding = false }
            do {
                var input: Input = ["handle": .string(h)]
                let c = company.trimmingCharacters(in: .whitespaces)
                if !c.isEmpty { input["company"] = .string(c) }
                let p = try await Repo.create("follow_x_person", input, as: XPerson.self)
                if !people.contains(where: { $0.id == p.id }) { people.insert(p, at: 0) }
                handle = ""
                company = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
