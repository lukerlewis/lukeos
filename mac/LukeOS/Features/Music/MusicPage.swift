import Observation
import SwiftUI

/// Luke's songs, podcast episodes and playlists.
@MainActor @Observable
final class MusicModel {
    static let shared = MusicModel()
    var episodes: [Episode] = []
    var playlists: [Playlist] = []
    var loaded = false

    func load() async {
        if !loaded {
            if let c = await Repo.cached("list_episodes", ["status": "all"], as: EpisodeList.self) { episodes = c.episodes }
            if let c = await Repo.cached("list_playlists", as: PlaylistList.self) { playlists = c.playlists }
        }
        if let f = try? await Repo.fetch("list_episodes", ["status": "all"], as: EpisodeList.self) { episodes = f.episodes }
        if let f = try? await Repo.fetch("list_playlists", as: PlaylistList.self) { playlists = f.playlists }
        loaded = true
    }

    var songs: [Episode] { episodes.filter { !$0.isPodcast } }
    var podcasts: [Episode] { episodes.filter { $0.isPodcast && (!$0.isFinished || $0.kept == true) } }
    var finished: [Episode] { episodes.filter { $0.isPodcast && $0.isFinished && $0.kept != true } }

    /// All songs, without those on playlists left out of shuffle.
    func shuffleable() async -> [Episode] {
        var left: Set<String> = []
        for p in playlists where p.excludedFromShuffle == true {
            if let full = try? await Repo.fetch("get_playlist", ["id": .string(p.id)], as: Playlist.self) {
                left.formUnion((full.episodes ?? []).map(\.id))
            }
        }
        return songs.filter { !left.contains($0.id) }
    }

    func noteFinished(_ ep: Episode) {
        if let i = episodes.firstIndex(where: { $0.id == ep.id }) { episodes[i].finishedAt = ISO8601DateFormatter.withFractional.string(from: .now) }
    }

    func mark(_ ep: Episode, finished: Bool) {
        if let i = episodes.firstIndex(where: { $0.id == ep.id }) {
            withAnimation(Motion.snappy) { episodes[i].finishedAt = finished ? ISO8601DateFormatter.withFractional.string(from: .now) : nil }
        }
        Task { await Repo.change("update_episode", ["id": .string(ep.id), "finished": .bool(finished)]) }
    }

    func keep(_ ep: Episode) {
        if let i = episodes.firstIndex(where: { $0.id == ep.id }) { withAnimation(Motion.snappy) { episodes[i].kept = true } }
        Task { await Repo.change("update_episode", ["id": .string(ep.id), "kept": true]) }
    }

    func rename(_ ep: Episode, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let i = episodes.firstIndex(where: { $0.id == ep.id }) { episodes[i].title = title }
        Task { await Repo.change("update_episode", ["id": .string(ep.id), "title": .string(title)]) }
    }

    /// Deleting is for good: there's no Trash for music.
    func delete(_ list: [Episode]) {
        let ids = Set(list.map(\.id))
        withAnimation(Motion.snappy) { episodes.removeAll { ids.contains($0.id) } }
        for ep in list {
            AudioPlayer.shared.forget(ep)
            Task { await Repo.change("delete_episode", ["id": .string(ep.id)]) }
        }
    }

    func add(_ ep: Episode, to p: Playlist) {
        Task {
            await Repo.change("add_to_playlist", ["playlistId": .string(p.id), "episodeIds": [.string(ep.id)]])
            Toasts.shared.show("Added to \(p.title)")
            await load()
        }
    }

    func newPlaylist(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task {
            await Repo.change("create_playlist", ["title": .string(title)])
            await load()
        }
    }

    func update(_ p: Playlist, _ changes: Input) {
        Task {
            await Repo.change("update_playlist", changes.merging(["id": .string(p.id)]) { $1 })
            await load()
        }
    }

    func delete(_ p: Playlist) {
        withAnimation(Motion.snappy) { playlists.removeAll { $0.id == p.id } }
        Task {
            await Repo.change("delete_playlist", ["id": .string(p.id)])
            await load()
        }
    }

    /// "12 items · 1 hr 20 min".
    static func summary(count: Int, seconds: Double) -> String {
        let items = "\(count) \(count == 1 ? "item" : "items")"
        let time = Episode.time(seconds, long: true)
        return seconds >= 60 && !time.isEmpty ? "\(items) · \(time)" : items
    }
}

// MARK: Music

