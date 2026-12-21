#if os(macOS)
    import AppKit
    import MediaPlayer
    import Observation
    import SonicModel

    /// Connects the player to the system's media controls: Now Playing in
    /// Control Center and the menu bar, the keyboard's media keys, and AirPods
    /// and other headphones (plan: "Now Playing and media keys on the Mac").
    ///
    /// - **What is shown**: the episode's title, its show, the artwork, the
    ///   length, the place and the speed. The system moves the place along by
    ///   itself from the last place and the rate, so the info is written again
    ///   only when something changes or the place jumps (a seek), not on every
    ///   tick.
    /// - **What comes back**: play, pause, play/pause, skip back and forward by
    ///   the lengths in Settings, a new place from the scrubber, a new speed.
    ///   Next and previous track (the F7 and F9 keys, a double or triple press
    ///   on headphones) skip forward and back, as Apple Podcasts does, rather
    ///   than leave the episode.
    ///
    /// Command handlers may run on any thread; each hops to the main actor.
    @MainActor
    public final class NowPlaying {
        private let player: Player
        private let artwork: @Sendable (String) async -> CGImage?
        private let center = MPNowPlayingInfoCenter.default()
        private let commands = MPRemoteCommandCenter.shared()
        private var started = false
        /// What was written last, so unchanged state writes nothing.
        private var written: Snapshot?
        /// The place written last and when, to tell a jump from playing on.
        private var writtenPlace: (seconds: Double, at: Date, rate: Double)?
        /// The artwork of the episode shown, once loaded.
        private var cover: (address: String, artwork: MPMediaItemArtwork)?
        private var coverLoading: String?
        /// The skip lengths the commands offer, as last set.
        private var intervals: (back: Int, forward: Int)?

        /// What Now Playing shows, apart from the place.
        struct Snapshot: Equatable {
            var ref: EpisodeRef?
            var title: String?
            var show: String?
            var duration: Double?
            var rate: Double
            var speed: Double
            var hasCover: Bool
            var chapter: String?
        }

        /// `artwork` loads a picture by address (the app's artwork cache).
        public init(player: Player, artwork: @escaping @Sendable (String) async -> CGImage?) {
            self.player = player
            self.artwork = artwork
        }

        /// Registers the commands and starts following the player.
        public func start() {
            guard !started else { return }
            started = true
            registerCommands()
            follow()
        }

        // MARK: - Following the player

        private func follow() {
            withObservationTracking {
                update()
            } onChange: { [weak self] in
                Task { @MainActor in self?.follow() }
            }
        }

        /// Writes the info when it changed; reads every property it depends on.
        private func update() {
            let settings = player.settings
            if intervals?.back != settings.skipBackSec || intervals?.forward != settings.skipForwardSec {
                intervals = (settings.skipBackSec, settings.skipForwardSec)
                commands.skipForwardCommand.preferredIntervals = [NSNumber(value: settings.skipForwardSec)]
                commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: settings.skipBackSec)]
            }

            guard let episode = player.episode else {
                if written != nil {
                    center.nowPlayingInfo = nil
                    center.playbackState = .stopped
                    written = nil
                    writtenPlace = nil
                }
                return
            }
            if let address = episode.artworkURL, cover?.address != address { loadCover(address) }

            let sounding = player.isPlaying && !player.isBuffering
            let snapshot = Snapshot(
                ref: episode.ref, title: episode.title, show: episode.showTitle, duration: player.duration,
                rate: sounding ? player.speed : 0, speed: player.speed,
                hasCover: cover != nil && cover?.address == episode.artworkURL,
                chapter: player.chapterIndex.flatMap { player.chapters[$0].title })
            let place = player.position
            guard snapshot != written || jumped(to: place) else { return }

            var info: [String: Any] = [
                MPMediaItemPropertyTitle: episode.title ?? "Untitled episode",
                MPNowPlayingInfoPropertyElapsedPlaybackTime: place,
                MPNowPlayingInfoPropertyPlaybackRate: snapshot.rate,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: player.speed,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                MPMediaItemPropertyMediaType: MPMediaType.podcast.rawValue,
            ]
            if let show = episode.showTitle {
                info[MPMediaItemPropertyArtist] = snapshot.chapter.map { "\(show) · \($0)" } ?? show
                info[MPMediaItemPropertyAlbumTitle] = show
                info[MPMediaItemPropertyPodcastTitle] = show
            }
            if let duration = player.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
            if let cover, cover.address == episode.artworkURL { info[MPMediaItemPropertyArtwork] = cover.artwork }
            if let chapter = player.chapterIndex {
                info[MPNowPlayingInfoPropertyChapterNumber] = chapter
                info[MPNowPlayingInfoPropertyChapterCount] = player.chapters.count
            }
            center.nowPlayingInfo = info
            center.playbackState = player.isPlaying ? .playing : .paused
            written = snapshot
            writtenPlace = (place, .now, snapshot.rate)
        }

        /// Whether the place moved other than by playing on: a seek, a skip.
        private func jumped(to place: Double) -> Bool {
            guard let last = writtenPlace else { return true }
            let expected = last.seconds + Date.now.timeIntervalSince(last.at) * last.rate
            return abs(place - expected) > 1.5
        }

        private func loadCover(_ address: String) {
            guard coverLoading != address else { return }
            coverLoading = address
            let load = artwork
            Task {
                let image = await load(address)
                guard coverLoading == address else { return }
                coverLoading = nil
                guard let image else { return }
                cover = (address, Self.artwork(image))
                written = nil  // write again, with the picture
                update()
            }
        }

        /// The system asks for the picture from its own threads, so the handler
        /// is made outside the main actor and holds the image itself.
        nonisolated private static func artwork(_ image: CGImage) -> MPMediaItemArtwork {
            let size = CGSize(width: image.width, height: image.height)
            let picture = NSImage(cgImage: image, size: size)
            return MPMediaItemArtwork(boundsSize: size) { _ in picture }
        }

        // MARK: - Commands

        private func registerCommands() {
            let player = player
            func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
                command.isEnabled = true
                command.addTarget { @Sendable [weak player] _ in
                    Task { @MainActor in
                        guard let player else { return }
                        action(player)
                    }
                    return .success
                }
            }
            on(commands.playCommand) { $0.resume() }
            on(commands.pauseCommand) { $0.pause() }
            on(commands.togglePlayPauseCommand) { $0.playOrPause() }
            on(commands.skipForwardCommand) { $0.skipForward() }
            on(commands.skipBackwardCommand) { $0.skipBack() }
            on(commands.nextTrackCommand) { $0.skipForward() }
            on(commands.previousTrackCommand) { $0.skipBack() }

            commands.changePlaybackPositionCommand.isEnabled = true
            commands.changePlaybackPositionCommand.addTarget { @Sendable [weak player] event in
                guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                    return .commandFailed
                }
                Task { @MainActor in player?.seek(to: seconds) }
                return .success
            }
            commands.changePlaybackRateCommand.isEnabled = true
            commands.changePlaybackRateCommand.supportedPlaybackRates = Speed.presets.map { NSNumber(value: $0) }
            commands.changePlaybackRateCommand.addTarget { @Sendable [weak player] event in
                guard let rate = (event as? MPChangePlaybackRateCommandEvent)?.playbackRate else {
                    return .commandFailed
                }
                Task { @MainActor in player?.setSpeed(Double(rate)) }
                return .success
            }
        }
    }
#endif
