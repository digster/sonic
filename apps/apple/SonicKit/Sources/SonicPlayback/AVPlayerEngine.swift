import AVFoundation
import Combine
import SonicLibrary
import SonicModel

/// The player's engine on Apple's platforms: one `AVPlayer`.
///
/// - Streams carry Sonic's user agent (`UserAgent.sonic`), as feed requests
///   do, so publishers count the listens.
/// - Speed changes keep the voice's pitch (`.spectral`, the best of the
///   time-pitch algorithms; the Mac has the processor time to spare).
/// - Observations (KVO and notifications) arrive through Combine on the main
///   queue, so their handlers run on the main actor as Swift 6 expects; the
///   periodic time observer is given the main queue for the same reason.
/// - **Trim silence** plays a downloaded episode with the middles of its pauses
///   left out (`PauseFinder`). It starts whole, as finding them takes a second or
///   two; the edited one takes over inside the next pause, where that is not heard,
///   or at once when nothing plays. All times given and taken stay places in the
///   episode (`EditList`).
/// - **Voice boost** is a tap on the item's sound (`VoiceBoostTap`).
/// - A start position is a seek made right after loading; a `play` asked for
///   before that seek finishes waits for it, so playback never begins at 0 and
///   then jumps.
@MainActor
public final class AVPlayerEngine: PlayerEngine {
    public var onEvent: (@MainActor (EngineEvent) -> Void)?

    private let player = AVPlayer()
    private let userAgent: String
    private var timeObserver: Any?
    private var playerObservations: Set<AnyCancellable> = []
    private var itemObservations: Set<AnyCancellable> = []
    /// The start seek of the item just loaded has not finished.
    private var isSeekingToStart = false
    /// A rate asked for while the start seek was running.
    private var pendingRate: Double?
    /// Counts loads, so a seek that finishes after the next load is ignored.
    private var loadGeneration = 0
    /// The address loaded last.
    private var loadedURL: URL?

    private var sound = SoundSettings()
    private let boost = VoiceBoostTap()
    /// The episode as it is, and its sound once that is known.
    private var whole: AVURLAsset?
    private var wholeTracks: [AVAssetTrack] = []
    /// What the item in the player leaves out; nil when it is the whole episode.
    private var edits: EditList?
    /// Where an item that has just taken over is to be. Until it has got there it
    /// says 0, which is no place anyone should save; for a few reports at most.
    private var arriving: (place: Double, patience: Int)?
    /// Looking for the pauses.
    private var trimming: Task<Void, Never>?
    /// The edited episode, waiting for a moment to take over.
    private var trimmed: Trimmed?
    /// Tells when playing gets to a pause.
    private var pauseObserver: Any?

