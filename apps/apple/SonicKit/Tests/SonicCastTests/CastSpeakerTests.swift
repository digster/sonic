import Foundation
import SonicLibrary
import SonicModel
import SonicPlayback
import Testing

@testable import SonicCast

/// One speaker, over the real protocol, against one in memory.
@Suite("A Cast speaker")
@MainActor
struct CastSpeakerTests {
    let receiver = FakeReceiver()

    static let ref = EpisodeRef(showID: "0b6b0c8e-6d0c-5e62-9f5a-111111111111", guid: "https://example.com/?p=1")
    static let id = SpeakerMedia.id(of: ref)

    private func speaker(_ owner: String = "mac", _ timings: CastTimings = .hurried) -> CastSpeaker {
        CastSpeaker(owner: owner, timings: timings) { [receiver] in receiver.link() }
    }

    private func connected(_ owner: String = "mac", _ timings: CastTimings = .hurried) async throws -> CastSpeaker {
        let speaker = speaker(owner, timings)
        try await speaker.connect()
        return speaker
    }

    private func media(_ guid: String = "a") -> SpeakerMedia {
        SpeakerMedia(
            PlayableEpisode(
                ref: EpisodeRef(showID: Self.ref.showID, guid: guid), title: "Episode \(guid)",
                showTitle: "Copper Hour",
                audioURL: URL(string: "https://cdn.example.com/\(guid).mp3")!, isDownloaded: false,
                audioType: "audio/x-m4a", artworkURL: "https://cdn.example.com/art.jpg", durationSec: nil,
                resumeAtSec: 0, playbackSpeed: nil, chaptersURL: nil))
    }

    /// Connected, with episode a playing from 100 seconds.
    private func playing(_ owner: String = "mac", _ timings: CastTimings = .hurried) async throws -> CastSpeaker {
        let speaker = try await connected(owner, timings)
        await speaker.load(media(), startAt: 100, play: true, rate: 1)
        #expect(await eventually { speaker.status.phase == .playing })
        return speaker
    }

    @Test("connecting leaves alone what plays there, and an episode starts Google's receiver")
    func load() async throws {
        receiver.open(app: "Spotify")
        let speaker = try await connected()
        #expect(receiver.commands.isEmpty)
        #expect(speaker.status.phase == .idle)
        #expect(speaker.playing == nil)
        #expect(speaker.volume == 0.4)

        await speaker.load(media(), startAt: 90, play: true, rate: 1.5)

        #expect(receiver.commands == ["LAUNCH", "LOAD"])
        #expect(receiver.app?.id == "CC1AD845")
        let sent = try #require(receiver.bodies["LOAD"])
        let its = try #require(sent["media"] as? [String: Any])
        #expect(its["contentId"] as? String == "\(Self.ref.showID)/a")
        #expect(its["contentUrl"] as? String == "https://cdn.example.com/a.mp3")
        #expect(its["contentType"] as? String == "audio/x-m4a")
        #expect((its["metadata"] as? [String: Any])?["title"] as? String == "Episode a")
        #expect(sent["currentTime"] as? Double == 90)
        #expect(sent["playbackRate"] as? Double == 1.5)
        #expect(await eventually { speaker.status.phase == .playing })
        #expect(speaker.status.duration == 2700)
        #expect(speaker.status.position >= 90 && speaker.status.position < 110)
    }

    @Test("a second episode goes to the receiver that runs already")
    func loadAnother() async throws {
        let speaker = try await playing()
        await speaker.load(media("b"), startAt: 0, play: false, rate: 1)
        #expect(receiver.commands == ["LAUNCH", "LOAD", "LOAD"])
        #expect(await eventually { speaker.status.phase == .paused })
        #expect(speaker.status.position == 0)
    }

    @Test("an episode it cannot play is a failure, and so is a speaker that does not answer")
    func refused() async throws {
        let speaker = try await connected("mac", .impatient)
        receiver.refusesToLoad = true
        await speaker.load(media(), startAt: 40, play: true, rate: 1)
        #expect(speaker.status == SpeakerStatus(.failed, position: 40))

        receiver.refusesToLoad = false
        receiver.holds = ["LOAD"]
        await speaker.load(media(), startAt: 50, play: true, rate: 1)
        #expect(speaker.status.phase == .failed)
    }

