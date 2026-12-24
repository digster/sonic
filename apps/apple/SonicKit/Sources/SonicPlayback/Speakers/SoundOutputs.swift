import Foundation
import Observation
import SonicModel

/// Where the sound comes out: this Mac, or a speaker in the house. It keeps the list of
/// speakers, connects, and takes the episode from one to the other.
///
/// - **Choosing a speaker** while something plays here takes it there. With nothing
///   playing here, an episode of Sonic's that is on the speaker already, from the phone
///   say, is taken over as it is; what else plays there goes on until Play is pressed.
/// - **Choosing this Mac** goes on here, and the speaker falls silent. A speaker that is
///   lost, or that something else plays on, leaves the episode waiting here, paused.
/// - **The Mac may sleep**, and Sonic may be quit: the speaker plays the episode out by
///   itself. On waking, or when Sonic opens, it is asked how far it is.
@MainActor
@Observable
public final class SoundOutputs {
    /// The speaker that playback goes to; nil for this Mac.
    public private(set) var speaker: SpeakerDevice?
    /// The one being connected to.
    public private(set) var connecting: SpeakerDevice?
    /// What is in reach, by name; as it was last known while nobody looks.
    public private(set) var found: [SpeakerDevice] = []
    /// What the ones in reach are busy with, by id.
    public private(set) var activities: [String: SpeakerActivity] = [:]
    public private(set) var search = SpeakerSearch.off
    /// Why the sound is not where it was wanted, written to be shown; cleared by the next
    /// choice, or `dismissProblem`.
    public private(set) var problem: String?
    /// The volume where the sound comes out, from 0 to 1: Sonic's own on this Mac, or the
    /// speaker's, which is everyone's who plays there.
    public var volume: Double { speaker == nil ? player.settings.volume : speakerVolume }
    public var isMuted: Bool { speaker == nil ? player.isMuted : isSpeakerMuted }
    private var speakerVolume = 0.0
    private var isSpeakerMuted = false

    /// One press of a key, as on the phone while it casts.
    public static let volumeStep = 0.05