/// Music: the library (songs and podcast episodes) and playlists.
struct MusicPage: View {
    @Environment(AppModel.self) private var app
    @State private var model = MusicModel.shared
    @State private var player = AudioPlayer.shared
    @AppStorage("musicTab") private var tab = "library"
    @State private var search = ""
    @State private var naming = false
    @State private var newTitle = ""
    @State private var adding = false
    @State private var confirmDelete: [Episode] = []

    var body: some View {
        PageScroll(width: Size.readingWidth + 100) {
            if tab == "library" { library } else { playlists }
        }
        .navigationTitle("Music")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    Text("Library").tag("library")
                    Text("Playlists").tag("playlists")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { newTitle = ""; naming = true } label: { Label("New playlist", systemImage: "text.badge.plus") }
                    .help("New playlist")
                Button { adding = true } label: { Label("Add", systemImage: "plus") }
                    .help("Add a podcast episode")
            }
        }
        .loads { await model.load() }
        .alert("New playlist", isPresented: $naming) {
            TextField("Name", text: $newTitle)
            Button("Create") { model.newPlaylist(newTitle); tab = "playlists" }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $adding) { AddPodcastSheet() }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { !confirmDelete.isEmpty }, set: { if !$0 { confirmDelete = [] } }), titleVisibility: .visible) {
            Button("Delete for good", role: .destructive) { model.delete(confirmDelete) }
        } message: {
            Text("This can't be undone.")
        }
    }

    private var deleteTitle: String {
        confirmDelete.count == 1 ? "Delete “\(confirmDelete[0].title)”?" : "Delete \(confirmDelete.count) finished episodes?"
    }

    private func matches(_ ep: Episode) -> Bool {
        let words = search.lowercased().split(separator: " ")
        let hay = "\(ep.title) \(ep.show ?? "")".lowercased()
        return words.allSatisfy { hay.contains($0) }
    }

    @ViewBuilder
    private var library: some View {
        let songs = model.songs.filter(matches)
        let podcasts = model.podcasts.filter(matches)
        let finished = model.finished.filter(matches)

        HStack(spacing: Space.s) {
            Button { player.play(songs) } label: { Label("Play", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
                .disabled(songs.isEmpty)
            Button {
                Task {
                    let keep = Set(await model.shuffleable().map(\.id))
                    player.play(songs.filter { keep.contains($0.id) }.shuffled())
                }
            } label: { Label("Shuffle", systemImage: "shuffle") }
                .buttonStyle(.bordered)
                .disabled(songs.isEmpty)
            Spacer()
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").font(.icon(.row)).foregroundStyle(Color.icon)
                TextField("Search", text: $search).textFieldStyle(.plain).font(.geist(.control))
            }
            .padding(.horizontal, Space.m)
            .frame(width: 240, height: 32)
            .background(Color.card, in: .rect(cornerRadius: Radius.field))
            .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.strokeStrong, lineWidth: 1))
        }
        .controlSize(.large)

        if !model.loaded && model.episodes.isEmpty {
            DelayedSpinner()
        } else if model.episodes.isEmpty {
            Card { EmptyNote(text: "Nothing here yet.", symbol: "music.note") }
        } else if songs.isEmpty && podcasts.isEmpty && finished.isEmpty {
            Card { EmptyNote(text: "Nothing matches.") }
        }

        if !songs.isEmpty {
            Card {
                CardHeader("Songs", symbol: "music.note", count: songs.count)
                rows(songs) { i in player.play(songs, startAt: i) }
            }
        }
        if !podcasts.isEmpty {
            Card {
                CardHeader("Podcasts", symbol: "mic", count: podcasts.count)
                rows(podcasts) { i in player.play(podcasts, startAt: i) }
            }
        }
        if !finished.isEmpty {
            Card {
                CardHeader("Finished", symbol: "checkmark.circle", count: finished.count) {
                    Button("Delete all") { confirmDelete = finished }
                        .buttonStyle(.plain)
                        .font(.geist(.preview, medium: true))
                        .foregroundStyle(Color.mutedText)
                }
                rows(finished) { i in player.play([finished[i]]) }
            }
        }
    }

    private func rows(_ list: [Episode], play: @escaping (Int) -> Void) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.id) { i, ep in
            Hairline()
            EpisodeRow(episode: ep, onPlay: { play(i) }) {
                EpisodeMenu(episode: ep, onPlay: { play(i) }, onDelete: { confirmDelete = [ep] })
            }
        }
    }

    @ViewBuilder
    private var playlists: some View {
        if model.playlists.isEmpty {
            if model.loaded { Card { EmptyNote(text: "No playlists yet.", symbol: "music.note.list") } } else { DelayedSpinner() }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: Space.l, alignment: .top)], alignment: .leading, spacing: Space.l) {
                ForEach(model.playlists) { p in
                    PlaylistTile(playlist: p)
                }
            }
        }
    }
}

