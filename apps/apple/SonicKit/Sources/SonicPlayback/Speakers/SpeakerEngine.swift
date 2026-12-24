import Foundation
import SonicLibrary
import SonicModel

/// Plays episodes on a `Speaker`: the phone's `SpeakerPlayer`, with its rules, as an
/// engine for the Mac's player.
///
/// - **Nothing goes to the speaker before there is something to hear.** Choosing one
///   while an episode is paused leaves alone what the speaker is playing.
/// - **The speaker has the last word**: it can be paused, moved or stopped by voice, by
///   a touch, or from another device.
/// - **It is given an episode once more when it gives up**, which a real one did with an
///   episode that is fine; twice at about the same place is a failure.
/// - Trim silence, voice boost and the sleep timer's fade are not to be had there.
@MainActor
final class SpeakerEngine: PlayerEngine {
    private enum Stage {
        /// The speaker does not have the episode, or let go of it; Play brings it there.
        case waiting
        /// On its way to the speaker.
        case loading
        /// The speaker has the episode, and its status counts.
        case loaded
        case ended
    }

    var onEvent: (@MainActor (EngineEvent) -> Void)?
    /// The speaker is no longer ours to play on: `taken` or `lost`.
    var onGone: (@MainActor (SpeakerStatus.Phase) -> Void)?
    /// After everything the speaker says; its volume may have changed.
    var onSpeakerChange: (@MainActor () -> Void)?

    let playsFiles = false
    let rates = 0.5...2.0
    let speaker: any Speaker

    private var stage = Stage.waiting
    private var media: SpeakerMedia?
    private var wantsToPlay = false
    private var rate = 1.0
    /// Where the episode is while the speaker does not say.
    private var place = 0.0
    /// Where the speaker last gave up and was given the episode once more.
    private var gaveUpAt: Double?
    /// Playing this much further, it was not the same trouble again.
    private static let getsOn = 10.0
    /// Counts the loads, so an answer to an older one is known as such.
    private var loads = 0
    private var isGone = false
    /// What was told last, so that only changes are.
    private var told: (playing: Bool, buffering: Bool)?
    private var toldDuration: Double?
    private var ticking: Task<Void, Never>?

    init(_ speaker: any Speaker) {
        self.speaker = speaker
        speaker.onChange = { [weak self] in
            self?.follow()
            self?.onSpeakerChange?()
        }
    }

    // MARK: - What the player asks

    func load(_ episode: PlayableEpisode, startAt: Double) {
        if stage == .loaded, wantsToPlay { speaker.pause() }
        loads += 1  // an answer to the last load is about another episode
        media = SpeakerMedia(episode)
        place = startAt
        stage = .waiting
        wantsToPlay = false
        gaveUpAt = nil
        toldDuration = nil
        tell()
    }

    func play(rate: Double) {
        wantsToPlay = true
        let isFaster = rate != self.rate
        self.rate = rate
        switch stage {
        case .waiting, .ended: send()
        case .loading: break  // passed on once it is there
        case .loaded:
            if isFaster { speaker.setRate(rate) }
            speaker.play()
        }
        tell()
    }

    func pause() {
        wantsToPlay = false
        if stage == .loaded { speaker.pause() }
        tell()
    }

    func seek(to seconds: Double) {
        place = seconds
        switch stage {
        case .loaded: speaker.seek(to: seconds)
        // The speaker forgets an episode it has finished.
        case .ended: stage = .waiting
        case .waiting, .loading: break
        }
    }

    func setRate(_ rate: Double) {
        guard rate != self.rate else { return }
        self.rate = rate
        if stage == .loaded { speaker.setRate(rate) }
    }

    func setSound(_ sound: SoundSettings) {}
    func setVolume(_ volume: Float) {}

    func unload() {
        if stage == .loaded, wantsToPlay { speaker.pause() }
        loads += 1
        media = nil
        stage = .waiting
        wantsToPlay = false
        tell()
    }

    var currentTime: Double { stage == .loaded ? speaker.status.position : place }