    @ObservationIgnored private let player: Player
    @ObservationIgnored private let mac: any PlayerEngine
    @ObservationIgnored private let speakers: any Speakers
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var engine: SpeakerEngine?
    /// Counts the choices, so a speaker that answers late does not override a newer one.
    @ObservationIgnored private var choices = 0
    /// One switch after the other, each whole.
    @ObservationIgnored private var switching: Task<Void, Never>?
    /// The speakers asked what they are doing, since the list was opened.
    @ObservationIgnored private var asked: Set<String> = []
    /// Keeps macOS from slowing Sonic down while its windows are hidden and it makes no
    /// sound itself: the skips, the sleep timer and the connection need it awake.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    private enum Key {
        static let speaker = "casting.speaker"
        static let owner = "casting.owner"
    }

    /// `player` comes with this Mac's engine.
    public init(player: Player, speakers: any Speakers, defaults: UserDefaults = .standard) {
        self.player = player
        mac = player.engine
        self.speakers = speakers
        self.defaults = defaults
        speakers.onFound = { [weak self] in self?.found($0) }
        speakers.onSearch = { [weak self] in self?.search = $0 }
    }

    /// Names this Mac in the note an episode carries on a speaker. Random, made once: it
    /// only has to be the same after Sonic was quit, and another on every device.
    public static func owner(in defaults: UserDefaults = .standard) -> String {
        if let known = defaults.string(forKey: Key.owner) { return known }
        let made = UUID().uuidString.lowercased()
        defaults.set(made, forKey: Key.owner)
        return made
    }

    // MARK: - The list

    /// Looks for speakers, and at what they are doing, until `stopLooking`.
    public func startLooking() {
        asked = []
        speakers.startLooking()
    }

    public func stopLooking() { speakers.stopLooking() }

    private func found(_ devices: [SpeakerDevice]) {
        found = devices
        for device in devices where asked.insert(device.id).inserted {
            Task { activities[device.id] = await speakers.activity(of: device.id) }
        }
    }

    // MARK: - Choosing

    /// Plays on `device` from now on.
    public func choose(_ device: SpeakerDevice) async {
        guard device.id != (connecting ?? speaker)?.id else { return }
        choices += 1
        let choice = choices
        problem = nil
        // From one speaker to another, playback stays with the first until the second is there.
        connecting = device
        do {
            let speaker = try await speakers.connect(to: device.id)
            guard choice == choices else {
                speaker.close(stopping: false)
                return
            }
            await inTurn { await self.go(to: speaker, device) }
        } catch {
            SonicLog.cast.warning("could not connect to the speaker: \(String(describing: error))")
            guard choice == choices else { return }
            problem = "“\(device.name)” did not answer."
        }
        if choice == choices { connecting = nil }
    }

    /// Back to this Mac, where an episode that is playing goes on.
    public func chooseMac() async {
        choices += 1
        connecting = nil
        problem = nil
        await inTurn { await self.backHere(goesOn: true, stopping: true) }
    }

    /// Picks up the episode that was left playing on a speaker when Sonic was quit, if it
    /// still is. To be called once the player has its last episode back.
    public func resume() async {
        guard let saved = defaults.data(forKey: Key.speaker),
            let device = try? JSONDecoder().decode(SpeakerDevice.self, from: saved), speaker == nil
        else { return }
        choices += 1
        let choice = choices
        defer { if choice == choices { connecting = nil } }
        guard let speaker = try? await speakers.connect(to: device.id) else { return forget() }
        // Something else may be there by now, or have been chosen here.
        guard choice == choices, !player.isPlaying, speaker.playing?.isOurs == true else {
            speaker.close(stopping: false)
            if choice == choices { forget() }
            return
        }
        await inTurn { await self.go(to: speaker, device) }
    }

    private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let before = switching
        let next = Task {
            await before?.value
            await work()
        }
        switching = next
        await next.value
    }

    private func go(to next: any Speaker, _ device: SpeakerDevice) async {
        let old = engine
        let new = SpeakerEngine(next)
        new.onGone = { [weak self, weak new] phase in
            guard let self, let new else { return }
            self.gone(new, device, phase)
        }
        new.onSpeakerChange = { [weak self, weak new] in
            guard let self, let new, new === self.engine else { return }
            self.readVolume(of: new.speaker)
        }
        // While something plays here, that is what the listener wants to hear there.
        var isTakenOver = false
        if !player.isPlaying, let playing = next.playing { isTakenOver = await player.takeOver(playing, on: new) }
        if !isTakenOver { await player.move(to: new, goesOn: true) }
        old?.speaker.close(stopping: true)
        engine = new
        speaker = device
        activities[device.id] = nil
        readVolume(of: next)
        defaults.set(try? JSONEncoder().encode(device), forKey: Key.speaker)
        if activity == nil {
            // The Mac itself may sleep: the owner wants it to.
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "An episode plays on a speaker")
        }
    }

    private func backHere(goesOn: Bool, stopping: Bool) async {
        guard let old = engine else { return }
        await player.move(to: mac, goesOn: goesOn)
        old.speaker.close(stopping: stopping)
        engine = nil
        speaker = nil
        forget()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// The speaker was lost, or something else plays there: the episode waits here, so a
    /// Mac that nobody listens to does not start to talk.
    private func gone(_ lost: SpeakerEngine, _ device: SpeakerDevice, _ phase: SpeakerStatus.Phase) {
        Task {
            await inTurn {
                guard lost === self.engine else { return }
                await self.backHere(goesOn: false, stopping: false)
                self.problem =
                    phase == .lost
                    ? "“\(device.name)” is out of reach. The episode waits here."
                    : "Something else plays on “\(device.name)” now. The episode waits here."
            }
        }
    }

    private func forget() { defaults.removeObject(forKey: Key.speaker) }

    public func dismissProblem() { problem = nil }

    // MARK: - Volume

    /// Sets the volume where the sound comes out; it is heard again if it was muted.
    public func setVolume(_ volume: Double) {
        let volume = min(1, max(0, volume))
        guard let engine else { return player.setVolume(volume) }
        (speakerVolume, isSpeakerMuted) = (volume, false)
        engine.speaker.setVolume(volume)
    }

    /// A step louder, or quieter when negative, on a whole step.
    public func changeVolume(bySteps steps: Int) {
        let step = Self.volumeStep
        // From silence, up starts at the bottom rather than where it was before.
        let now = isMuted ? 0 : volume
        setVolume(((now / step).rounded() + Double(steps)) * step)
    }

    public func setMuted(_ muted: Bool) {
        guard let engine else { return player.setMuted(muted) }
        isSpeakerMuted = muted
        engine.speaker.setMuted(muted)
    }

    /// Nothing is to be heard, by mute or by the slider at its end.
    public var isSilent: Bool { isMuted || volume <= 0 }

    /// What the volume's icon does. With the slider at its end there is nothing to go
    /// back to, so it starts in the middle here, and low on a speaker, which can be loud.
    public func toggleMute() {
        guard isSilent else { return setMuted(true) }
        if volume > 0 { setMuted(false) } else { setVolume(speaker == nil ? 0.5 : 0.1) }
    }

    private func readVolume(of speaker: any Speaker) {
        if speakerVolume != speaker.volume { speakerVolume = speaker.volume }
        if isSpeakerMuted != speaker.isMuted { isSpeakerMuted = speaker.isMuted }
    }

    // MARK: - The chosen speaker

    /// The Mac goes to sleep; the speaker plays on.
    public func rest() { engine?.speaker.rest() }

    /// The Mac is awake again, and the speaker is asked how far it is.
    public func wake() { engine?.speaker.wake() }

    /// Sonic is being quit; the speaker plays on, and `resume` finds it again.
    public func leave() { engine?.speaker.close(stopping: false) }
}