/// A playlist as a tile: its emoji or cover, its name, and how much is on it.
private struct PlaylistTile: View {
    var playlist: Playlist
    @Environment(AppModel.self) private var app
    @State private var hovering = false
    @State private var renaming = false
    @State private var title = ""
    @State private var confirmDelete = false

    var body: some View {
        Button { app.push(.playlist(playlist)) } label: {
            VStack(alignment: .leading, spacing: Space.m) {
                PlaylistIcon(playlist: playlist, size: 64)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(playlist.title).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                    Text(MusicModel.summary(count: playlist.count ?? 0, seconds: playlist.seconds ?? 0))
                        .textStyle(.meta, color: .mutedText)
                        .lineLimit(1)
                }
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Color.raised : Color.card, in: .rect(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right.square") { app.push(.playlist(playlist)) }
            Button("Play", systemImage: "play") { play(shuffled: false) }
            Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
            Divider()
            Button("Rename…", systemImage: "pencil") { title = playlist.title; renaming = true }
            Toggle("Leave out of shuffle", isOn: Binding(
                get: { playlist.excludedFromShuffle == true },
                set: { MusicModel.shared.update(playlist, ["excludeFromShuffle": .bool($0)]) }
            ))
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
        }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $title)
            Button("Save") { if !title.isEmpty { MusicModel.shared.update(playlist, ["title": .string(title)]) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(playlist.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { MusicModel.shared.delete(playlist) }
        } message: {
            Text("The songs and episodes stay in your library.")
        }
    }

    private func play(shuffled: Bool) {
        Task {
            guard let full = try? await Repo.fetch("get_playlist", ["id": .string(playlist.id)], as: Playlist.self) else { return }
            let list = full.episodes ?? []
            AudioPlayer.shared.play(shuffled ? list.shuffled() : list)
        }
    }
}

/// A playlist's emoji or cover on a grey tile.
struct PlaylistIcon: View {
    var playlist: Playlist
    var size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22).fill(Color.muted)
            if let icon = playlist.icon, !icon.isEmpty {
                Text(icon).font(.system(size: size * 0.48))
            } else {
                Image(systemName: "music.note.list").font(.system(size: size * 0.36)).foregroundStyle(Color.icon)
            }
            if playlist.artworkUrl != nil {
                Artwork(path: playlist.artworkUrl, symbol: "music.note.list", size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Cover art, or a grey tile with a symbol when there is none.
struct Artwork: View {
    var path: String?
    var symbol = "music.note"
    var size: CGFloat = Size.artworkRow
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.muted
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity)
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.38)).foregroundStyle(Color.icon)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: max(5, size * 0.18)))
        .task(id: path) {
            image = nil
            guard let path, !path.isEmpty else { return }
            let loaded = await ImageStore.shared.image(path)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}

// MARK: Rows

/// One song or episode: cover, title, a quiet second line, and a menu that shows on hover.
struct EpisodeRow<Menu: View>: View {
    var episode: Episode
    var onPlay: () -> Void
    @ViewBuilder var menu: Menu
    @State private var player = AudioPlayer.shared
    @State private var hovering = false

    private var isCurrent: Bool { player.current?.id == episode.id }

