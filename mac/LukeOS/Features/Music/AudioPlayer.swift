import AppKit
import AVFoundation
import MediaPlayer
import Observation

/// Plays songs and episodes, with the Mac's media keys, Control Centre and AirPods controls,
/// resuming where Luke left off and saving his place every 15 seconds and on pause.
@MainActor @Observable
final class AudioPlayer {
    static let shared = AudioPlayer()

    static let speeds: [Float] = [0.8, 1, 1.2, 1.5, 1.75, 2]

    private(set) var queue: [Episode] = []
    private(set) var index = 0
    var current: Episode? { queue.indices.contains(index) ? queue[index] : nil }
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var loading = false
    var speed: Float = UserDefaults.standard.object(forKey: "speed") as? Float ?? 1 {
        didSet {
            UserDefaults.standard.set(speed, forKey: "speed")
            if isPlaying { player.rate = speed }
            updateNowPlaying()
        }
    }
    /// A podcast that just ended, so the page can offer to delete or keep it.
    var justFinished: Episode?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusWatch: NSKeyValueObservation?
    private var lastSaved = Date.distantPast
    private var artwork: MPMediaItemArtwork?

    private init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = ObjectIdentifier(note.object as AnyObject)
            MainActor.assumeIsolated {
                guard let self, let current = self.player.currentItem, ObjectIdentifier(current) == item else { return }
                self.ended()
            }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AudioPlayer.shared.failed() }
        }
        setUpRemoteCommands()
    }

    /// A file that won't load (a dead podcast link, no connection): say so and move on.
    private func failed() {
        loading = false
        isPlaying = false
        Toasts.shared.show("Couldn't play that.")
        if index + 1 < queue.count {
            index += 1
            load(queue[index], autoplay: true)
        } else {
            updateNowPlaying()
        }
    }

    // MARK: Playing

    /// Plays a list from one of its items. Podcasts carry on from where Luke stopped; songs start at the top.
    func play(_ list: [Episode], startAt start: Int = 0) {
        guard list.indices.contains(start) else { return }
        saveNow()
        queue = list
        index = start
        load(list[start], autoplay: true)
    }

    /// Loads a list without starting it (the screenshot tour shows the player bar silently).
    func cue(_ list: [Episode], startAt start: Int = 0) {
        guard list.indices.contains(start) else { return }
        queue = list
        index = start
        duration = list[start].durationSeconds ?? 0
        position = min(list[start].positionSeconds ?? 0, duration)
        loadArtwork(list[start])
    }

    func playNext(_ ep: Episode) {
        guard current != nil else { play([ep]); return }
        queue.removeAll { $0.id == ep.id && $0.id != current?.id }
        if let i = queue.firstIndex(where: { $0.id == current?.id }) { index = i }
        queue.insert(ep, at: min(index + 1, queue.count))
        Toasts.shared.show("Playing next")
    }

    /// What comes after the current one.
    var upNext: [Episode] { Array(queue.dropFirst(index + 1)) }

    private func load(_ ep: Episode, autoplay: Bool) {
        guard let url = Self.url(for: ep) else {
            Toasts.shared.show("That episode couldn't be loaded.")
            return
        }
        var options: [String: Any] = [:]
        if url.host() == LukeAPI.shared.baseURL.host(), let token = TokenStore.token {
            options["AVURLAssetHTTPHeaderFieldsKey"] = ["authorization": "Bearer \(token)"]
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        statusWatch = item.observe(\.status) { item, _ in
            let bad = item.status == .failed
            Task { @MainActor in if bad { AudioPlayer.shared.failed() } }
        }
        player.replaceCurrentItem(with: item)
        let total = ep.durationSeconds ?? 0
        let resume = !SharedConfig.isDemo && ep.isPodcast && !(total > 0 && (ep.positionSeconds ?? 0) > total - 10) ? (ep.positionSeconds ?? 0) : 0
        position = resume
        duration = total
        if resume > 0 { player.seek(to: CMTime(seconds: resume, preferredTimescale: 600)) }
        loading = true
        artwork = nil
        loadArtwork(ep)
        if autoplay { play() }
        updateNowPlaying()
        Task { await Repo.change("update_episode", ["id": .string(ep.id), "played": true]) }
    }

    func play() {
        guard player.currentItem != nil else { if let c = current { load(c, autoplay: true) }; return }
        player.playImmediately(atRate: speed)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        saveNow()
        updateNowPlaying()
    }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        let s = max(0, min(seconds, duration > 0 ? duration - 1 : seconds))
        position = s
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    func next() {
        saveNow()
        guard index + 1 < queue.count else { return }
        index += 1
        load(queue[index], autoplay: true)
    }

    func previous() {
        if position > 5 || index == 0 { seek(to: 0); return }
        saveNow()
        index -= 1
        load(queue[index], autoplay: true)
    }

    /// Closes the player.
    func stop() {
        saveNow()
        player.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        isPlaying = false
        position = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// Something was deleted from the library: take it out of the queue too.
    func forget(_ ep: Episode) {
        if current?.id == ep.id { queue.count > index + 1 ? next() : stop() }
        guard let i = queue.firstIndex(where: { $0.id == ep.id }), i != index else { return }
        queue.remove(at: i)
        if i < index { index -= 1 }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        if loading, player.timeControlStatus == .playing { loading = false }
        position = seconds
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        if isPlaying, Date.now.timeIntervalSince(lastSaved) > 15 { saveNow() }
    }

    /// Saves where Luke is (podcasts only; songs always start at the top).
    func saveNow() {
        guard let ep = current, ep.isPodcast, position > 1 else { return }
        lastSaved = .now
        queue[index].positionSeconds = position
        let input: Input = [
            "id": .string(ep.id), "positionSeconds": .number(position.rounded()),
            "durationSeconds": duration > 0 ? .number(duration.rounded()) : .null, "played": true,
        ]
        Task { await Repo.change("update_episode", input.filter { !$0.value.isNull }) }
    }

    private func ended() {
        guard let done = current else { return }
        if done.isPodcast {
            Task { await Repo.change("update_episode", ["id": .string(done.id), "finished": true]) }
            queue[index].finishedAt = ISO8601DateFormatter.withFractional.string(from: .now)
            justFinished = done
            MusicModel.shared.noteFinished(done)
        } else {
            Task { await Repo.change("update_episode", ["id": .string(done.id), "positionSeconds": 0]) }
        }
        if index + 1 < queue.count {
            index += 1
            load(queue[index], autoplay: true)
        } else {
            isPlaying = false
            position = 0
            seek(to: 0)
            updateNowPlaying()
        }
    }

    static func url(for ep: Episode) -> URL? {
        guard let src = ep.src else { return nil }
        if SharedConfig.isDemo {
            // Demo: the bundled songs stand in for everything.
            return Bundle.main.url(forResource: "Fixtures", withExtension: nil).flatMap { folder in
                (try? FileManager.default.contentsOfDirectory(at: folder.appending(path: "files"), includingPropertiesForKeys: nil))?
                    .filter { $0.pathExtension == "mp3" }.sorted { $0.path < $1.path }.first
            }
        }
        return LukeAPI.shared.fileURL(src)
    }

    // MARK: Media keys and Now Playing

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.play() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
        c.skipForwardCommand.preferredIntervals = [30]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.skip(30) }; return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.skip(-15) }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            MainActor.assumeIsolated { self?.seek(to: t) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let ep = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        let c = MPRemoteCommandCenter.shared()
        // Podcasts get skip buttons; songs get next and previous.
        c.skipForwardCommand.isEnabled = ep.isPodcast
        c.skipBackwardCommand.isEnabled = ep.isPodcast
        c.nextTrackCommand.isEnabled = !ep.isPodcast || index + 1 < queue.count
        c.previousTrackCommand.isEnabled = !ep.isPodcast
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: ep.title,
            MPMediaItemPropertyArtist: ep.show ?? "LukeOS",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func loadArtwork(_ ep: Episode) {
        guard let path = ep.artworkUrl else { return }
        Task {
            guard let image = await ImageStore.shared.image(path), current?.id == ep.id else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }
}
