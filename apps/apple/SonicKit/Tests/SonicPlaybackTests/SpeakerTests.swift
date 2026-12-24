import Foundation
import SonicLibrary
import SonicModel
import SwiftData
import Testing

@testable import SonicPlayback

/// A speaker that plays nothing: it does what it is told at once, unless a test holds
/// the loading back, and the test speaks for it.
@MainActor
final class FakeSpeaker: Speaker {
    enum Call: Equatable {
        case load(String, at: Double, plays: Bool, rate: Double)
        case play, pause, takeOver, rest, wake
        case seek(Double)
        case rate(Double)
        case close(stopping: Bool)
    }

    var onChange: (@MainActor () -> Void)?
    var status = SpeakerStatus(.idle)
    var playing: SpeakerMediaPlaying?
    private(set) var volume = 0.4
    private(set) var isMuted = false
    private(set) var calls: [Call] = []
    /// What a load comes to.
    var loadsTo = SpeakerStatus.Phase.playing
    var holdsLoads = false
    private var held: [CheckedContinuation<Void, Never>] = []

    /// The speaker says something.
    func says(_ phase: SpeakerStatus.Phase, at position: Double? = nil, of duration: Double? = 2700) {
        status = SpeakerStatus(phase, position: position ?? status.position, duration: duration)
        onChange?()
    }

    func clearCalls() { calls = [] }

    func load(_ media: SpeakerMedia, startAt: Double, play: Bool, rate: Double) async {
        calls.append(.load(media.url.absoluteString, at: startAt, plays: play, rate: rate))
        if holdsLoads { await withCheckedContinuation { held.append($0) } }
        status = SpeakerStatus(play || loadsTo == .failed ? loadsTo : .paused, position: startAt, duration: 2700)
    }

    func finishLoads() {
        let all = held
        held = []
        all.forEach { $0.resume() }
    }

    func takeOver() async {
        calls.append(.takeOver)
        if let playing { status = playing.status }
    }
    func play() { command(.play) { $0.phase = .playing } }
    func pause() { command(.pause) { $0.phase = .paused } }
    func seek(to seconds: Double) { command(.seek(seconds)) { $0.position = seconds } }
    func setRate(_ rate: Double) { calls.append(.rate(rate)) }
    private func command(_ call: Call, _ change: (inout SpeakerStatus) -> Void) {
        calls.append(call)
        change(&status)
        onChange?()
    }
    func setVolume(_ volume: Double) { self.volume = volume }
    func setMuted(_ muted: Bool) { isMuted = muted }
    func turned(to volume: Double) {
        self.volume = volume
        onChange?()
    }
    func rest() { calls.append(.rest) }
    func wake() { calls.append(.wake) }
    func close(stopping: Bool) { calls.append(.close(stopping: stopping)) }
}

@MainActor
final class FakeSpeakers: Speakers {
    struct Gone: Error {}
    var onFound: (@MainActor ([SpeakerDevice]) -> Void)?
    var onSearch: (@MainActor (SpeakerSearch) -> Void)?
    var speakers: [String: FakeSpeaker] = [:]
    var activities: [String: SpeakerActivity] = [:]
    private(set) var asked: [String] = []
    private(set) var isLooking = false
    /// Connecting waits for `answer`.
    var holds = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func startLooking() { isLooking = true }
    func stopLooking() { isLooking = false }
    func activity(of id: String) async -> SpeakerActivity? {
        asked.append(id)
        return activities[id]
    }
    func connect(to id: String) async throws -> any Speaker {
        if holds { await withCheckedContinuation { held.append($0) } }
        guard let speaker = speakers[id] else { throw Gone() }
        return speaker
    }
    func answer() {
        let all = held
        held = []
        all.forEach { $0.resume() }
    }
}