    var body: some View {
        HStack(spacing: Space.m) {
            ZStack {
                Artwork(path: episode.artworkUrl, symbol: episode.isPodcast ? "mic" : "music.note")
                if hovering || isCurrent {
                    RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45))
                    if isCurrent, player.isPlaying, !hovering {
                        PlayingBars().foregroundStyle(.white)
                    } else {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.icon(.row))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(width: Size.artworkRow, height: Size.artworkRow)

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text(episode.title)
                        .textStyle(.control, medium: isCurrent, color: episode.isFinished ? .mutedText : .text)
                        .lineLimit(1)
                    ClaudeMark(madeBy: episode.madeBy)
                }
                HStack(spacing: Space.xs) {
                    if isCurrent {
                        Text(player.isPlaying ? "Playing" : "Paused").foregroundStyle(Color.ink)
                        Text("·")
                    }
                    if let show = episode.show, !show.isEmpty {
                        Text(show).lineLimit(1)
                        if !episode.lengthLabel.isEmpty { Text("·") }
                    }
                    Text(episode.lengthLabel).monospacedDigit()
                }
                .textStyle(.meta, color: .mutedText)
            }
            Spacer(minLength: Space.m)
            if let total = episode.durationSeconds, total > 0, episode.isPodcast, !episode.isFinished {
                let at = isCurrent ? player.position : (episode.positionSeconds ?? 0)
                if at > 5 {
                    ProgressView(value: min(1, at / total)).tint(Color.ink).frame(width: 84)
                }
            }
            SwiftUI.Menu { menu } label: {
                Image(systemName: "ellipsis").font(.icon(.row)).foregroundStyle(Color.icon).frame(width: 28, height: 28).contentShape(.rect)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, Space.inset)
        .frame(minHeight: 60)
        .background(hovering ? Color.muted.opacity(0.6) : Color.clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { isCurrent ? player.toggle() : onPlay() }
        .contextMenu { menu }
    }
}

/// Everything a song or episode can do, for its ⋯ button and its right-click menu.
struct EpisodeMenu: View {
    var episode: Episode
    var onPlay: () -> Void
    var onDelete: () -> Void
    @State private var model = MusicModel.shared
    @State private var player = AudioPlayer.shared

    var body: some View {
        if player.current?.id == episode.id {
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause" : "play") { player.toggle() }
        } else {
            Button("Play", systemImage: "play", action: onPlay)
        }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(episode) }
        SwiftUI.Menu("Add to playlist", systemImage: "text.badge.plus") {
            if model.playlists.isEmpty { Text("No playlists yet") }
            ForEach(model.playlists) { p in
                Button(p.icon.map { "\($0) \(p.title)" } ?? p.title) { model.add(episode, to: p) }
            }
        }
        if episode.isPodcast {
            Divider()
            Button(episode.isFinished ? "Mark as not finished" : "Mark as finished", systemImage: episode.isFinished ? "circle" : "checkmark.circle") {
                model.mark(episode, finished: !episode.isFinished)
            }
            if episode.isFinished, episode.kept != true {
                Button("Keep", systemImage: "bookmark") { model.keep(episode) }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
    }
}

// MARK: Playlist

/// One playlist: play, shuffle, and its songs in order.
struct PlaylistPage: View {
    var playlist: Playlist
    @Environment(AppModel.self) private var app
    @State private var full: Playlist?
    @State private var player = AudioPlayer.shared
    @State private var renaming = false
    @State private var title = ""
    @State private var confirmDelete = false
    @State private var deleteEpisode: Episode?

    private var shown: Playlist { full ?? playlist }
    private var episodes: [Episode] { full?.episodes ?? [] }

