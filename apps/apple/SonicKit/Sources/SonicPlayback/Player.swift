import Foundation
import Observation
import SonicLibrary
import SonicModel

/// The Mac's player: what is playing and where, and every control the window,
/// the menu bar, the keyboard and the system's Now Playing reach.
///
/// It is the phone's `PlaybackService` and `PlayerConnection` in one, since a
/// Mac app plays in its own process:
///
/// - **The library decides what plays** (`Library.playable`): a download if
///   its file is there, else the stream; resume at the saved position, at 0
///   once played, and never within the show's intro; the show's own speed, else
///   the last speed chosen.
/// - **A show's outro** ends the episode when playing reaches it
///   (fixtures/show-skips); jumping there plays to the real end.
/// - **Ads** that a digest found are marked, and skipped as chapters are when that is on
///   (fixtures/digests): only in audio as long as the one that was listened to.
/// - **Progress and history** come from `ListeningRecorder`, the phone's
///   rules. Its writes go to the library one after another through
///   `SerialWork`, so they land in the order they were made.
/// - **Continuous play**: when an episode ends, the first playable entry of
///   Up Next starts (`Library.takeNextPlayable`), unless the sleep timer was
///   waiting for that end. Starting an episode takes it out of Up Next.
/// - **A downloaded file that has gone** (removed after playing) is answered
///   by asking the library again, which now gives the stream, and playing on
///   from the same place: the phone's `MissingFileRecovery`.
/// - **Where it plays** is the engine's matter: this Mac's, or a speaker's
///   (`SoundOutputs` chooses). `move(to:)` takes the episode from one to the other.
/// - **Sleep timer**: minutes count down on the wall clock and fade out over
///   the last 10 seconds; the end of the episode stops continuous play.
///
/// Positions are seconds as `Double` here and whole seconds in the library.
@MainActor
@Observable
public final class Player {
    /// The episode in the player, playing or paused; nil when the player is empty.
    public private(set) var episode: PlayableEpisode?
    /// The person wants sound: playing, or waiting for data to play.
    public private(set) var isPlaying = false
    /// Waiting for data.
    public private(set) var isBuffering = false
    /// Where playback is, in seconds.
    public private(set) var position: Double = 0
    /// The episode's length: the feed's until the audio says otherwise.
    public private(set) var duration: Double?
    /// The speed this episode plays at.
    public private(set) var speed: Double
    /// The speeds there are where it plays now: a speaker's end at 2×.
    public private(set) var rates: ClosedRange<Double>
    /// The sleep timer, when one is set.
    public private(set) var sleepTimer: SleepTimer?
    /// Why the last episode could not play, written to be shown; cleared by the next action.
    public private(set) var problem: String?
    /// The episode's chapters: the publisher's file, else those inside the audio, else those
    /// that Sonic made by listening to it.
    public private(set) var chapters: [Chapter] = []
    /// The episode's ads, when somebody listened to audio like the one playing.
    public private(set) var ads: [EpisodeDigest.Ad] = []
    /// The ad that was skipped just now, for as long as there is a way back to it.
    public private(set) var skippedAd: SkippedAd?

    /// An ad that Sonic skipped by itself.
    public struct SkippedAd: Sendable, Equatable {
        /// Where the episode was when it was skipped, in seconds.
        public let from: Double
        /// Where it went on.
        public let to: Double
        /// Grows by one, so that two skips of one ad are two.
        let number: Int
    }

    /// The ad playing.
    public var ad: EpisodeDigest.Ad? {
        let here = Self.milliseconds(position)
        return ads.first { $0.startMs <= here && here < $0.endMs }
    }

    /// The chapter playing, if the episode has chapters.
    public var chapterIndex: Int? {
        Chapters.index(in: chapters, at: Self.milliseconds(position))
    }

    /// Sonic is silent on this Mac. Not kept: opened again, it is heard.
    public private(set) var isMuted = false

    public let settings: PlaybackSettings
    /// Runs when an episode plays to its end (played downloads are removed).
    @ObservationIgnored public var onFinished: (@MainActor (EpisodeRef) -> Void)?