/// Waits until `condition` holds, for five seconds at most; true when it does.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    let start = ContinuousClock.now
    while !condition() {
        guard start.duration(to: .now) < .seconds(5) else { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}

/// The engine alone: the phone's `SpeakerPlayerTest`, with the Mac's differences.
@Suite("Playing on a speaker")
@MainActor
struct SpeakerEngineTests {
    let speaker = FakeSpeaker()
    let engine: SpeakerEngine
    let heard = Heard()

    @MainActor final class Heard {
        var events: [EngineEvent] = []
        var gone: [SpeakerStatus.Phase] = []
        /// Without the places, which come by the clock.
        var states: [EngineEvent] {
            events.filter { if case .time = $0 { false } else { true } }
        }
    }

    init() {
        engine = SpeakerEngine(speaker)
        let heard = heard
        engine.onEvent = { heard.events.append($0) }
        engine.onGone = { heard.gone.append($0) }
    }

    private func episode(_ guid: String = "a") -> PlayableEpisode {
        PlayableEpisode(
            ref: EpisodeRef(showID: Rig.showID, guid: guid), title: nil, showTitle: nil, audioURL: Rig.audio(guid),
            isDownloaded: false, artworkURL: nil, durationSec: 2700, resumeAtSec: 0, playbackSpeed: nil,
            chaptersURL: nil)
    }
    private func load(_ guid: String, at: Double, plays: Bool = true, rate: Double = 1) -> FakeSpeaker.Call {
        .load(Rig.audio(guid).absoluteString, at: at, plays: plays, rate: rate)
    }
    private func playing() async {
        engine.load(episode(), startAt: 100)
        engine.play(rate: 1)
        #expect(await eventually { heard.states.last == .status(playing: true, buffering: false) })
    }

    @Test("nothing goes to the speaker before Play; then the episode with its place and speed")
    func lazy() async {
        engine.load(episode(), startAt: 100)
        engine.seek(to: 200)
        #expect(speaker.calls.isEmpty)
        #expect(engine.currentTime == 200)
        #expect(heard.states == [.status(playing: false, buffering: false)])
        engine.play(rate: 1.5)
        #expect(heard.states.last == .status(playing: true, buffering: true))
        #expect(await eventually { heard.states.last == .status(playing: true, buffering: false) })
        #expect(speaker.calls == [load("a", at: 200, rate: 1.5)])
        #expect(heard.states.contains(.duration(2700)))
    }

    @Test("what is asked while the speaker loads is passed on when it has")
    func whileLoading() async {
        speaker.holdsLoads = true
        engine.load(episode(), startAt: 100)
        engine.play(rate: 1)
        #expect(await eventually { speaker.calls.count == 1 })
        engine.seek(to: 300)
        engine.setRate(2)
        engine.pause()
        #expect(engine.currentTime == 300)
        speaker.finishLoads()
        #expect(await eventually { speaker.calls.count == 4 })
        #expect(speaker.calls == [load("a", at: 100), .seek(300), .rate(2), .pause])
        #expect(heard.states.last == .status(playing: false, buffering: false))
    }

    @Test("an answer about the episode before is not taken for the new one's")
    func olderAnswer() async {
        speaker.holdsLoads = true
        engine.load(episode("a"), startAt: 100)
        engine.play(rate: 1)
        #expect(await eventually { speaker.calls.count == 1 })
        engine.load(episode("b"), startAt: 7)
        speaker.finishLoads()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(engine.currentTime == 7)
        #expect(heard.states.last == .status(playing: false, buffering: false))
    }

    @Test("after its end the episode is loaded again")
    func end() async {
        await playing()
        speaker.says(.ended, at: 0)
        #expect(heard.states.last == .ended)
        #expect(engine.currentTime == 2700)
        engine.seek(to: 0)
        engine.play(rate: 1)
        #expect(await eventually { heard.states.last == .status(playing: true, buffering: false) })
        #expect(speaker.calls.last == load("a", at: 0))
    }

    @Test("the speaker's word counts when it is paused, moved or stopped from elsewhere")
    func fromElsewhere() async {
        await playing()
        speaker.says(.paused, at: 130)
        #expect(heard.states.last == .status(playing: false, buffering: false))
        #expect(heard.events.last == .time(130))
        speaker.says(.playing, at: 140)
        #expect(heard.states.last == .status(playing: true, buffering: false))
        speaker.says(.idle, at: 150)
        #expect(heard.states.last == .status(playing: false, buffering: false))
        #expect(engine.currentTime == 150)
        engine.play(rate: 1)
        #expect(await eventually { speaker.calls.last == load("a", at: 150) })
    }

    @Test("a speaker that gives up is given the episode once more; twice at one place is a failure")
    func givesUp() async {
        await playing()
        speaker.says(.failed, at: 160)
        #expect(await eventually { speaker.calls == [load("a", at: 100), load("a", at: 160)] })
        #expect(await eventually { heard.states.last == .status(playing: true, buffering: false) })
        speaker.says(.failed, at: 165)
        #expect(heard.states.last == .failed("the speaker could not play it", isFileMissing: false))
        #expect(speaker.calls.count == 2)

        // Tried again by hand, and further on it may give up again.
        engine.play(rate: 1)
        #expect(await eventually { heard.states.last == .status(playing: true, buffering: false) })
        speaker.says(.failed, at: 400)
        #expect(await eventually { speaker.calls.last == load("a", at: 400) })
    }

    @Test("an episode it cannot play is a failure")
    func cannotPlay() async {
        speaker.loadsTo = .failed
        engine.load(episode(), startAt: 100)
        engine.play(rate: 1)
        #expect(
            await eventually {
                heard.states.last == .failed("the speaker could not play it", isFileMissing: false)
            })
        #expect(engine.currentTime == 100)
    }

    @Test("a speaker that is lost, or that something else plays on, is let go once", arguments: [true, false])
    func gone(_ isLost: Bool) async {
        await playing()
        speaker.says(isLost ? .lost : .taken, at: 170)
        speaker.says(isLost ? .lost : .taken, at: 170)
        #expect(heard.gone == [isLost ? .lost : .taken])
        #expect(heard.states.last == .status(playing: false, buffering: false))
        #expect(engine.currentTime == 170)
        speaker.clearCalls()
        engine.unload()
        #expect(speaker.calls.isEmpty)  // what plays there now is not ours to pause
    }

    @Test("the place is told while it plays, though the speaker says nothing")
    func ticks() async {
        await playing()
        heard.events = []
        speaker.status.position = 101
        #expect(await eventually { heard.events.contains(.time(101)) })
        engine.pause()
        try? await Task.sleep(for: .milliseconds(20))
        heard.events = []
        try? await Task.sleep(for: .milliseconds(600))
        #expect(heard.events.isEmpty)
    }
}

