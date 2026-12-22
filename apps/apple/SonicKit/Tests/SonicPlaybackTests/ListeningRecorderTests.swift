import SonicModel
import Testing

@testable import SonicPlayback

/// The recorder's rules, as the phone's `PlaybackRecorderTest` checks them.
@Suite("Listening recorder")
struct ListeningRecorderTests {
    let ref = EpisodeRef(showID: "show", guid: "a")
    let t0 = Instant(millisecondsSinceEpoch: 1_800_000_000_000)

    private func at(_ seconds: Int64) -> Instant { t0.adding(milliseconds: seconds * 1000) }

    @Test("a stretch of 10 seconds or more becomes history; the pause saves the place")
    func stretch() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        #expect(recorder.playingChanged(true, position: 60, duration: 2700, now: at(0)).isEmpty)
        let effects = recorder.playingChanged(false, position: 80.9, duration: 2700, now: at(20))
        #expect(
            effects == [
                .recordListening(ref, startedAt: at(0), listenedSec: 20, completed: false),
                .saveProgress(ref, positionSec: 80, durationSec: 2700, played: false),
            ])
    }

    @Test("a stretch shorter than 10 seconds is not history, but the place is saved")
    func shortStretch() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        _ = recorder.playingChanged(true, position: 0, duration: nil, now: at(0))
        #expect(
            recorder.playingChanged(false, position: 9, duration: nil, now: at(9))
                == [.saveProgress(ref, positionSec: 9, durationSec: nil, played: false)])
    }

    @Test("ticks save only while a stretch is open")
    func ticks() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        #expect(recorder.tick(position: 5, duration: 100).isEmpty)
        _ = recorder.playingChanged(true, position: 5, duration: 100, now: at(0))
        #expect(
            recorder.tick(position: 20, duration: 100) == [
                .saveProgress(ref, positionSec: 20, durationSec: 100, played: false)
            ])
    }

    @Test("a seek is saved at once, even while paused, but not once the episode ended")
    func seeks() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        #expect(
            recorder.seeked(position: 300, duration: 2700)
                == [.saveProgress(ref, positionSec: 300, durationSec: 2700, played: false)])
        _ = recorder.ended(duration: 2700, now: at(0))
        #expect(recorder.seeked(position: 10, duration: 2700).isEmpty)
    }

    @Test("the end marks the episode played and closes the stretch as completed, once")
    func end() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        _ = recorder.playingChanged(true, position: 2600, duration: 2700, now: at(0))
        #expect(
            recorder.ended(duration: 2700.4, now: at(100))
                == [
                    .recordListening(ref, startedAt: at(0), listenedSec: 100, completed: true),
                    .saveProgress(ref, positionSec: 0, durationSec: 2700, played: true),
                ])
        #expect(recorder.ended(duration: 2700, now: at(101)).isEmpty)
        // The engine's stop after the end, and leaving, keep it played.
        #expect(recorder.playingChanged(false, position: 2700, duration: 2700, now: at(101)).isEmpty)
        #expect(recorder.leaving(position: 2700, duration: 2700, now: at(102)).isEmpty)
    }

    @Test("playing again after the end makes it unplayed again from where it plays")
    func replay() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        _ = recorder.ended(duration: 100, now: at(0))
        _ = recorder.playingChanged(true, position: 0, duration: 100, now: at(1))
        #expect(
            recorder.playingChanged(false, position: 30, duration: 100, now: at(31))
                == [
                    .recordListening(ref, startedAt: at(1), listenedSec: 30, completed: false),
                    .saveProgress(ref, positionSec: 30, durationSec: 100, played: false),
                ])
    }

    @Test("leaving closes the stretch and saves the place, then records nothing more")
    func leaving() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        _ = recorder.playingChanged(true, position: 0, duration: nil, now: at(0))
        #expect(
            recorder.leaving(position: 45, duration: nil, now: at(45))
                == [
                    .recordListening(ref, startedAt: at(0), listenedSec: 45, completed: false),
                    .saveProgress(ref, positionSec: 45, durationSec: nil, played: false),
                ])
        #expect(recorder.episode == nil)
        #expect(recorder.seeked(position: 1, duration: nil).isEmpty)
    }

    @Test("leaving an episode that is not playing saves nothing: its place is already saved, or untouched")
    func leavingPaused() {
        var recorder = ListeningRecorder()
        recorder.started(ref)
        #expect(recorder.leaving(position: 600, duration: 2700, now: at(5)).isEmpty)
        recorder.started(ref)
        _ = recorder.playingChanged(true, position: 0, duration: nil, now: at(0))
        _ = recorder.playingChanged(false, position: 30, duration: nil, now: at(30))
        #expect(recorder.leaving(position: 30, duration: nil, now: at(90)).isEmpty)
    }

    @Test("speeds are clamped to 0.5× to 3× in steps of 0.1")
    func speeds() {
        #expect(Speed.clamped(1.25) == 1.3)
        #expect(Speed.clamped(0.1) == 0.5)
        #expect(Speed.clamped(9) == 3)
        #expect(Speed.clamped(.nan) == 1)
        #expect(Speed.clamped(1.2) == 1.2)
    }

    @Test("the sleep timer fades over its last 10 seconds")
    func fade() {
        #expect(SleepTimer.volume(secondsLeft: 60) == 1)
        #expect(SleepTimer.volume(secondsLeft: 5) == 0.5)
        #expect(SleepTimer.volume(secondsLeft: 0) == 0)
        let timer = SleepTimer(.minutes(15), now: t0)
        #expect(timer.remaining(now: at(60)) == 840)
        #expect(timer.remaining(now: at(2000)) == 0)
        #expect(SleepTimer(.endOfEpisode, now: t0).remaining(now: t0) == nil)
    }
}