    /// How often progress is saved while playing (the phone's rule).
    public static let saveInterval: Double = 15

    @ObservationIgnored private let library: Library
    /// What the sleep timer leaves of the volume.
    @ObservationIgnored private var fade: Float = 1
    /// Where it plays now.
    @ObservationIgnored private(set) var engine: any PlayerEngine
    @ObservationIgnored private let clock: any ChangeClock
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let work = SerialWork()
    @ObservationIgnored private var recorder = ListeningRecorder()
    /// Sound is coming out (as the recorder last heard).
    @ObservationIgnored private var isAudible = false
    /// The episode played to its end and nothing replaced it.
    @ObservationIgnored private var hasEnded = false
    /// When progress was last saved while playing.
    @ObservationIgnored private var lastSaveAt: Instant?
    /// The chapters that the show's rules skip (fixtures/chapter-skips).
    @ObservationIgnored private var skips = ChapterSkips.none
    /// The publisher's chapters, or those inside the audio.
    @ObservationIgnored private var publishers: [Chapter] = []
    /// What Sonic made of the episode, and the length of the audio playing: its times are
    /// places in this audio only if the lengths agree.
    @ObservationIgnored private var digest: EpisodeDigest?
    @ObservationIgnored private var audioMs: Int64?
    @ObservationIgnored private var skippedAds = 0
    /// Where the person last asked to be, in milliseconds: a chapter to skip that
    /// holds it is kept. Nil while the episode goes its own way.
    @ObservationIgnored private var askedMs: Int64?
    /// Counts the starts asked for, so a slow lookup never overrides a newer choice.
    @ObservationIgnored private var generation = 0
    /// Where an end-of-chapter sleep timer stops, in seconds: fixed when it is
    /// set and after a seek, so reaching the next chapter does not move it.
    @ObservationIgnored private var sleepChapterEnd: Double?
    /// Background steps still running (continuous play, stream recovery,
    /// chapters), so tests can wait for them.
    @ObservationIgnored private var background: [UUID: Task<Void, Never>] = [:]

    private enum Key {
        static let lastEpisode = "playback.lastEpisode"
    }

    public init(
        library: Library, engine: any PlayerEngine, settings: PlaybackSettings,
        clock: any ChangeClock = SystemClock(), defaults: UserDefaults = .standard
    ) {
        self.library = library
        self.engine = engine
        self.settings = settings
        self.clock = clock
        self.defaults = defaults
        speed = settings.speed
        rates = engine.rates
        listen(to: engine)
    }

    private func listen(to engine: any PlayerEngine) {
        engine.setSound(settings.sound)
        fadeVolume(to: 1)
        engine.onEvent = { [weak self] event in self?.handle(event) }
    }

    // MARK: - Choosing what plays

    /// Plays `ref`: from `startAt` when given (a timestamp in the show notes),
    /// else where it stopped. The episode already in the player just plays on
    /// (moving to `startAt` if given).
    public func play(_ ref: EpisodeRef, startAt: Double? = nil) async {
        problem = nil
        if let current = episode, current.ref == ref {
            if let startAt { seek(to: startAt) }
            resume()
            return
        }
        generation += 1
        let asked = generation
        // It may be the episode left just now, whose place is still on its way to the library.
        await work.flush()
        guard let playable = await playable(ref) else {
            guard asked == generation else { return }
            problem = "This episode has no audio to play."
            SonicLog.player.warning("nothing to play for \(ref.description, privacy: .public)")
            return
        }
        guard asked == generation else { return }
        start(playable, at: startAt, autoplay: true)
    }