/// Where the sound comes out, over the real player and library.
@Suite("Choosing where it plays")
@MainActor
struct SoundOutputsTests {
    let rig: Rig
    let speakers = FakeSpeakers()
    let kitchen = FakeSpeaker()
    let device = SpeakerDevice(id: "k", name: "Kitchen", kind: .speaker)
    let outputs: SoundOutputs

    init() async throws {
        rig = try await Rig()
        speakers.speakers = ["k": kitchen]
        outputs = SoundOutputs(player: rig.player, speakers: speakers, defaults: rig.defaults)
    }

    private func load(_ guid: String, at: Double, plays: Bool = true, rate: Double = 1) -> FakeSpeaker.Call {
        .load(Rig.audio(guid).absoluteString, at: at, plays: plays, rate: rate)
    }

    /// Episode a, playing on this Mac at 200 seconds.
    private func playHere() async {
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.send(.time(200))
    }

    private func onSpeaker(_ guid: String = "b", at position: Double = 900, isOurs: Bool = false) {
        kitchen.playing = SpeakerMediaPlaying(
            ref: Rig.ref(guid), status: SpeakerStatus(.playing, position: position, duration: 2700), rate: 1.2,
            isOurs: isOurs)
    }

    @Test("an episode that plays goes on at the speaker, from the same place, and comes back")
    func thereAndBack() async throws {
        await playHere()
        rig.clock.advance(seconds: 60)
        await outputs.choose(device)
        #expect(outputs.speaker == device && outputs.connecting == nil)
        #expect(rig.engine.calls.last == .unload)
        #expect(await eventually { rig.player.isPlaying && !rig.player.isBuffering })
        #expect(kitchen.calls == [load("a", at: 200)])
        #expect(rig.player.position == 200)
        #expect(outputs.volume == 0.4)
        await rig.settle()
        // The minute heard on the Mac is a stretch of its own, and its place is saved.
        #expect(try rig.history().map(\.listenedSec) == [60])
        #expect(try rig.progress("a")?.positionSec == 200)

        kitchen.says(.playing, at: 500)
        rig.engine.clearCalls()
        await outputs.chooseMac()
        #expect(outputs.speaker == nil)
        #expect(rig.engine.calls == [.load(Rig.audio("a"), startAt: 500), .play(rate: 1)])
        #expect(kitchen.calls.last == .close(stopping: true))
        #expect(rig.player.isPlaying)
    }

