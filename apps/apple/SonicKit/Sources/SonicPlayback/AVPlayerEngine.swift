import AVFoundation
import Combine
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

    public init(userAgent: String = UserAgent.sonic) {
        self.userAgent = userAgent
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = true

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.isNumeric else { return }
                self.onEvent?(.time(time.seconds))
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
        return time.isNumeric ? max(0, time.seconds) : 0
    }

    public func load(_ url: URL, startAt: Double) {
        loadGeneration += 1
        let generation = loadGeneration
        itemObservations.removeAll()
        pendingRate = nil
        loadedURL = url

        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: userAgent])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        observe(item)
        player.replaceCurrentItem(with: item)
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
    }

    public func seek(to seconds: Double) {
        player.seek(to: Self.time(seconds), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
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

    public func setVolume(_ volume: Float) {
        player.volume = min(1, max(0, volume))
    }

    public func unload() {
        loadGeneration += 1
        itemObservations.removeAll()
        isSeekingToStart = false
        pendingRate = nil
        loadedURL = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: - Observing

    private func observe(_ item: AVPlayerItem) {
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
                guard duration.isNumeric, duration.seconds > 0 else { return }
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
    }

    private func failed(_ error: (any Error)?) {
        let message = error.map { String(describing: $0) } ?? "unknown error"
        let missing = Self.isGone(loadedURL) || Self.isFileMissing(error)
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