    /// Plays the first of `refs` and puts the rest at the front of Up Next, in
    /// order, ahead of what was already queued: how a playlist plays through.
    /// Nothing is queued when the first cannot play, or when something else was
    /// chosen meanwhile.
    public func play(through refs: [EpisodeRef]) async {
        guard let first = refs.first else { return }
        await play(first)
        guard episode?.ref == first, problem == nil else { return }
        let rest = Array(refs.dropFirst())
        let library = library
        work.enqueue {
            do {
                try await library.playNext(rest)
            } catch {
                SonicLog.player.error("could not queue a playlist: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Puts the episode played last back in the player, paused, as Sonic opens.
    public func restore() async {
        guard episode == nil, let ref = lastEpisodeRef() else { return }
        generation += 1
        let asked = generation
        guard let playable = await playable(ref), asked == generation, episode == nil else { return }
        start(playable, at: nil, autoplay: false)
    }

    /// Moves a paused episode to where the library now says it is: sync brought
    /// the place another device left it at (0 when it was finished there). An
    /// episode playing here is left alone; its own next save is the newest.
    public func catchUpWithLibrary() async {
        guard let current = episode, !isPlaying else { return }
        let asked = generation
        await work.flush()  // this player's own saves first
        guard let fresh = await playable(current.ref), asked == generation, !isPlaying else { return }
        // At its end here, the episode already starts over from 0. A place within the
        // intro is as good as its end, on either side.
        let here = fresh.trim.start(
            leftAtSec: hasEnded ? 0 : ListeningRecorder.wholeSeconds(position), durationSec: fresh.durationSec)
        guard fresh.startAtSec != here else { return }
        hasEnded = false
        position = Double(fresh.startAtSec)
        // Straight to the engine, not `seek(to:)`: moving there is no change of ours to record.
        engine.seek(to: position)
        askedMs = nil
        if sleepTimer?.setting == .endOfChapter { sleepChapterEnd = currentChapterEnd() }
        SonicLog.player.info("moved \(current.ref.description, privacy: .public) to \(fresh.startAtSec) s (synced)")
    }

    /// Takes up the settings of the episode's show as the library now has them:
    /// changed here, or brought by sync. The speed changes at once, the skips
    /// from here on.
    public func followShowSettings() async {
        guard let current = episode else { return }
        let asked = generation
        await work.flush()  // a speed just chosen here is the newest
        guard let fresh = await playable(current.ref), asked == generation, episode?.ref == current.ref
        else { return }
        episode?.trim = fresh.trim
        episode?.skipChapters = fresh.skipChapters
        planSkips()
        episode?.playbackSpeed = fresh.playbackSpeed
        let wanted = speedHere(for: fresh)
        guard wanted != speed else { return }
        speed = wanted
        engine.setRate(wanted)
    }

    /// Plays the first playable episode of Up Next now, leaving the current one.
    public func playNextInUpNext() async {
        generation += 1
        let asked = generation
        await work.flush()
        guard let next = await takeNextPlayable(), asked == generation else { return }
        start(next, at: nil, autoplay: true)
    }

    /// `ref` for the engine there is once it has been looked up: that can change meanwhile.
    private func playable(_ ref: EpisodeRef) async -> PlayableEpisode? {
        while true {
            let asked = engine
            let found = await library.playable(ref, forSpeaker: !asked.playsFiles)
            if asked === engine { return found }
        }
    }

    private func takeNextPlayable() async -> PlayableEpisode? {
        let asked = engine
        guard let next = await library.takeNextPlayable(forSpeaker: !asked.playsFiles) else { return nil }
        return asked === engine ? next : await playable(next.ref)
    }

    // MARK: - Where it plays

    /// Takes the episode over to `next`, where it goes on from the same place: playing,
    /// if it was and `goesOn`. The engine before is left empty.
    func move(to next: any PlayerEngine, goesOn: Bool) async {
        guard next !== engine else { return }
        // Looked up before anything stops. Another episode may start meanwhile.
        var ref: EpisodeRef?
        var found: PlayableEpisode?
        repeat {
            ref = episode?.ref
            if let ref { found = await library.playable(ref, forSpeaker: !next.playsFiles) }
        } while ref != episode?.ref

        let place = hasEnded ? position : engine.currentTime
        let plays = goesOn && isPlaying
        leaveCurrent()
        change(to: next)
        guard let ref else { return }
        (isPlaying, isBuffering) = (false, false)
        recorder.started(ref)
        guard let found else {
            problem = "This episode is only on this Mac, so a speaker cannot play it."
            return
        }
        SonicLog.player.info(
            "\(ref.description, privacy: .public) goes on \(next.playsFiles ? "here" : "on a speaker", privacy: .public)"
        )
        episode = found
        position = place
        speed = speedHere(for: found)
        next.load(found, startAt: place)
        if plays {
            next.play(rate: speed)
            isPlaying = true
        }
    }

    /// Puts an episode in the player that is playing on `next` already, and leaves it as
    /// it is there. False when the library knows nothing of it.
    func takeOver(_ playing: SpeakerMediaPlaying, on next: SpeakerEngine) async -> Bool {
        guard let found = await library.playable(playing.ref, forSpeaker: true) else { return false }
        generation += 1
        leaveCurrent()
        change(to: next)
        show(found, at: playing.status.position)
        // It is where the listener has it, even inside a chapter that the show skips.
        askedMs = Self.milliseconds(position)
        speed = min(rates.upperBound, max(rates.lowerBound, playing.rate))
        duration = playing.status.duration ?? duration
        audioMs = playing.status.duration.map(Self.milliseconds)
        SonicLog.player.info("took over \(found.ref.description, privacy: .public) on a speaker")
        await next.adopt(playing, found)
        return true
    }

    private func change(to next: any PlayerEngine) {
        engine.onEvent = nil
        engine.unload()
        engine = next
        rates = next.rates
        listen(to: next)
    }

    /// The speed for `episode`, as far as it can be had where it plays.
    private func speedHere(for episode: PlayableEpisode) -> Double {
        let wanted = episode.playbackSpeed.map(Speed.clamped) ?? settings.speed
        return min(rates.upperBound, max(rates.lowerBound, wanted))
    }

    /// Empties the player, saving where the episode was.
    public func close() {
        generation += 1
        leaveCurrent()
        engine.unload()
        episode = nil
        isPlaying = false
        isBuffering = false
        position = 0
        duration = nil
        sleepTimer = nil
        defaults.removeObject(forKey: Key.lastEpisode)
    }

    // MARK: - Controls

    /// Play or pause, as the space bar and the media key do.
    public func playOrPause() {
        if isPlaying { pause() } else { resume() }
    }

    public func pause() {
        guard episode != nil else { return }
        engine.pause()
        isPlaying = false
        isBuffering = false
    }

    public func resume() {
        guard episode != nil else { return }
        problem = nil
        if let timer = sleepTimer, let left = timer.remaining(now: clock.now()), left <= 0 {
            setSleep(nil)  // it ran out while paused
        }
        if hasEnded { move(to: Double(episode.map(introEnd) ?? 0)) }
        leaveSkippedChapter()
        fadeVolume(to: 1)
        engine.play(rate: speed)
        isPlaying = true
    }

    public func skipForward() {
        seek(to: engine.currentTime + Double(settings.skipForwardSec))
    }

    public func skipBack() {
        seek(to: engine.currentTime - Double(settings.skipBackSec))
    }

    /// Moves to `seconds` (kept within the episode) and saves the place at once.
    public func seek(to seconds: Double) {
        move(to: seconds)
        askedMs = Self.milliseconds(position)
    }

    /// The same, without it being the person's wish: playing may move on from there.
    private func move(to seconds: Double) {
        guard episode != nil else { return }
        askedMs = nil
        var target = max(0, seconds)
        if let duration { target = min(target, duration) }
        hasEnded = false
        skippedAd = nil
        engine.seek(to: target)
        position = target
        apply(recorder.seeked(position: target, duration: duration))
        if sleepTimer?.setting == .endOfChapter { sleepChapterEnd = currentChapterEnd() }
    }

    /// Moves to the next chapter's start; nothing in the last chapter.
    public func nextChapter() {
        guard let next = Chapters.nextStart(in: chapters, after: Self.milliseconds(engine.currentTime)) else { return }
        seek(to: Double(next) / 1000)
    }

    /// Moves to this chapter's start, or the one before within 3 seconds of it.
    public func previousChapter() {
        guard !chapters.isEmpty else { return }
        seek(to: Double(Chapters.previousStart(in: chapters, from: Self.milliseconds(engine.currentTime))) / 1000)
    }

    /// Goes on after the ad playing.
    public func skipAd() {
        guard let ad else { return }
        let end = Double(ad.endMs) / 1000
        if let duration, end >= duration - 1 {
            engine.pause()
            ended()
        } else {
            move(to: end)
        }
    }

    /// Back to the ad that was skipped just now, which then plays to its end.
    public func unskipAd() {
        guard let skipped = skippedAd else { return }
        seek(to: skipped.from)
    }

    /// Turns skipping ads on or off: for this episode at once, and for every other.
    public func setSkipsAds(_ value: Bool) {
        guard value != settings.skipsAds else { return }
        settings.setSkipsAds(value)
        planSkips()
    }

    /// Changes the speed (0.5× to 3×, or 2× on a speaker, in steps of 0.1). A show with a speed of
    /// its own keeps the change to itself; otherwise it is remembered for the
    /// next episode too, unless that show has its own.
    public func setSpeed(_ value: Double) {
        speed = min(rates.upperBound, Speed.clamped(value))
        engine.setRate(speed)
        guard let current = episode, current.playbackSpeed != nil else {
            settings.setSpeed(speed)
            return
        }
        episode?.playbackSpeed = speed
        let (library, speed) = (library, speed)
        work.enqueue {
            do {
                try await library.setOwnSpeed(of: current.ref.showID, speed)
            } catch {
                SonicLog.player.error("could not save a show's speed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Turns trim silence or voice boost on or off: for this episode at once, and for every other.
    public func setSound(_ sound: SoundSettings) {
        guard sound != settings.sound else { return }
        settings.setSound(sound)
        engine.setSound(sound)
    }

    /// Sets the volume on this Mac, from 0 to 1, for every episode. It is heard again if it was muted.
    public func setVolume(_ value: Double) {
        guard value.isFinite else { return }
        isMuted = false
        settings.setVolume(min(1, max(0, value)))
        applyVolume()
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        applyVolume()
    }

    private func fadeVolume(to part: Float) {
        fade = part
        applyVolume()
    }

    /// The sleep timer's fade takes its part of what was chosen. The square makes the
    /// middle of the slider sound about half as loud: ears hear ratios, not amplitudes.
    private func applyVolume() {
        let chosen = isMuted ? 0 : settings.volume
        engine.setVolume(Float(chosen * chosen) * fade)
    }

    /// Sets the sleep timer, or turns it off with nil.
    public func setSleep(_ setting: SleepSetting?) {
        sleepTimer = setting.map { SleepTimer($0, now: clock.now()) }
        sleepChapterEnd = setting == .endOfChapter ? currentChapterEnd() : nil
        fadeVolume(to: 1)
    }

    /// Goes quiet, saves where the episode is and waits for every write: before
    /// quitting, which may take a few seconds more while the last changes sync.
    /// A speaker plays on without Sonic.
    public func prepareToQuit() async {
        if let episode {
            leaveCurrent()
            if engine.playsFiles { pause() }
            recorder.started(episode.ref)  // still the player's, if quitting is cancelled
        }
        await work.flush()
    }

    /// Waits for the background steps and every library write made so far (tests).
    func flush() async {
        while let (id, task) = background.first {
            await task.value
            background[id] = nil
        }
        await work.flush()
    }

    /// Runs `body` on the main actor after the current call returns, keeping
    /// hold of it until it is done.
    private func inBackground(_ body: @escaping @MainActor () async -> Void) {
        let id = UUID()
        background[id] = Task {
            await body()
            background[id] = nil
        }
    }

    // MARK: - Starting an episode

    private func start(_ playable: PlayableEpisode, at startAt: Double?, autoplay: Bool) {
        leaveCurrent()
        let asked = startAt
        let startAt = max(0, startAt ?? Double(playable.startAtSec))
        show(playable, at: startAt)
        askedMs = asked.map(Self.milliseconds)
        fadeVolume(to: 1)
        engine.load(playable, startAt: startAt)
        SonicLog.player.info(
            "loaded \(playable.ref.description, privacy: .public) at \(Int(startAt)) s\(playable.isDownloaded ? " (downloaded)" : "", privacy: .public)"
        )
        if autoplay {
            let ref = playable.ref
            let library = library
            work.enqueue { try? await library.removeFromUpNext(ref) }
            engine.play(rate: speed)
            isPlaying = true
        } else {
            isPlaying = false
        }
    }

    /// Makes `playable` the episode in the player, at `startAt`.
    private func show(_ playable: PlayableEpisode, at startAt: Double) {
        episode = playable
        hasEnded = false
        isAudible = false
        (isPlaying, isBuffering) = (false, false)
        problem = nil
        lastSaveAt = nil
        position = startAt
        duration = playable.durationSec.map(Double.init)
        speed = speedHere(for: playable)
        recorder.started(playable.ref)
        remember(playable.ref)
        askedMs = nil
        (publishers, digest, audioMs, skippedAd) = ([], nil, nil, nil)
        useDigest()
        if sleepTimer?.setting == .endOfChapter { setSleep(nil) }
        loadChapters(of: playable)
        inBackground { await self.followDigest() }
    }

    /// Records the end of the current episode's time in the player.
    private func leaveCurrent() {
        guard episode != nil else { return }
        apply(recorder.leaving(position: engine.currentTime, duration: duration, now: clock.now()))
        isAudible = false
    }

    // MARK: - What the engine says

    private func handle(_ event: EngineEvent) {
        guard episode != nil else { return }
        switch event {
        case .status(let playing, let buffering):
            isPlaying = playing
            isBuffering = buffering
            audibleChanged(playing && !buffering)
        case .duration(let seconds):
            duration = seconds
            audioMs = Self.milliseconds(seconds)
            useDigest()
        case .time(let seconds):
            guard !hasEnded else { return }
            let before = position  // where it was, or where a seek put it
            position = seconds
            // The way back is of use to somebody who heard it go.
            if let skipped = skippedAd, seconds > skipped.to + 10 { skippedAd = nil }
            if isPlaying, let outro = outroStart, before < outro, seconds >= outro {
                SonicLog.player.info("skipping the outro")
                engine.pause()
                ended()
                return
            }
            if isAudible, let last = lastSaveAt, elapsed(since: last) >= Self.saveInterval {
                lastSaveAt = clock.now()
                apply(recorder.tick(position: seconds, duration: duration))
            }
            // First: "end of chapter" stops at a chapter to skip, rather than after it.
            checkSleep()
            if isPlaying { leaveSkippedChapter(comingFrom: before) }
        case .ended:
            ended()
        case .endedUnheard:
            ended(goesOn: false)
        case .failed(let message, let isFileMissing):
            failed(message, isFileMissing: isFileMissing)
        case .chapters(let found):
            embeddedChaptersFound(found)
        }
    }

    /// The chapters or the show's rules are other ones.
    private func planSkips() {
        skips = episode.map { ChapterSkips(rules: $0.skipChapters, chapters: chapters) } ?? .none
        if settings.skipsAds, let audioMs { skips = skips.adding(ads: ads, durationMs: audioMs) }
        if isPlaying, !hasEnded { leaveSkippedChapter() }
    }

    /// Goes on after the chapter to skip that playing is in, unless it was asked for.
    /// Playing on into one that goes on to the end, or into the outro, ends the
    /// episode; `before` is where it was just now, and nil when it starts in there.
    private func leaveSkippedChapter(comingFrom before: Double? = nil) {
        let here = Self.milliseconds(position)
        guard let range = skips.range(at: here), askedMs.map(range.contains) != true else { return }
        if let end = range.endMs.map({ Double($0) / 1000 }), outroStart.map({ end < $0 }) ?? true {
            SonicLog.player.info("skipping to \(Int(end)) s")
            let isAd = settings.skipsAds && ads.contains { range.contains($0.startMs) }
            let from = position
            move(to: end)
            if isAd {
                skippedAds += 1
                skippedAd = SkippedAd(from: from, to: end, number: skippedAds)
            }
        } else if let before, Self.milliseconds(before) < range.startMs {
            SonicLog.player.info("skipping the last chapters")
            engine.pause()
            ended()
        } else {
            // Left in here and opened again: it plays on, as nothing comes after it.
            askedMs = here
        }
    }

    /// Where the episode's intro ends, with the length as the player knows it.
    private func introEnd(_ episode: PlayableEpisode) -> Int64 {
        episode.trim.introEnd(durationSec: duration.map(ListeningRecorder.wholeSeconds))
    }

    /// Where the show's outro begins, in seconds; nil without one.
    private var outroStart: Double? {
        episode?.trim.outroStart(durationSec: duration.map(ListeningRecorder.wholeSeconds)).map(Double.init)
    }

    private func audibleChanged(_ audible: Bool) {
        guard audible != isAudible else { return }
        isAudible = audible
        if audible { lastSaveAt = clock.now() }
        // The stop at the very end belongs to the end, which records it.
        if !audible, let duration, engine.currentTime >= duration - 1 { return }
        apply(recorder.playingChanged(audible, position: engine.currentTime, duration: duration, now: clock.now()))
    }

    private func ended(goesOn: Bool = true) {
        guard !hasEnded, let episode else { return }
        hasEnded = true
        isAudible = false
        isPlaying = false
        isBuffering = false
        if let duration { position = duration }
        apply(recorder.ended(duration: duration, now: clock.now()))
        SonicLog.player.info("finished \(episode.ref.description, privacy: .public)")
        if let onFinished {
            let ref = episode.ref
            inBackground { [self] in
                await work.flush()  // the played mark first
                onFinished(ref)
            }
        }

        if sleepTimer?.setting == .endOfEpisode || sleepTimer?.setting == .endOfChapter {
            setSleep(nil)
            return
        }
        guard goesOn else { return }
        generation += 1
        let asked = generation
        inBackground { [self] in
            await work.flush()
            guard let next = await takeNextPlayable(), asked == generation else { return }
            start(next, at: nil, autoplay: true)
        }
    }

    private func failed(_ message: String, isFileMissing: Bool) {
        guard let episode else { return }
        SonicLog.player.error(
            "playback of \(episode.ref.description, privacy: .public) failed: \(message, privacy: .public)")
        if isFileMissing && episode.isDownloaded {
            recoverStream(episode, at: position, playing: isPlaying)
            return
        }
        apply(recorder.playingChanged(false, position: position, duration: duration, now: clock.now()))
        isAudible = false
        isPlaying = false
        isBuffering = false
        problem =
            engine.playsFiles
            ? "This episode could not be played. Check your connection and try again."
            : "The speaker could not play this episode."
    }

    /// The downloaded file is gone: ask the library again (it now gives the
    /// stream) and go on from the same place.
    private func recoverStream(_ lost: PlayableEpisode, at seconds: Double, playing: Bool) {
        generation += 1
        let asked = generation
        inBackground { [self] in
            guard let again = await playable(lost.ref), !again.isDownloaded, asked == generation,
                episode?.ref == lost.ref
            else {
                problem = "This episode's download is gone, and it could not be streamed."
                isPlaying = false
                return
            }
            SonicLog.player.warning("the download of \(lost.ref.description, privacy: .public) is gone; streaming it")
            episode = again
            engine.load(again, startAt: seconds)
            if playing { engine.play(rate: speed) }
        }
    }

    private func checkSleep() {
        guard let timer = sleepTimer else { return }
        let left: Double
        switch timer.setting {
        case .minutes:
            guard let remaining = timer.remaining(now: clock.now()) else { return }
            left = remaining
        case .endOfChapter:
            // The last chapter ends with the episode, which `ended` handles.
            guard let end = sleepChapterEnd, duration.map({ end < $0 - 1 }) ?? true else { return }
            left = (end - position) / max(speed, 0.5)
        case .endOfEpisode:
            return
        }
        if left <= 0 {
            SonicLog.player.info("sleep timer ran out")
            pause()
            setSleep(nil)
        } else {
            fadeVolume(to: SleepTimer.volume(secondsLeft: left))
        }
    }

    // MARK: - Chapters

    /// Shows the cached chapters at once, then reads the publisher's chapters
    /// file if it has not been read (the library fetches it once and caches it).
    private func loadChapters(of playable: PlayableEpisode) {
        let ref = playable.ref
        let address = playable.chaptersURL
        inBackground {
            let cached = await self.library.chapters(of: ref)
            if self.episode?.ref == ref { self.use(cached) }
            let ensured = await self.library.ensureChapters(of: ref, from: address)
            if self.episode?.ref == ref { self.use(ensured) }
        }
    }

    /// Chapters inside the audio file: kept unless the publisher's file gave some.
    private func embeddedChaptersFound(_ found: [Chapter]) {
        guard let ref = episode?.ref else { return }
        inBackground {
            await self.library.saveEmbeddedChapters(found, of: ref)
            let known = await self.library.chapters(of: ref)
            if self.episode?.ref == ref { self.use(known) }
        }
    }

    private func use(_ found: [Chapter]) {
        guard !found.isEmpty, found != publishers else { return }
        publishers = found
        useDigest()
    }

    /// Takes up what Sonic made of the episode, as the library has it now: it was made just
    /// now, or came with a sync.
    public func followDigest() async {
        guard let ref = episode?.ref else { return }
        let found = await library.digest(of: ref)
        guard episode?.ref == ref, found != digest else { return }
        digest = found
        useDigest()
    }

    /// Its ads and chapters count once the audio is known to be as long as what was heard.
    private func useDigest() {
        let here = digest.flatMap { $0.fits(durationMs: audioMs) ? $0 : nil }
        let nextAds = here?.ads ?? []
        let nextChapters = publishers.isEmpty ? here?.chapters ?? [] : publishers
        guard nextAds != ads || nextChapters != chapters else { return }
        ads = nextAds
        chapters = nextChapters
        planSkips()
    }

    /// Where the chapter playing ends, in seconds; nil without chapters.
    private func currentChapterEnd() -> Double? {
        guard let index = Chapters.index(in: chapters, at: Self.milliseconds(engine.currentTime)) else { return nil }
        let durationMs = duration.map(Self.milliseconds)
        return Chapters.end(of: index, in: chapters, durationMs: durationMs).map { Double($0) / 1000 }
    }

    static func milliseconds(_ seconds: Double) -> Int64 {
        seconds.isFinite ? Int64((seconds * 1000).rounded()) : 0
    }

    // MARK: - Writing

    /// Hands the recorder's writes to the library, in order.
    private func apply(_ effects: [ListeningEffect]) {
        guard !effects.isEmpty else { return }
        let library = library
        work.enqueue {
            for effect in effects {
                do {
                    switch effect {
                    case .saveProgress(let ref, let position, let duration, let played):
                        try await library.saveProgress(
                            ref, positionSec: position, durationSec: duration, played: played)
                    case .recordListening(let ref, let startedAt, let listened, let completed):
                        try await library.recordListening(
                            ref, startedAt: startedAt, listenedSec: listened, completed: completed)
                    }
                } catch {
                    SonicLog.player.error("could not save listening: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    private func elapsed(since instant: Instant) -> Double {
        Double(clock.now().millisecondsSinceEpoch - instant.millisecondsSinceEpoch) / 1000
    }

    // MARK: - The episode played last

    private func remember(_ ref: EpisodeRef) {
        defaults.set([ref.showID, ref.guid], forKey: Key.lastEpisode)
    }

    private func lastEpisodeRef() -> EpisodeRef? {
        guard let parts = defaults.stringArray(forKey: Key.lastEpisode), parts.count == 2 else { return nil }
        return EpisodeRef(showID: parts[0], guid: parts[1])
    }
}