    @Test("with an episode paused here, what the speaker plays is not disturbed until Play")
    func paused() async {
        await playHere()
        rig.player.pause()
        await outputs.choose(device)
        #expect(outputs.speaker == device)
        #expect(kitchen.calls.isEmpty)
        #expect(rig.player.position == 200 && !rig.player.isPlaying)
        rig.player.resume()
        #expect(await eventually { kitchen.calls == [load("a", at: 200)] })
    }

    @Test("a speaker is given the stream of a downloaded episode, and at most twice the speed")
    func streamAndSpeed() async throws {
        let folder = DownloadFolder(
            url: FileManager.default.temporaryDirectory.appending(path: "sonic-cast-\(UUID().uuidString)"))
        try folder.create()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let rig = try await Rig(downloadFolder: folder)
        let outputs = SoundOutputs(player: rig.player, speakers: speakers, defaults: rig.defaults)
        try Data([1]).write(to: folder.url.appending(path: "a.mp3"))
        try rig.write { context in
            let download = Download(
                showID: Rig.showID, episodeGuid: "a", url: Rig.audio("a").absoluteString, fileName: "a.mp3",
                state: DownloadState.done.rawValue, requestedAt: 1, automatic: false)
            context.insert(download)
        }
        rig.player.setSpeed(3)
        await rig.player.play(Rig.ref("a"))
        #expect(rig.player.episode?.isDownloaded == true)

        await outputs.choose(device)
        #expect(await eventually { kitchen.calls == [load("a", at: 0, rate: 2)] })
        #expect(rig.player.speed == 2)
        rig.player.setSpeed(2.5)
        #expect(rig.player.speed == 2)

        await outputs.chooseMac()
        #expect(rig.player.episode?.isDownloaded == true)
    }

    @Test("a speed that a speaker cannot play at is back on the Mac")
    func speedComesBack() async {
        rig.player.setSpeed(3)
        await playHere()
        await outputs.choose(device)
        #expect(rig.player.speed == 2)
        await outputs.chooseMac()
        #expect(rig.player.speed == 3)
    }

    @Test("the phone's episode is taken over as it is, when nothing plays here")
    func takeOver() async throws {
        await playHere()
        rig.player.pause()
        onSpeaker()
        await outputs.choose(device)
        #expect(kitchen.calls == [.takeOver])
        #expect(rig.player.episode?.ref == Rig.ref("b"))
        #expect(rig.player.isPlaying && !rig.player.isBuffering)
        #expect(rig.player.position == 900 && rig.player.speed == 1.2)
        // From here on it is the Mac's: its place, its history, its Up Next.
        rig.clock.advance(seconds: 30)
        rig.player.pause()
        await rig.settle()
        #expect(try rig.progress("b")?.positionSec == 900)
        #expect(try rig.history().map(\.episodeGuid) == ["b"])
        try await rig.library.playLast(Rig.ref("c"))
        rig.player.resume()
        kitchen.says(.ended, at: 0)
        await rig.settle()
        #expect(await eventually { kitchen.calls.last == load("c", at: 0) })
        // The general speed was never the taken episode's.
        #expect(rig.player.settings.speed == 1)
    }

    @Test("what plays here goes to the speaker, whatever is on it")
    func interrupts() async {
        await playHere()
        onSpeaker()
        await outputs.choose(device)
        #expect(await eventually { kitchen.calls == [load("a", at: 200)] })
        #expect(rig.player.episode?.ref == Rig.ref("a"))
    }

    @Test("an episode the library does not know is left to the phone")
    func unknown() async {
        onSpeaker("nobody knows it")
        await outputs.choose(device)
        #expect(outputs.speaker == device)
        #expect(kitchen.calls.isEmpty)
        #expect(rig.player.episode == nil)
    }

    @Test("a speaker that is lost, or taken, leaves the episode here, paused", arguments: [true, false])
    func gone(_ isLost: Bool) async throws {
        await playHere()
        await outputs.choose(device)
        #expect(await eventually { rig.player.isPlaying && !rig.player.isBuffering })
        rig.engine.clearCalls()
        kitchen.says(isLost ? .lost : .taken, at: 640)
        #expect(await eventually { outputs.speaker == nil })
        #expect(!rig.player.isPlaying)
        #expect(rig.player.position == 640)
        #expect(rig.engine.calls == [.load(Rig.audio("a"), startAt: 640)])
        #expect(kitchen.calls.last == .close(stopping: false))
        #expect(outputs.problem?.contains(isLost ? "out of reach" : "Something else plays") == true)
        await rig.settle()
        #expect(try rig.progress("a")?.positionSec == 640)
        await outputs.choose(device)
        #expect(outputs.problem == nil)
    }