    /// Goes on with what the speaker is playing already, and makes it ours.
    func adopt(_ playing: SpeakerMediaPlaying, _ episode: PlayableEpisode) async {
        media = SpeakerMedia(episode)
        place = playing.status.position
        rate = playing.rate
        wantsToPlay = playing.status.phase != .paused
        stage = .loading
        loads += 1
        let load = loads
        await speaker.takeOver()
        guard load == loads, stage == .loading else { return }
        stage = .loaded
        follow()
    }

    // MARK: - What the speaker says

    /// Hands the episode to the speaker, at the place and speed it should have.
    private func send() {
        guard let media else {
            wantsToPlay = false
            onEvent?(.failed("nothing to play", isFileMissing: false))
            return
        }
        stage = .loading
        loads += 1
        let load = loads
        let (startAt, plays, atRate) = (place, wantsToPlay, rate)
        Task { [weak self, speaker] in
            await speaker.load(media, startAt: startAt, play: plays, rate: atRate)
            guard let self, load == self.loads, self.stage == .loading else { return }
            self.loaded(startAt, plays, atRate)
        }
    }

    /// The speaker has answered; wishes that came while it loaded are passed on.
    private func loaded(_ startAt: Double, _ plays: Bool, _ atRate: Double) {
        switch speaker.status.phase {
        case .failed, .idle: fail()
        default:
            // Noted first: with each command the speaker may speak up about the ones before.
            let (toPlace, toRate, toPlay) = (place, rate, wantsToPlay)
            stage = .loaded
            if toPlace != startAt { speaker.seek(to: toPlace) }
            if toRate != atRate { speaker.setRate(toRate) }
            if toPlay != plays { toPlay ? speaker.play() : speaker.pause() }
            follow()
        }
    }

    /// Takes over what the speaker says.
    private func follow() {
        guard !isGone else { return }
        let status = speaker.status
        if status.phase == .taken || status.phase == .lost {
            isGone = true
            if stage == .loaded { place = status.position }
            stage = .waiting
            // The player saves the place, then what looks after the speakers lets this one go.
            wantsToPlay = false
            tell()
            onGone?(status.phase)
            return
        }
        guard stage == .loaded else { return }
        place = status.position
        switch status.phase {
        case .playing: wantsToPlay = true
        case .paused: wantsToPlay = false
        case .buffering: break  // still what it was asked to be
        case .ended, .endedUnheard:
            stage = .ended
            place = status.duration ?? place
            wantsToPlay = false
            stopTicking()
            told = (false, false)
            onEvent?(status.phase == .ended ? .ended : .endedUnheard)
            return
        case .failed:
            if let gaveUpAt, place - gaveUpAt <= Self.getsOn {
                fail()
            } else {
                SonicLog.cast.warning("the speaker gave up at \(Int(self.place)) s; it gets the episode once more")
                gaveUpAt = place
                send()
                tell()
            }
            return
        case .idle:
            SonicLog.cast.info("stopped on the speaker")
            stage = .waiting
            wantsToPlay = false
        case .taken, .lost: break
        }
        if let duration = status.duration, duration != toldDuration {
            toldDuration = duration
            onEvent?(.duration(duration))
        }
        tell()
    }

    private func fail() {
        stage = .waiting
        wantsToPlay = false
        stopTicking()
        told = (false, false)
        onEvent?(.failed("the speaker could not play it", isFileMissing: false))
    }

    private func tell() {
        let isWaiting = stage != .loaded || speaker.status.phase == .buffering
        let now = (playing: wantsToPlay, buffering: wantsToPlay && isWaiting)
        if told.map({ $0 != now }) ?? true {
            told = now
            onEvent?(.status(playing: now.playing, buffering: now.buffering))
        }
        if now.playing, !now.buffering { startTicking() } else { stopTicking() }
        if stage == .loaded { onEvent?(.time(currentTime)) }
    }

    /// The speaker says nothing while it plays on, so its place is looked at twice a
    /// second, as `AVPlayer` reports it: the skips and the sleep timer go by that.
    private func startTicking() {
        guard ticking == nil else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled, self.stage == .loaded else { return }
                self.onEvent?(.time(self.currentTime))
            }
        }
    }

    private func stopTicking() {
        ticking?.cancel()
        ticking = nil
    }
}