    @Test("while it loads, the episode is where it was asked to be", arguments: [true, false])
    func loading(_ answersEarly: Bool) async throws {
        let speaker = try await connected()
        receiver.answersLoadsEarly = answersEarly
        receiver.holdsArrival = true
        let loading = Task { await speaker.load(media(), startAt: 300, play: true, rate: 1) }
        if answersEarly {
            await loading.value
            #expect(speaker.status == SpeakerStatus(.buffering, position: 300, duration: 2700))
        } else {
            #expect(await eventually { receiver.commands.last == "LOAD" })
        }
        receiver.answerHeld()
        await loading.value
        #expect(await eventually { speaker.status.phase == .playing })
        #expect(speaker.status.position >= 300)
    }

    @Test("an episode that it takes and then cannot play is a failure, where it was to start")
    func loadsToError() async throws {
        let speaker = try await connected()
        receiver.loadsToError = true
        await speaker.load(media(), startAt: 300, play: true, rate: 1)
        #expect(await eventually { speaker.status.phase == .failed })
        #expect(speaker.status.position == 300)
    }

    @Test("the place goes on by itself, at the episode's speed")
    func place() async throws {
        let speaker = try await connected()
        await speaker.load(media(), startAt: 10, play: true, rate: 2)
        #expect(await eventually { speaker.status.phase == .playing })
        let before = ContinuousClock.now
        let first = speaker.status.position
        let read = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(50))
        let atLeast = read.duration(to: .now).seconds * 2
        let went = speaker.status.position - first
        #expect(went >= atLeast && went <= before.duration(to: .now).seconds * 2)
        speaker.pause()
        #expect(await eventually { receiver.loaded?.state == "PAUSED" })
    }

    /// After the Mac slept, the clock has gone on for hours before anything else has happened.
    @Test("a speaker that has not been heard for long is not said to have played on")
    func placeUnheard() async throws {
        var timings = CastTimings.hurried
        (timings.heartbeat, timings.silence) = (.seconds(60), .milliseconds(50))
        let speaker = try await playing("mac", timings)
        try await Task.sleep(for: .milliseconds(200))
        let place = speaker.status.position
        try await Task.sleep(for: .milliseconds(200))
        #expect(speaker.status.position == place)
        #expect(place >= 100.05)
    }

    @Test("until a command is answered, the state is what was asked for")
    func wishes() async throws {
        let speaker = try await playing()
        receiver.holds = ["SEEK", "PAUSE"]
        speaker.seek(to: 500)
        #expect(speaker.status == SpeakerStatus(.buffering, position: 500, duration: 2700))
        speaker.pause()
        #expect(speaker.status.phase == .paused)
        // It speaks up about something else meanwhile.
        #expect(await eventually { receiver.commands.last == "PAUSE" })
        receiver.change { $0.time = 101 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(speaker.status == SpeakerStatus(.paused, position: 500, duration: 2700))
        receiver.answerHeld()
        #expect(await eventually { receiver.loaded?.state == "PAUSED" && receiver.loaded?.time == 500 })
        #expect(speaker.status == SpeakerStatus(.paused, position: 500, duration: 2700))
    }

    @Test("an answer to an older command does not undo a newer wish")
    func olderAnswer() async throws {
        let speaker = try await playing()
        receiver.holds = ["PLAY", "PAUSE"]
        speaker.pause()
        #expect(await eventually { receiver.commands.last == "PAUSE" })
        receiver.holds = ["PLAY"]
        speaker.play()
        #expect(await eventually { receiver.commands.last == "PLAY" })
        #expect(speaker.status.phase == .playing)
        receiver.answerHeld(1)
        #expect(await eventually { receiver.loaded?.state == "PAUSED" })
        try await Task.sleep(for: .milliseconds(30))
        #expect(speaker.status.phase == .playing)
        receiver.answerHeld()
        #expect(await eventually { receiver.loaded?.state == "PLAYING" })
        #expect(speaker.status.phase == .playing)
    }

    @Test("a voice pauses, moves and stops it")
    func fromElsewhere() async throws {
        let speaker = try await playing()
        receiver.change { ($0.state, $0.time) = ("PAUSED", 130) }
        #expect(await eventually { speaker.status == SpeakerStatus(.paused, position: 130, duration: 2700) })
        receiver.change { ($0.state, $0.idleReason, $0.time) = ("IDLE", "CANCELLED", 0) }
        #expect(await eventually { speaker.status == SpeakerStatus(.idle, position: 130, duration: 2700) })
    }

    @Test("idle is an end, or a failure, by its reason")
    func reasons() async throws {
        let speaker = try await playing()
        receiver.change { ($0.state, $0.idleReason, $0.time) = ("IDLE", "FINISHED", 0) }
        #expect(await eventually { speaker.status.phase == .ended })
        await speaker.load(media(), startAt: 300, play: true, rate: 1)
        #expect(await eventually { speaker.status.phase == .playing })
        receiver.change { ($0.state, $0.idleReason, $0.time) = ("IDLE", "ERROR", 0) }
        #expect(await eventually { speaker.status.phase == .failed })
        #expect(speaker.status.position >= 300)
    }

    @Test("the volume goes both ways, the last one asked for wins")
    func volume() async throws {
        let speaker = try await connected()
        for step in 1...50 { speaker.setVolume(Double(step) / 100) }
        #expect(speaker.volume == 0.5)
        #expect(await eventually { receiver.volume == 0.5 })
        // Not one command for each step.
        #expect(receiver.commands.count < 10)
        speaker.setMuted(true)
        #expect(await eventually { receiver.isMuted })
        #expect(receiver.volume == 0.5)
        // Its level is set: a real speaker is heard again then, and so it is shown.
        speaker.setVolume(7)
        #expect(speaker.volume == 1 && !speaker.isMuted)
        #expect(await eventually { receiver.volume == 1 && !receiver.isMuted })
    }

    // MARK: - Other devices

    @Test("an episode of the phone's is seen, and taken over as it is")
    func takeOver() async throws {
        receiver.loadFromElsewhere(Self.id, at: 700)
        let speaker = try await connected()
        let playing = try #require(speaker.playing)
        #expect(playing.ref == Self.ref)
        #expect(playing.status.phase == .playing && playing.status.position >= 700)
        #expect(playing.status.duration == 2700)
        #expect(!playing.isOurs)

        await speaker.takeOver()

        #expect(receiver.commands == ["QUEUE_INSERT"])  // nothing was loaded anew, or stopped
        // Ahead of the one that plays, so its turn never comes; "go back" starts the same episode over.
        let put = try #require(receiver.loaded?.before.first)
        #expect((put["customData"] as? [String: Any])?["sonicOwner"] as? String == "mac")
        #expect(put["contentId"] as? String == Self.id)
        #expect(receiver.bodies["QUEUE_INSERT"]?["insertBefore"] as? Int == 100)
        #expect(speaker.status.phase == .playing && speaker.status.position >= 700)
        speaker.pause()
        #expect(await eventually { receiver.loaded?.state == "PAUSED" })
    }

    @Test("what the speaker says while it is being taken over does not undo that")
    func takingOver() async throws {
        receiver.loadFromElsewhere(Self.id, at: 700)
        let speaker = try await connected()
        receiver.holds = ["QUEUE_INSERT"]
        let takingOver = Task { await speaker.takeOver() }
        #expect(await eventually { receiver.commands == ["QUEUE_INSERT"] })
        receiver.change { $0.time = 720 }
        #expect(await eventually { speaker.status.position >= 720 })
        #expect(speaker.status.phase == .playing)
        receiver.answerHeld()
        await takingOver.value
        #expect(speaker.status.phase == .playing)
    }

    @Test("the device that an episode was taken over from is told")
    func takenOver() async throws {
        let first = try await playing("phone")
        let second = try await connected("mac")
        #expect(second.playing?.ref.guid == "a")
        await second.takeOver()
        #expect(await eventually { first.status.phase == .taken })
        #expect(first.status.position >= 100)
        #expect(second.status.phase == .playing)
        // Letting go does not stop it, even when asked to.
        first.close(stopping: true)
        try await Task.sleep(for: .milliseconds(30))
        #expect(receiver.app != nil && second.status.phase == .playing)
    }

    @Test("an episode can go to another device and back, and is then found by the one that has it")
    func thereAndBack() async throws {
        let phone = try await playing("phone")
        let mac = try await connected("mac")
        await mac.takeOver()
        #expect(await eventually { phone.status.phase == .taken })
        phone.close(stopping: false)
        let again = try await connected("phone")
        #expect(again.playing?.isOurs == false)
        await again.takeOver()
        #expect(await eventually { mac.status.phase == .taken })
        #expect(again.status.phase == .playing)
        #expect(try await connected("phone").playing?.isOurs == true)
        #expect(try await connected("mac").playing?.isOurs == false)
    }

    /// At 1.5× a Nest Mini went on at 1.2×, for as long as it was watched.
    ///
    /// Nothing here has to happen within a time: a busy machine takes longer, and that is all.
    @Test("a speaker that is slower than it says is asked, and its place believed")
    func pace() async throws {
        var timings = CastTimings.hurried
        timings.asking = .milliseconds(100)
        let speaker = try await connected("mac", timings)
        await speaker.load(media(), startAt: 100, play: true, rate: 2)
        #expect(await eventually { speaker.status.phase == .playing })
        // Told to everyone, so the asking has begun by now in whatever order the answer to the
        // load and "playing" came. That order matters, see `askedAfterAnswer`.
        receiver.change { ($0.pace, $0.since) = (0.5, .now) }
        #expect(await eventually { receiver.asksForStatus >= 4 })
        // Going by the clock alone it would be further off with every second.
        #expect(await eventually { abs(speaker.status.position - (receiver.loaded?.place ?? 0)) < 0.1 })

        // Learnt: nearer to the 1 second a second that it goes than to the 2 that it says. One
        // answer that was held up makes for a wrong pace, and the next ones put it right.
        var speed = try await speedUnheard(speaker)
        for _ in 0..<5 where speed >= 1.5 {
            try await Task.sleep(for: timings.asking * 2)
            speed = try await speedUnheard(speaker)
        }
        #expect(speed < 1.5)

        speaker.pause()
        #expect(await eventually { receiver.loaded?.state == "PAUSED" })
        let asked = receiver.asksForStatus
        try await Task.sleep(for: timings.asking * 5)
        // Paused, there is nothing to ask; one question may have been on its way.
        #expect(receiver.asksForStatus <= asked + 1)
    }

    /// How many seconds the place goes on in one, while the speaker says nothing.
    private func speedUnheard(_ speaker: CastSpeaker) async throws -> Double {
        receiver.isSilent = true
        defer { receiver.isSilent = false }
        try await Task.sleep(for: .milliseconds(30))  // what was on its way arrives
        let (from, start) = (speaker.status.position, ContinuousClock.now)
        try await Task.sleep(for: .milliseconds(100))
        return (speaker.status.position - from) / start.duration(to: .now).seconds
    }

    /// A bug that is still there. The asking begins with a status that says "playing", and only
    /// once `load` has its answer; when the answer itself says so, or "playing" overtakes it,
    /// nothing begins it, and the place is a guess until the speaker next says something.
    ///
    /// Once it is fixed this fails, for want of the issue: then take `withKnownIssue` away.
    @Test("a speaker that answers a load with the episode playing is asked as well")
    func askedAfterAnswer() async throws {
        receiver.answersLoadsEarly = false
        var timings = CastTimings.hurried
        timings.asking = .milliseconds(20)
        let speaker = try await playing("mac", timings)
        await withKnownIssue("CastSpeaker.load does not begin the asking") {
            #expect(await eventually(within: .milliseconds(500)) { receiver.asksForStatus > 0 })
        }
        #expect(speaker.status.phase == .playing)
    }

    @Test("another device's episode in place of ours, the same one even, means ours is over")
    func replaced() async throws {
        let first = try await playing("phone")
        let second = try await connected("mac")
        await second.load(media(), startAt: 5, play: true, rate: 1)
        #expect(await eventually { first.status.phase == .taken })
        #expect(first.status.position >= 100)  // its own place, not the other's
        #expect(await eventually { second.status.phase == .playing })
    }

    @Test("a phone that leaves no note is noticed by its episode")
    func withoutNote() async throws {
        let speaker = try await playing()
        receiver.loadFromElsewhere(Self.id, note: nil)
        #expect(await eventually { speaker.status.phase == .taken })
    }

    @Test("another app takes the speaker; a receiver that is only closed does not")
    func otherApp() async throws {
        let speaker = try await playing()
        receiver.open(app: "Spotify")
        #expect(await eventually { speaker.status.phase == .taken })

        let again = try await playing()
        receiver.open(app: nil)
        #expect(await eventually { again.status.phase == .idle })
        await again.load(media(), startAt: 1, play: true, rate: 1)
        #expect(await eventually { again.status.phase == .playing })
    }

    @Test("another run of the receiver counts from one again, and its episode is not ours")
    func anotherRun() async throws {
        let speaker = try await playing()
        receiver.open(app: "Default Media Receiver", id: CastSpeaker.app)
        #expect(await eventually { speaker.status.phase == .idle })
        // The same number as ours had, and nothing else to tell it by.
        receiver.loadFromElsewhere("another app's", note: nil)
        #expect(await eventually { speaker.status.phase == .taken })
    }

    @Test("what a speaker is busy with, for the list")
    func activity() async throws {
        #expect(try await connected().activity == nil)
        receiver.open(app: "Spotify")
        #expect(try await connected().activity == .app("Spotify"))
        receiver.loadFromElsewhere(Self.id, title: "Harbour Lights", state: "PAUSED")
        #expect(try await connected().activity == .episode(title: "Harbour Lights", isPlaying: false))
        receiver.loadFromElsewhere("someone-elses.mp3", title: "A song")
        #expect(try await connected().activity == .app("A song"))
        #expect(receiver.commands.isEmpty)
    }

    // MARK: - Leaving, and coming back

    @Test("choosing the Mac ends it there; quitting lets it play on, to be found again")
    func closing() async throws {
        let speaker = try await playing()
        speaker.close(stopping: true)
        #expect(await eventually { receiver.app == nil })
        #expect(await eventually { receiver.links.last?.hasSaidGoodbye == true })

        let another = try await playing()
        another.close(stopping: false)
        #expect(await eventually { receiver.links.last?.hasSaidGoodbye == true })
        #expect(receiver.loaded?.state == "PLAYING")

        let found = try #require(try await connected().playing)
        #expect(found.isOurs && found.ref.guid == "a")
    }

    @Test("a connection that breaks is made again, and the episode is still ours")
    func reconnects() async throws {
        let speaker = try await playing()
        receiver.hangUp()
        #expect(speaker.status.phase == .buffering)
        #expect(speaker.status.position >= 100)
        #expect(await eventually { speaker.status.phase == .playing })
        #expect(receiver.links.count == 2)
        speaker.seek(to: 900)
        #expect(await eventually { receiver.loaded?.time == 900 })
    }

    @Test("a speaker that falls silent is noticed, and lost when it stays away")
    func lost() async throws {
        let speaker = try await playing("mac", .impatient)
        (receiver.isSilent, receiver.isGone) = (true, true)
        #expect(await eventually { speaker.status.phase == .buffering })
        #expect(await eventually { speaker.status.phase == .lost })
        // No further than it may have played without being heard.
        #expect(speaker.status.position >= 100 && speaker.status.position < 105)
    }

    @Test("asleep, nothing is known; awake, the speaker tells how far it is")
    func sleep() async throws {
        let speaker = try await playing()
        speaker.rest()
        #expect(speaker.status.phase == .buffering)
        receiver.change { $0.time = 1500 }
        speaker.wake()
        #expect(await eventually { speaker.status.phase == .playing })
        #expect(speaker.status.position >= 1500)
    }

    @Test("an end that came while the Mac slept is old news")
    func endedAsleep() async throws {
        let speaker = try await playing()
        speaker.rest()
        receiver.loaded?.state = "IDLE"
        receiver.loaded?.idleReason = "FINISHED"
        speaker.wake()
        #expect(await eventually { speaker.status.phase == .endedUnheard })
    }

    @Test("someone else's episode while the Mac slept is not ours")
    func takenAsleep() async throws {
        let speaker = try await playing()
        speaker.rest()
        receiver.loadFromElsewhere(Self.id)
        speaker.wake()
        #expect(await eventually { speaker.status.phase == .taken })
    }

    @Test("a speaker that nobody answers for cannot be connected to")
    func unreachable() async {
        receiver.isGone = true
        await #expect(throws: CastFailure.closed("no route")) { try await speaker("mac", .impatient).connect() }
        (receiver.isGone, receiver.isSilent) = (false, true)
        await #expect(throws: CastFailure.closed("silent")) { try await speaker("mac", .impatient).connect() }
    }

    @Test("what a speaker says of itself in Bonjour")
    func record() {
        func kind(_ abilities: String?) -> SpeakerDevice.Kind? {
            CastSpeakers.device(["id": "1", "fn": "Kitchen", "ca": abilities].compactMapValues(\.self))?.kind
        }
        #expect(kind("199172") == .speaker)
        #expect(kind("199204") == .group)
        #expect(kind("463365") == .tv)
        #expect(kind(nil) == .speaker)
        #expect(CastSpeakers.device(["id": "1", "md": "Google Nest Mini"])?.name == "Google Nest Mini")
        #expect(CastSpeakers.device(["fn": "Kitchen"]) == nil)
    }
}