    @Test("an end that nobody here heard starts nothing")
    func endedUnheard() async throws {
        try await rig.library.playLast(Rig.ref("c"))
        await playHere()
        await outputs.choose(device)
        #expect(await eventually { rig.player.isPlaying && !rig.player.isBuffering })
        kitchen.says(.endedUnheard, at: 0)
        await rig.settle()
        #expect(try rig.progress("a")?.played == true)
        #expect(!rig.player.isPlaying)
        #expect(rig.player.episode?.ref == Rig.ref("a"))
        #expect(await rig.library.upNext() == [Rig.ref("c")])
    }

    @Test("quitting leaves the speaker playing, and opening finds it again")
    func quitAndOpen() async throws {
        await playHere()
        await outputs.choose(device)
        #expect(await eventually { rig.player.isPlaying && !rig.player.isBuffering })
        kitchen.status.position = 700
        kitchen.clearCalls()
        await rig.player.prepareToQuit()
        outputs.leave()
        #expect(kitchen.calls == [.close(stopping: false)])
        #expect(try rig.progress("a")?.positionSec == 700)

        // Sonic opens again: another player, the same settings.
        let engine = FakeEngine()
        let player = Player(
            library: rig.library, engine: engine, settings: PlaybackSettings(defaults: rig.defaults),
            clock: rig.clock, defaults: rig.defaults)
        let again = SoundOutputs(player: player, speakers: speakers, defaults: rig.defaults)
        onSpeaker("a", at: 1100, isOurs: true)
        await player.restore()
        #expect(player.position == 700 && !player.isPlaying)
        await again.resume()
        #expect(again.speaker == device)
        #expect(player.isPlaying && player.position == 1100)
        #expect(!kitchen.calls.contains(load("a", at: 700)))
    }

    @Test("on opening, a speaker that plays something else by now is left alone, and forgotten")
    func resumeNothing() async {
        await playHere()
        await outputs.choose(device)
        for isPhones in [true, false] {
            if isPhones { onSpeaker(isOurs: false) } else { kitchen.playing = nil }
            kitchen.clearCalls()
            let engine = FakeEngine()
            let player = Player(
                library: rig.library, engine: engine, settings: PlaybackSettings(defaults: rig.defaults),
                defaults: rig.defaults)
            let again = SoundOutputs(player: player, speakers: speakers, defaults: rig.defaults)
            await again.resume()
            #expect(again.speaker == nil && again.connecting == nil && again.problem == nil)
            #expect(kitchen.calls == (isPhones ? [.close(stopping: false)] : []))
        }
    }

    @Test("a speaker that does not answer says so, and playing goes on here")
    func noAnswer() async {
        await playHere()
        await outputs.choose(SpeakerDevice(id: "gone", name: "Attic", kind: .group))
        #expect(outputs.speaker == nil && outputs.connecting == nil)
        #expect(outputs.problem == "“Attic” did not answer.")
        #expect(rig.player.isPlaying)
        #expect(!rig.engine.calls.contains(.unload))
    }

    @Test("a newer choice wins over a speaker that answers late")
    func newerChoice() async {
        await playHere()
        speakers.holds = true
        let choosing = Task { await outputs.choose(device) }
        #expect(await eventually { outputs.connecting == device })
        await outputs.chooseMac()
        #expect(outputs.connecting == nil)
        speakers.answer()
        await choosing.value
        #expect(outputs.speaker == nil)
        #expect(kitchen.calls == [.close(stopping: false)])
        #expect(rig.player.isPlaying)
    }