    var body: some View {
        PageScroll(width: Size.readingWidth + 100) {
            HStack(spacing: Space.l) {
                PlaylistIcon(playlist: shown, size: 96)
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(shown.title).textStyle(.title, medium: true, color: .ink).lineLimit(2)
                    Text(MusicModel.summary(count: full == nil ? (playlist.count ?? 0) : episodes.count,
                                            seconds: full == nil ? (playlist.seconds ?? 0) : episodes.reduce(0) { $0 + ($1.durationSeconds ?? 0) }))
                        .textStyle(.preview, color: .mutedText)
                    HStack(spacing: Space.s) {
                        Button { player.play(episodes) } label: { Label("Play", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                        Button { player.play(episodes.shuffled()) } label: { Label("Shuffle", systemImage: "shuffle") }
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    .disabled(episodes.isEmpty)
                    .padding(.top, Space.xs)
                }
                Spacer(minLength: 0)
            }

            if full == nil {
                DelayedSpinner()
            } else if episodes.isEmpty {
                Card { EmptyNote(text: "Nothing on this playlist yet.", symbol: "music.note.list") }
            } else {
                Card {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { i, ep in
                        if i > 0 { Hairline() }
                        EpisodeRow(episode: ep, onPlay: { player.play(episodes, startAt: i) }) {
                            EpisodeMenu(episode: ep, onPlay: { player.play(episodes, startAt: i) }, onDelete: { deleteEpisode = ep })
                            Divider()
                            Button("Move up", systemImage: "arrow.up") { move(i, by: -1) }.disabled(i == 0)
                            Button("Move down", systemImage: "arrow.down") { move(i, by: 1) }.disabled(i == episodes.count - 1)
                            Button("Take off this playlist", systemImage: "minus.circle") { remove(ep) }
                        }
                    }
                }
            }
        }
        .navigationTitle(shown.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Rename…", systemImage: "pencil") { title = shown.title; renaming = true }
                    Toggle("Leave out of shuffle", isOn: Binding(
                        get: { shown.excludedFromShuffle == true },
                        set: { on in
                            full?.excludedFromShuffle = on
                            MusicModel.shared.update(playlist, ["excludeFromShuffle": .bool(on)])
                        }
                    ))
                    Divider()
                    Button("Delete playlist", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .loads { await load() }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $title)
            Button("Save") {
                guard !title.isEmpty else { return }
                full?.title = title
                MusicModel.shared.update(playlist, ["title": .string(title)])
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(shown.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                MusicModel.shared.delete(playlist)
                if !app.path.isEmpty { app.path.removeLast() }
            }
        } message: {
            Text("The songs and episodes stay in your library.")
        }
        .confirmationDialog("Delete “\(deleteEpisode?.title ?? "")”?", isPresented: Binding(get: { deleteEpisode != nil }, set: { if !$0 { deleteEpisode = nil } }), titleVisibility: .visible) {
            Button("Delete for good", role: .destructive) {
                if let ep = deleteEpisode {
                    full?.episodes?.removeAll { $0.id == ep.id }
                    MusicModel.shared.delete([ep])
                }
            }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func load() async {
        let input: Input = ["id": .string(playlist.id)]
        if full == nil, let c = await Repo.cached("get_playlist", input, as: Playlist.self) { full = c }
        if let f = try? await Repo.fetch("get_playlist", input, as: Playlist.self) { full = f }
        if full == nil { full = playlist; full?.episodes = [] }
    }

    private func remove(_ ep: Episode) {
        withAnimation(Motion.snappy) { full?.episodes?.removeAll { $0.id == ep.id } }
        Task {
            await Repo.change("remove_from_playlist", ["playlistId": .string(playlist.id), "episodeIds": [.string(ep.id)]])
            await MusicModel.shared.load()
        }
    }

    private func move(_ i: Int, by delta: Int) {
        guard var list = full?.episodes, list.indices.contains(i + delta) else { return }
        list.swapAt(i, i + delta)
        withAnimation(Motion.snappy) { full?.episodes = list }
        Task { await Repo.change("update_playlist", ["id": .string(playlist.id), "episodeIds": .array(list.map { .string($0.id) })]) }
    }
}

// MARK: Adding a podcast

struct PodcastShow: Codable, Hashable, Sendable, Identifiable {
    var podcastId: String?
    var title: String
    var author: String?
    var artworkUrl: String?
    var feedUrl: String
    var episodeCount: Int?
    var id: String { feedUrl }
}

struct PodcastEpisode: Codable, Hashable, Sendable, Identifiable {
    var guid: String
    var title: String
    var publishedAt: String?
    var durationSeconds: Double?
    var description: String?
    var artworkUrl: String?
    var addedId: String?
    var id: String { guid }
}

struct PodcastAnswer: Codable, Sendable {
    var show: PodcastShow
    var total: Int?
    var episodes: [PodcastEpisode]
}

/// Find a podcast by name, or paste a link, then add episodes one at a time.
struct AddPodcastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var shows: [PodcastShow]?
    @State private var show: PodcastAnswer?
    @State private var filter = ""
    @State private var busy = false
    @State private var adding: String?
    @State private var added: Set<String> = []
    @State private var error: String?
    @FocusState private var focused: Bool

    private struct ShowsAnswer: Codable { var shows: [PodcastShow] }
    private struct Added: Codable { var id: String?; var alreadyAdded: Bool? }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                if show != nil {
                    Button { show = nil; filter = "" } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.icon)
                        .help("Back")
                }
                Image(systemName: "magnifyingglass").font(.icon(.row)).foregroundStyle(Color.icon)
                if show == nil {
                    TextField("Search podcasts, or paste a link", text: $query)
                        .textFieldStyle(.plain)
                        .font(.geist(.control))
                        .focused($focused)
                        .onSubmit(find)
                } else {
                    TextField("Search episodes", text: $filter)
                        .textFieldStyle(.plain)
                        .font(.geist(.control))
                }
                if busy { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.l)
            .frame(height: 52)
            Hairline()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let error {
                        EmptyNote(text: error)
                    } else if let show {
                        showHeader(show.show)
                        let words = filter.lowercased().split(separator: " ")
                        let list = show.episodes.filter { e in words.allSatisfy { "\(e.title) \(e.description ?? "")".lowercased().contains($0) } }
                        if list.isEmpty { EmptyNote(text: "No episodes.") }
                        ForEach(list) { e in
                            Hairline()
                            episodeRow(e, feed: show.show.feedUrl)
                        }
                    } else if let shows {
                        if shows.isEmpty { EmptyNote(text: "No podcasts found.") }
                        ForEach(Array(shows.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { Hairline() }
                            HoverRow(action: { open(s) }) {
                                HStack(spacing: Space.m) {
                                    Artwork(path: s.artworkUrl, symbol: "mic")
                                    VStack(alignment: .leading, spacing: Space.xs) {
                                        Text(s.title).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                                        if let a = s.author { Text(a).textStyle(.meta, color: .mutedText).lineLimit(1) }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.icon(.meta)).foregroundStyle(Color.icon)
                                }
                                .padding(.horizontal, Space.l)
                                .frame(minHeight: 60)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 600, height: 560)
        .background(Color.page)
        .onAppear { focused = true }
    }

    private func showHeader(_ s: PodcastShow) -> some View {
        HStack(spacing: Space.m) {
            Artwork(path: s.artworkUrl, symbol: "mic", size: 56)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(s.title).textStyle(.heading, medium: true, color: .ink).lineLimit(2)
                if let a = s.author { Text(a).textStyle(.meta, color: .mutedText).lineLimit(1) }
            }
            Spacer()
        }
        .padding(Space.l)
    }

    private func episodeRow(_ e: PodcastEpisode, feed: String) -> some View {
        let isAdded = e.addedId != nil || added.contains(e.guid)
        return HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(e.title).textStyle(.control, medium: true, color: .text).lineLimit(2)
                HStack(spacing: Space.xs) {
                    if let d = Stamp.day(e.publishedAt) { Text(Day.dayAndMonth(d)) }
                    if let s = e.durationSeconds, s > 0 { Text("·"); Text(Episode.time(s, long: true)) }
                }
                .textStyle(.meta, color: .mutedText)
                if let d = e.description, !d.isEmpty {
                    Text(d).textStyle(.meta, color: .mutedText).lineLimit(2)
                }
            }
            Spacer(minLength: Space.m)
            if isAdded {
                Label("Added", systemImage: "checkmark").textStyle(.preview, color: .mutedText).labelStyle(.titleAndIcon)
            } else if adding == e.guid {
                ProgressView().controlSize(.small)
            } else {
                Button("Add") { add(e, feed: feed) }.buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
    }

    private func find() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let isLink = !q.contains(" ") && q.contains(".") && (q.contains("/") || q.hasPrefix("http"))
                if isLink {
                    show = try await Repo.create("get_podcast", ["url": .string(q)], as: PodcastAnswer.self)
                } else {
                    shows = try await Repo.create("search_podcasts", ["query": .string(q)], as: ShowsAnswer.self).shows
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func open(_ s: PodcastShow) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                var out = try await Repo.create("get_podcast", ["feedUrl": .string(s.feedUrl), "limit": 200], as: PodcastAnswer.self)
                if out.show.artworkUrl == nil { out.show.artworkUrl = s.artworkUrl }
                if !s.title.isEmpty { out.show.title = s.title }
                show = out
            } catch {
                Toasts.shared.show(error.localizedDescription)
            }
        }
    }

    private func add(_ e: PodcastEpisode, feed: String) {
        adding = e.guid
        Task {
            defer { adding = nil }
            do {
                let out = try await Repo.create("add_episode", ["feedUrl": .string(feed), "guid": .string(e.guid)], as: Added.self)
                added.insert(e.guid)
                Toasts.shared.show(out.alreadyAdded == true ? "Already in Music" : "Added")
                await MusicModel.shared.load()
            } catch {
                Toasts.shared.show(error.localizedDescription)
            }
        }
    }
}

// MARK: The player

/// What's playing, floating on glass at the bottom of the window: cover, title, transport, scrubber, speed, close.
struct PlayerBar: View {
    @State private var player = AudioPlayer.shared
    @State private var dragging: Double?
    @State private var showQueue = false

    var body: some View {
        if let ep = player.current {
            HStack(spacing: Space.l) {
                HStack(spacing: Space.m) {
                    Artwork(path: ep.artworkUrl, symbol: ep.isPodcast ? "mic" : "music.note", size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ep.title).textStyle(.preview, medium: true, color: .ink).lineLimit(1)
                        if let show = ep.show, !show.isEmpty {
                            Text(show).textStyle(.meta, color: .mutedText).lineLimit(1)
                        }
                    }
                }
                .frame(width: 220, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { showQueue.toggle() }
                .popover(isPresented: $showQueue, arrowEdge: .top) { QueuePopover() }
                .help("Up next")

                HStack(spacing: Space.xs) {
                    if ep.isPodcast {
                        transport("gobackward.15", help: "Back 15 seconds") { player.skip(-15) }
                    } else {
                        transport("backward.fill", help: "Previous") { player.previous() }
                    }
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.icon(.bar))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .tint(.ink)
                    .foregroundStyle(Color.onSolid)
                    .help(player.isPlaying ? "Pause" : "Play")
                    if ep.isPodcast {
                        transport("goforward.30", help: "Forward 30 seconds") { player.skip(30) }
                    }
                    transport("forward.fill", help: "Next") { player.next() }
                        .disabled(player.upNext.isEmpty)
                }

                HStack(spacing: Space.s) {
                    let at = dragging ?? player.position
                    Text(Episode.time(at)).frame(width: 46, alignment: .trailing)
                    Slider(
                        value: Binding(get: { dragging ?? player.position }, set: { dragging = $0 }),
                        in: 0...max(1, player.duration)
                    ) { editing in
                        if !editing, let d = dragging {
                            player.seek(to: d)
                            dragging = nil
                        }
                    }
                    .controlSize(.small)
                    .tint(.ink)
                    Text("-" + Episode.time(max(0, player.duration - at))).frame(width: 52, alignment: .leading)
                }
                .font(.geist(.meta))
                .monospacedDigit()
                .foregroundStyle(Color.mutedText)

                Menu {
                    Picker("Speed", selection: $player.speed) {
                        ForEach(AudioPlayer.speeds, id: \.self) { s in Text(Self.speedLabel(s)).tag(s) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text(Self.speedLabel(player.speed)).font(.geist(.preview, medium: true)).monospacedDigit()
                        .frame(minWidth: 34)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Speed")

                Button { player.stop() } label: {
                    Image(systemName: "xmark").font(.icon(.row)).frame(width: 26, height: 26).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.icon)
                .help("Close the player")
            }
            .padding(.leading, Space.m)
            .padding(.trailing, Space.l)
            .frame(height: 60)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .frame(maxWidth: 1000)
            .padding(.horizontal, Space.xl)
            .padding(.bottom, Space.l)
            .padding(.top, Space.s)
        }
    }

    private func transport(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.icon(.bar)).frame(width: 32, height: 32).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .help(help)
    }

    static func speedLabel(_ s: Float) -> String {
        (s == s.rounded() ? String(format: "%.0f", s) : "\(s)") + "×"
    }
}

/// What's playing and what comes next.
private struct QueuePopover: View {
    @State private var player = AudioPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let ep = player.current {
                HStack(spacing: Space.m) {
                    Artwork(path: ep.artworkUrl, symbol: ep.isPodcast ? "mic" : "music.note", size: 64)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(ep.title).textStyle(.control, medium: true, color: .ink).lineLimit(2)
                        if let show = ep.show { Text(show).textStyle(.meta, color: .mutedText).lineLimit(1) }
                    }
                }
                .padding(Space.l)
            }
            if !player.upNext.isEmpty {
                Hairline()
                Text("Up next").textStyle(.meta, medium: true, color: .mutedText)
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.m)
                    .padding(.bottom, Space.xs)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(player.upNext.prefix(30).enumerated()), id: \.offset) { _, ep in
                            HStack(spacing: Space.s) {
                                Artwork(path: ep.artworkUrl, symbol: ep.isPodcast ? "mic" : "music.note", size: 28)
                                Text(ep.title).textStyle(.preview, color: .text).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Space.l)
                            .padding(.vertical, Space.xs)
                        }
                    }
                    .padding(.bottom, Space.m)
                }
                .frame(maxHeight: 260)
            }
        }
        .frame(width: 320)
    }
}