    public init(userAgent: String = UserAgent.sonic) {
        self.userAgent = userAgent
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = true

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.isNumeric else { return }
                if let arriving = self.arriving {
                    let isThere = self.place(at: time.seconds) >= arriving.place - 0.25
                    self.arriving = isThere || arriving.patience == 0 ? nil : (arriving.place, arriving.patience - 1)
                }
                self.onEvent?(.time(self.currentPlace(at: time.seconds)))
            }
        }
        player.publisher(for: \.timeControlStatus)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.statusChanged(status) }
            .store(in: &playerObservations)
    }

    public var currentTime: Double {
        let time = player.currentTime()
        return time.isNumeric ? currentPlace(at: time.seconds) : 0
    }

    private func currentPlace(at played: Double) -> Double { arriving?.place ?? place(at: played) }

    /// The place in the episode after `played` seconds of the item.
    private func place(at played: Double) -> Double {
        edits?.place(at: max(0, played)) ?? max(0, played)
    }

    public func load(_ episode: PlayableEpisode, startAt: Double) { load(episode.audioURL, startAt: startAt) }

    func load(_ url: URL, startAt: Double) {
        loadGeneration += 1
        let generation = loadGeneration
        itemObservations.removeAll()
        pendingRate = nil
        loadedURL = url
        stopTrimming()
        edits = nil
        arriving = nil
        boost.startAnotherEpisode()

        let asset = asset(at: url, isExact: url.isFileURL && sound.trimsSilence)
        whole = asset
        wholeTracks = []
        let item = item(asset, tracks: [])
        observe(item, reportsDuration: true)
        player.replaceCurrentItem(with: item)
        Task { [weak self] in
            let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            guard let self, generation == self.loadGeneration else { return }
            self.wholeTracks = tracks
            self.addBoost()
        }
        trimIfWanted()
        Task { [weak self] in
            let chapters = await Self.embeddedChapters(of: asset)
            guard let self, generation == self.loadGeneration, !chapters.isEmpty else { return }
            self.onEvent?(.chapters(chapters))
        }

        guard startAt > 0 else {
            isSeekingToStart = false
            return
        }
        isSeekingToStart = true
        player.seek(to: Self.time(startAt), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.startSeekFinished(generation) }
        }
    }

    public func play(rate: Double) {
        player.defaultRate = Float(rate)
        if isSeekingToStart {
            pendingRate = rate
        } else {
            player.play()
        }
    }

    public func pause() {
        pendingRate = nil
        player.pause()
        takeTrimmed()
    }

    public func seek(to seconds: Double) {
        if trimmed != nil, !isSeekingToStart {
            // It jumps anyway: a good moment for the edited episode to take over.
            takeTrimmed(at: seconds)
            onEvent?(.time(seconds))
            return
        }
        arriving = nil
        player.seek(to: Self.time(edits?.played(at: seconds) ?? seconds), toleranceBefore: .zero, toleranceAfter: .zero)
        { [weak self] finished in
            guard finished else { return }
            Task { @MainActor in
                guard let self else { return }
                self.onEvent?(.time(self.currentTime))
            }
        }
    }

    public func setRate(_ rate: Double) {
        player.defaultRate = Float(rate)
        if player.rate != 0 { player.rate = Float(rate) }
        if pendingRate != nil { pendingRate = rate }
    }

    public func setSound(_ sound: SoundSettings) {
        let was = self.sound
        self.sound = sound
        boost.isEnabled = sound.boostsVoice
        if sound.boostsVoice, !was.boostsVoice { addBoost() }
        if sound.trimsSilence, !was.trimsSilence { trimIfWanted() }
        if !sound.trimsSilence, was.trimsSilence { playWhole() }
    }

    public func setVolume(_ volume: Float) {
        player.volume = min(1, max(0, volume))
    }

    public func unload() {
        loadGeneration += 1
        itemObservations.removeAll()
        isSeekingToStart = false
        pendingRate = nil
        loadedURL = nil
        stopTrimming()
        (whole, wholeTracks, edits) = (nil, [], nil)
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: - Items

    /// The audio at `url`. Cutting it needs exact times (`isExact`), for which some
    /// files have to be read whole, so nothing else asks for them.
    private func asset(at url: URL, isExact: Bool) -> AVURLAsset {
        var options: [String: Any] = [AVURLAssetHTTPUserAgentKey: userAgent]
        if isExact { options[AVURLAssetPreferPreciseDurationAndTimingKey] = true }
        return AVURLAsset(url: url, options: options)
    }

    /// An item that plays `asset`, with voice boost when its sound is known.
    private func item(_ asset: AVAsset, tracks: [AVAssetTrack]) -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        if sound.boostsVoice { item.audioMix = boost.audioMix(for: tracks) }
        return item
    }

    /// Gives the item in the player its voice boost, if it is wanted and not there. It
    /// stays on the item when it is turned off, and then changes nothing.
    private func addBoost() {
        guard sound.boostsVoice, let item = player.currentItem, item.audioMix == nil else { return }
        let asset = item.asset
        if asset === whole {
            item.audioMix = boost.audioMix(for: wholeTracks)
            return
        }
        Task { [weak self] in
            guard let tracks = try? await asset.loadTracks(withMediaType: .audio), let self,
                self.player.currentItem === item, item.audioMix == nil
            else { return }
            item.audioMix = self.boost.audioMix(for: tracks)
        }
    }

    /// Puts `asset`, the same episode, in the player's place: at `place`, playing on if it played.
    private func change(to asset: AVAsset, tracks: [AVAssetTrack], edits: EditList?, at place: Double) {
        let isPlaying = player.rate != 0
        let item = item(asset, tracks: tracks)
        let start = Self.time(edits?.played(at: place) ?? place)
        item.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
        self.edits = edits
        arriving = (place, 4)
        itemObservations.removeAll()
        // An edited item is shorter; the episode is as long as it was. The whole one
        // may have had no time to say how long that is.
        observe(item, reportsDuration: edits == nil)
        if let edits { onEvent?(.duration(edits.length)) }
        player.replaceCurrentItem(with: item)
        if isPlaying { player.play() }
    }

    // MARK: - Trim silence

    /// Whether pauses are left out of what is in the player.
    var isTrimmed: Bool { edits != nil }
    /// What voice boost does now, in dB.
    var boostGain: Double { boost.gainDB }

    /// The edited episode, ready to play.
    private struct Trimmed {
        let asset: AVAsset
        let tracks: [AVAssetTrack]
        let edits: EditList
    }

    /// Starts looking for the pauses, when they are to be shortened and can be: a stream is not all here.
    private func trimIfWanted() {
        guard sound.trimsSilence, trimming == nil, trimmed == nil, edits == nil, let whole, whole.url.isFileURL
        else { return }
        let generation = loadGeneration
        let asset = asset(at: whole.url, isExact: true)
        trimming = Task { [weak self] in
            let trimmed = await Self.trim(asset)
            guard let self, !Task.isCancelled, generation == self.loadGeneration else { return }
            self.trimming = nil
            guard let trimmed else { return }
            self.trimmed = trimmed
            self.awaitPause()
        }
    }

    private nonisolated static func trim(_ asset: AVURLAsset) async -> Trimmed? {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let cuts = PauseFinder.cuts(levels: try await PauseFinder.levels(of: asset))
            let edits = EditList(cuts: cuts, length: try await asset.load(.duration).seconds)
            guard !edits.cuts.isEmpty, let edited = try await PauseFinder.edited(asset, by: edits) else { return nil }
            let tracks = try await edited.loadTracks(withMediaType: .audio)
            SonicLog.player.info(
                "\(edits.cuts.count) pauses to shorten, \(Int(edits.saves)) s in all, found in \(clock.now - start)")
            return Trimmed(asset: edited, tracks: tracks, edits: edits)
        } catch {
            // The whole episode plays on.
            if !Task.isCancelled {
                SonicLog.player.warning("could not look for pauses: \(String(describing: error), privacy: .public)")
            }
            return nil
        }
    }

    /// Lets the edited episode take over: now if nothing plays, else in the next pause it shortens.
    private func awaitPause() {
        guard let trimmed, !isSeekingToStart else { return }
        guard player.rate != 0 else { return takeTrimmed() }
        let pauses = trimmed.edits.cuts.map { NSValue(time: CMTime(value: $0.lowerBound, timescale: 1000)) }
        pauseObserver = player.addBoundaryTimeObserver(forTimes: pauses, queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.takeTrimmed() }
        }
    }

    private func takeTrimmed(at place: Double? = nil) {
        guard let trimmed, !isSeekingToStart else { return }
        let place = place ?? currentTime
        stopTrimming()
        change(to: trimmed.asset, tracks: trimmed.tracks, edits: trimmed.edits, at: place)
    }

    /// Back to the whole episode, in the same place.
    private func playWhole() {
        let wasEdited = edits != nil
        let place = currentTime
        stopTrimming()
        if wasEdited, let whole { change(to: whole, tracks: wholeTracks, edits: nil, at: place) }
    }

    private func stopTrimming() {
        trimming?.cancel()
        trimming = nil
        trimmed = nil
        if let pauseObserver { player.removeTimeObserver(pauseObserver) }
        pauseObserver = nil
    }

    // MARK: - Observing

    private func observe(_ item: AVPlayerItem, reportsDuration: Bool) {
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self, let item, status == .failed else { return }
                self.failed(item.error)
            }
            .store(in: &itemObservations)
        item.publisher(for: \.duration)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] duration in
                guard reportsDuration, duration.isNumeric, duration.seconds > 0 else { return }
                self?.onEvent?(.duration(duration.seconds))
            }
            .store(in: &itemObservations)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.onEvent?(.ended) }
            .store(in: &itemObservations)
        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.failed(notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error)
            }
            .store(in: &itemObservations)
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .paused: onEvent?(.status(playing: false, buffering: false))
        case .waitingToPlayAtSpecifiedRate: onEvent?(.status(playing: true, buffering: true))
        case .playing: onEvent?(.status(playing: true, buffering: false))
        @unknown default: break
        }
    }

    private func startSeekFinished(_ generation: Int) {
        guard generation == loadGeneration, isSeekingToStart else { return }
        isSeekingToStart = false
        onEvent?(.time(currentTime))
        if let rate = pendingRate {
            pendingRate = nil
            player.defaultRate = Float(rate)
            player.play()
        }
        awaitPause()
    }

    private func failed(_ error: (any Error)?) {
        let message = error.map { String(describing: $0) } ?? "unknown error"
        let missing = Self.isGone(loadedURL) || Self.isFileMissing(error)
        if edits != nil, !missing {
            SonicLog.player.error(
                "the trimmed episode does not play, the whole one goes on: \(message, privacy: .public)")
            playWhole()
            return
        }
        onEvent?(.failed(message, isFileMissing: missing))
    }

    /// A local file that is no longer there. AVFoundation does not say so in
    /// its error (a missing file fails as -11800 over an undocumented OSStatus,
    /// -17913, on macOS 27), so the file itself is checked.
    static func isGone(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        return !FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Errors that do name a missing file (a fallback for `isGone`).
    static func isFileMissing(_ error: (any Error)?) -> Bool {
        guard let error = error as NSError? else { return false }
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return [error, underlying].compactMap(\.self).contains { error in
            (error.domain == NSCocoaErrorDomain
                && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(error.code))
                || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
                || (error.domain == NSURLErrorDomain && error.code == NSURLErrorFileDoesNotExist)
        }
    }

    /// The chapters inside an audio file, titled in the language that best
    /// matches the Mac's (else the file's first); empty when it has none.
    nonisolated static func embeddedChapters(of asset: AVAsset) async -> [Chapter] {
        var groups =
            (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages))
            ?? []
        if groups.isEmpty, let locale = try? await asset.load(.availableChapterLocales).first {
            groups =
                (try? await asset.loadChapterMetadataGroups(withTitleLocale: locale, containingItemsWithCommonKeys: []))
                ?? []
        }
        var chapters: [Chapter] = []
        for group in groups {
            let start = group.timeRange.start
            guard start.isNumeric else { continue }
            let titleItem = AVMetadataItem.metadataItems(
                from: group.items, filteredByIdentifier: .commonIdentifierTitle
            )
            .first
            let title = try? await titleItem?.load(.stringValue)
            let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            chapters.append(
                Chapter(
                    startMs: Int64((start.seconds * 1000).rounded()), title: trimmed?.isEmpty == false ? trimmed : nil))
        }
        return Chapters.tidy(chapters)
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: max(0, seconds), preferredTimescale: 600)
    }
}