    @Test("from one speaker to another, the first falls silent once the second is there")
    func another() async {
        let attic = FakeSpeaker()
        speakers.speakers["a"] = attic
        await playHere()
        await outputs.choose(device)
        #expect(await eventually { rig.player.isPlaying && !rig.player.isBuffering })
        kitchen.status.position = 300
        await outputs.choose(SpeakerDevice(id: "a", name: "Attic", kind: .group))
        #expect(await eventually { attic.calls == [load("a", at: 300)] })
        #expect(kitchen.calls.suffix(2) == [.pause, .close(stopping: true)])
        #expect(outputs.speaker?.name == "Attic")
        // What the first says from here on is nobody's business.
        kitchen.says(.taken)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(outputs.speaker?.name == "Attic")
    }

    @Test("the list asks each speaker once what it is doing")
    func list() async {
        speakers.activities["k"] = .app("Spotify")
        outputs.startLooking()
        speakers.onSearch?(.looking)
        speakers.onFound?([device])
        speakers.onFound?([device, SpeakerDevice(id: "a", name: "Attic", kind: .group)])
        #expect(await eventually { outputs.activities["k"] == .app("Spotify") && speakers.asked.count == 2 })
        #expect(outputs.found.map(\.name) == ["Kitchen", "Attic"])
        #expect(outputs.search == .looking)
        outputs.stopLooking()
        #expect(!speakers.isLooking)
    }

    @Test("the speaker's volume, from here and from there; sleeping and waking are passed on")
    func volume() async {
        await outputs.choose(device)
        outputs.setVolume(0.7)
        outputs.setMuted(true)
        #expect(kitchen.volume == 0.7 && kitchen.isMuted)
        kitchen.turned(to: 0.2)
        #expect(outputs.volume == 0.2 && outputs.isMuted)
        outputs.rest()
        outputs.wake()
        #expect(kitchen.calls == [.rest, .wake])
    }

    @Test("one volume control: Sonic's own on this Mac, the speaker's on a speaker, each kept apart")
    func oneVolume() async {
        outputs.setVolume(0.5)
        #expect(outputs.volume == 0.5 && rig.engine.volume == 0.25 && kitchen.volume == 0.4)
        await outputs.choose(device)
        #expect(outputs.volume == 0.4)
        outputs.setVolume(0.2)
        #expect(kitchen.volume == 0.2 && rig.player.settings.volume == 0.5)
        await outputs.chooseMac()
        #expect(outputs.volume == 0.5 && rig.engine.volume == 0.25 && kitchen.volume == 0.2)
    }

    @Test("the keys go in whole steps, and from silence up from the bottom")
    func volumeSteps() {
        outputs.setVolume(0.52)
        outputs.changeVolume(bySteps: 1)
        #expect(abs(outputs.volume - 0.55) < 0.0001)
        outputs.changeVolume(bySteps: -20)
        #expect(outputs.volume == 0 && outputs.isSilent)
        outputs.setVolume(0.8)
        outputs.setMuted(true)
        #expect(outputs.isSilent && outputs.volume == 0.8)
        outputs.changeVolume(bySteps: 1)
        #expect(!outputs.isMuted && abs(outputs.volume - 0.05) < 0.0001)
    }

    @Test("the icon mutes and goes back, and from the slider's end to somewhere safe")
    func mute() async {
        outputs.setVolume(0.7)
        outputs.toggleMute()
        #expect(outputs.isMuted && rig.engine.volume == 0)
        outputs.toggleMute()
        #expect(!outputs.isMuted && outputs.volume == 0.7)
        outputs.setVolume(0)
        outputs.toggleMute()
        #expect(outputs.volume == 0.5)
        await outputs.choose(device)
        outputs.setVolume(0)
        outputs.toggleMute()
        #expect(kitchen.volume == 0.1)
    }

    @Test("this Mac's name on a speaker stays the same")
    func owner() {
        let name = SoundOutputs.owner(in: rig.defaults)
        #expect(!name.isEmpty && SoundOutputs.owner(in: rig.defaults) == name)
    }

    @Test("an episode's id on a speaker is the phone's")
    func mediaID() {
        let ref = EpisodeRef(showID: Rig.showID, guid: "https://example.com/?p=1/2")
        #expect(SpeakerMedia.id(of: ref) == "\(Rig.showID)/https://example.com/?p=1/2")
        #expect(SpeakerMedia.ref(of: SpeakerMedia.id(of: ref)) == ref)
        for other in ["", "https://example.com/a-file-with-a-long-enough-name.mp3", Rig.showID, "\(Rig.showID)/"] {
            #expect(SpeakerMedia.ref(of: other) == nil)
        }
    }
}
