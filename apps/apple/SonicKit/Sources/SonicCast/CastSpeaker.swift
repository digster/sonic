import Foundation
import SonicModel
import SonicPlayback

/// A Google Cast speaker, or a group of them, that playback goes to.
///
/// It plays with Google's own receiver app (the Default Media Receiver, as the phone
/// does), started when there is something to play: until then what the speaker was
/// playing goes on. What real speakers taught (docs/casting-from-the-mac.md):
///
/// - They speak up when something changes, and playing on is no change. The place is
///   the last they gave plus the time gone by, for as long as they are heard at all.
/// - A command's effect can take 20 seconds. Until it is answered, the state is what
///   was asked for.
/// - Anyone may command them: a voice, a touch, another device. Their word counts.
@MainActor
final class CastSpeaker: Speaker {
    /// Google's Default Media Receiver.
    static let app = "CC1AD845"

    var onChange: (@MainActor () -> Void)?
    private(set) var playing: SpeakerMediaPlaying?
    /// The same as the speaker has it: only the first status tells all of it.
    private var whole: MediaStatus.Media?
    private(set) var volume: Double = 0
    private(set) var isMuted = false

    private let dial: @MainActor () -> any CastLink
    private let owner: String
    private let timings: CastTimings
    private var client: CastClient?

    /// The receiver app as it runs now; nil when another does, or none.
    private var running: ReceiverStatus.App?
    /// The other app that has the speaker.
    private var busyWith: String?
    /// The last word on what is loaded, and when it came.
    private var media: MediaStatus?
    private var mediaAt = ContinuousClock.now
    /// Where our episode is; nil while there is none on the speaker.
    private var session: Session?
    /// Every run of the app counts its media sessions from 1, so the number alone tells little.
    private struct Session: Equatable {
        let run: String
        let id: Int
    }
    /// How fast it goes on, as a part of the speed it says. A Nest Mini that was asked for
    /// 1.5× went at 1.2×, which over an episode comes to minutes.
    private var pace = 1.0
    /// Asks how far it is, while it plays.
    private var asking: Task<Void, Never>?
    /// Given with the first status only, and then left out.
    private var duration: Double?
    private var note: OwnerNote?
    /// The last place that was known, for when the speaker no longer says.
    private var place = 0.0
    private var hasFailed = false
    private var isTaken = false
    private var isTakingOver = false
    private var volumesOnTheirWay = 0
    private var volumeToSend: [String: Any]?

    /// What was asked for and not answered yet, each with the number of its command:
    /// the answer to an older one changes nothing.
    private var wantedPlace: (value: Double, command: Int)?
    private var wantedPlay: (value: Bool, command: Int)?
    private var commands = 0

    /// The connection is there. While it is not, an episode counts as waiting for data.
    private var isReachable = true
    /// It was gone since the episode was last heard of.
    private var hadGap = false
    private var isLost = false
    private var isClosed = false
    private var recovering: Task<Void, Never>?

    /// `dial` makes a new line to the speaker; `owner` names this Mac in the note that
    /// goes with an episode.
    init(owner: String, timings: CastTimings = CastTimings(), dial: @escaping @MainActor () -> any CastLink) {
        self.owner = owner
        self.timings = timings
        self.dial = dial
    }

    // MARK: - Connecting

    /// Connects and finds out what the speaker is doing.
    func connect() async throws {
        try await establish()
        guard let media, let id = media.media?.contentId, let ref = SpeakerMedia.ref(of: id),
            !media.isIdle
        else { return }
        whole = media.media
        playing = SpeakerMediaPlaying(
            ref: ref, status: status(of: media), rate: rate(of: media), isOurs: note?.sonicOwner == owner)
    }

    private func establish() async throws {
        let client = CastClient(dial(), timings: timings)
        self.client = client
        // This connection has said hello to nobody yet.
        (running, media) = (nil, nil)
        client.onEvent = { [weak self, weak client] event in
            guard let self, let client, client === self.client else { return }
            self.handle(event)
        }
        try await client.open()
        try await client.ask(["type": "GET_STATUS"], .receiver, to: CastClient.receiver)
        guard let transport = running?.transportId else { return }
        try await client.ask(["type": "GET_STATUS"], .media, to: transport)
    }

    /// Starts the receiver app, unless it runs already.
    private func start(_ client: CastClient) async throws -> ReceiverStatus.App {
        if let running, running.transportId != nil { return running }
        try await client.ask(
            ["type": "LAUNCH", "appId": Self.app], .receiver, to: CastClient.receiver, within: timings.fetching)
        guard let running, running.transportId != nil else { throw CastFailure.refused("the app did not start") }
        return running
    }

    // MARK: - What the speaker says

    private func handle(_ event: CastClient.Event) {
        switch event {
        case .receiver(let status): receiverChanged(status)
        case .media(let status): mediaChanged(status)
        case .appClosed(let transport):
            if transport == running?.transportId { running = nil }
        case .closed(let reason):
            SonicLog.cast.info("the speaker is out of reach: \(reason, privacy: .public)")
            // While it is being got back, the attempt sees to it.
            guard isReachable else { return }
            unreachable()
            recover()
        }
        onChange?()
    }

    private func receiverChanged(_ status: ReceiverStatus) {
        if volumesOnTheirWay == 0 {
            volume = status.volume?.level ?? volume
            isMuted = status.volume?.muted ?? isMuted
        }
        let app = status.applications?.first { $0.appId == Self.app }
        let other = app == nil ? status.applications?.first { $0.isIdleScreen != true } : nil
        busyWith = other.map { $0.displayName ?? "Another app" }
        if app?.sessionId != running?.sessionId || app?.transportId != running?.transportId {
            keepPlace()
            media = nil  // another run of the app knows nothing of it
            if let transport = app?.transportId { client?.connect(to: transport) }
        }
        running = app
        if other != nil, session != nil { isTaken = true }
    }

    private func mediaChanged(_ status: MediaStatus?) {
        keepPlace()
        guard let status, let running else {
            media = nil
            return
        }
        let its = Session(run: running.sessionId, id: status.mediaSessionId)
        if let session, its != session {
            // The end of what was there before ours, or something that took our place.
            if !status.isIdle { isTaken = true }
            return
        }
        if status.mediaSessionId != media?.mediaSessionId, session == nil { (duration, note) = (nil, nil) }
        learnPace(from: media, to: status)
        media = status
        mediaAt = .now
        duration = status.media?.duration.flatMap { $0 > 0 ? $0 : nil } ?? duration
        note = status.note ?? note
        askWhilePlaying()
        if session != nil, !status.isIdle {
            hadGap = false
            if !isTakingOver, let note, note.sonicOwner != owner { isTaken = true }
        }
    }

    private func keepPlace() {
        if session != nil, let media, media.hasPlace { place = currentPlace(of: media) }
    }

    /// The place now. A speaker that is not heard is not taken at its word for longer
    /// than it may be silent: after a night's sleep the Mac knows nothing.
    private func currentPlace(of media: MediaStatus) -> Double {
        let said = media.currentTime ?? place
        guard media.state == .playing else { return said }
        let known = max(mediaAt, client?.lastHeard ?? mediaAt) + timings.silence
        let since = mediaAt.duration(to: min(.now, known))
        return min(said + since.seconds * rate(of: media) * pace, duration ?? .infinity)
    }

    /// Two places with nothing but playing between them tell how fast it goes.
    private func learnPace(from last: MediaStatus?, to now: MediaStatus) {
        guard let last, last.playbackRate == now.playbackRate else {
            pace = 1
            return
        }
        guard last.state == .playing, now.state == .playing, wantedPlace == nil, let from = last.currentTime,
            let to = now.currentTime
        else { return }
        let took = mediaAt.duration(to: .now)
        // Over a short time its own delays count for too much; and a jump is no pace.
        guard took >= timings.asking / 2 else { return }
        let measured = (to - from) / (took.seconds * rate(of: now))
        if (0.4...1.2).contains(measured) { pace = min(1, measured) }
    }

    private func askWhilePlaying() {
        guard session != nil, !isTaken, media?.state == .playing else {
            asking?.cancel()
            asking = nil
            return
        }
        guard asking == nil else { return }
        asking = Task { [weak self, timings] in
            while !Task.isCancelled {
                try? await Task.sleep(for: timings.asking)
                guard !Task.isCancelled, let self, let client = self.client, let transport = self.running?.transportId
                else { continue }
                client.send(["type": "GET_STATUS"], .media, to: transport) { _ in }  // comes as an event
            }
        }
    }

    /// A paused speaker may say that it plays at speed 0.
    private func rate(of media: MediaStatus) -> Double { media.playbackRate.flatMap { $0 > 0 ? $0 : nil } ?? 1 }

    var status: SpeakerStatus {
        if isTaken { return SpeakerStatus(.taken, position: place, duration: duration) }
        if isLost { return SpeakerStatus(.lost, position: place, duration: duration) }
        if hasFailed { return SpeakerStatus(.failed, position: place, duration: duration) }
        let here = wantedPlace?.value ?? place
        guard isReachable else { return SpeakerStatus(.buffering, position: here, duration: duration) }
        // `media` is only ever ours once there is a session.
        guard session != nil, let media else { return SpeakerStatus(.idle, position: here, duration: duration) }
        return status(of: media)
    }

    private func status(of media: MediaStatus) -> SpeakerStatus {
        var phase: SpeakerStatus.Phase =
            switch media.state {
            case .playing: .playing
            case .paused: .paused
            case .loading, .buffering: .buffering
            case .finished: hadGap ? .endedUnheard : .ended
            case .failed: .failed
            case .stopped: .idle
            }
        if phase == .playing || phase == .paused {
            if let wish = wantedPlay { phase = wish.value ? .playing : .paused }
            if wantedPlace != nil, phase == .playing { phase = .buffering }
        }
        let here = wantedPlace?.value ?? (media.hasPlace ? currentPlace(of: media) : place)
        return SpeakerStatus(phase, position: here, duration: duration)
    }

    // MARK: - Commands

    func load(_ episode: SpeakerMedia, startAt: Double, play: Bool, rate: Double) async {
        (hasFailed, isTaken, hadGap) = (false, false, false)
        (playing, session, media) = (nil, nil, nil)
        (wantedPlace, wantedPlay) = (nil, nil)
        (place, duration, note, pace) = (startAt, nil, nil, 1)
        // One that is out of reach just now gets it as soon as it is back.
        while !isReachable, !isLost, !isClosed { try? await Task.sleep(for: timings.retry / 4) }
        guard let client else {
            hasFailed = !isLost
            return
        }
        do {
            let app = try await start(client)
            guard let transport = app.transportId else { return }
            // `contentId` names the episode, `contentUrl` is where its sound is.
            var about: [String: Any] = ["metadataType": 3]
            about["title"] = episode.title
            about["artist"] = episode.show
            if let artwork = episode.artworkURL { about["images"] = [["url": artwork]] }
            let answer = try await client.ask(
                [
                    "type": "LOAD", "sessionId": app.sessionId, "autoplay": play, "currentTime": startAt,
                    "playbackRate": rate,
                    "media": [
                        "contentId": episode.id, "contentUrl": episode.url.absoluteString,
                        "contentType": episode.type, "streamType": "BUFFERED", "metadata": about,
                        "customData": [OwnerNote.key: owner],
                    ],
                ], .media, to: transport, within: timings.fetching)
            let status = try JSONDecoder().decode(MediaStatusMessage.self, from: answer).status.first
            guard let status else { throw CastFailure.refused("nothing is loaded") }
            session = Session(run: app.sessionId, id: status.mediaSessionId)
            // "Playing" may have come already, with the answer or ahead of it, when the episode
            // was not known to be ours; the speaker says nothing more while it plays.
            askWhilePlaying()
        } catch CastFailure.replaced {
            // By a load of ours, whose answer counts, or by someone else's, whose status will.
        } catch {
            SonicLog.cast.warning("the speaker did not take the episode: \(String(describing: error))")
            hasFailed = true
        }
    }

    func play() { set(plays: true, "PLAY") }
    func pause() { set(plays: false, "PAUSE") }

    private func set(plays: Bool, _ type: String) {
        guard session != nil else { return }
        commands += 1
        let command = commands
        wantedPlay = (plays, command)
        send(type) { if $0.wantedPlay?.command == command { $0.wantedPlay = nil } }
    }

    func seek(to seconds: Double) {
        guard session != nil else { return }
        commands += 1
        let command = commands
        place = seconds
        wantedPlace = (seconds, command)
        send("SEEK", ["currentTime": seconds], within: timings.fetching) {
            if $0.wantedPlace?.command == command { $0.wantedPlace = nil }
        }
    }

    func setRate(_ rate: Double) { send("SET_PLAYBACK_RATE", ["playbackRate": rate]) }

    func takeOver() async {
        guard let media, let client, let running, let transport = running.transportId else { return }
        session = Session(run: running.sessionId, id: media.mediaSessionId)
        playing = nil
        askWhilePlaying()
        guard note?.sonicOwner != owner else { return }  // left here by this Mac
        guard let episode = whole, let item = media.currentItemId else { return }
        isTakingOver = true
        defer { isTakingOver = false }
        // A second entry for the episode goes into the queue ahead of it, with our name. It is
        // never played, and everyone is told of it. Nothing smaller will do: a new note on the
        // entry that is there is taken by a real speaker and then shown to nobody.
        var entry: [String: Any] = [
            "contentId": episode.contentId ?? "", "streamType": "BUFFERED",
            "contentType": episode.contentType ?? SpeakerMedia.defaultType, "customData": [OwnerNote.key: owner],
        ]
        entry["contentUrl"] = episode.contentUrl
        do {
            try await client.ask(
                [
                    "type": "QUEUE_INSERT", "mediaSessionId": media.mediaSessionId, "insertBefore": item,
                    "items": [["media": entry]],
                ], .media, to: transport)
        } catch {
            SonicLog.cast.warning("the other device could not be told: \(String(describing: error))")
        }
        // Whoever looked after it before, it is ours by the listener's wish.
        note = OwnerNote(sonicOwner: owner)
    }

    /// Sends a command about our episode; `after` runs once it is answered, or was in vain.
    private func send(
        _ type: String, _ more: [String: Any] = [:], within limit: Duration? = nil,
        after: @escaping @MainActor (CastSpeaker) -> Void = { _ in }
    ) {
        guard let client, let transport = running?.transportId, let session else {
            after(self)
            return
        }
        let body = more.merging(["type": type, "mediaSessionId": session.id]) { $1 }
        client.send(body, .media, to: transport, within: limit) { [weak self] answer in
            // Replaced: another of its kind followed at once.
            if case .failure(let error) = answer, error as? CastFailure != .replaced {
                SonicLog.cast.warning(
                    "\(type, privacy: .public) failed on the speaker: \(String(describing: error))")
            }
            guard let self else { return }
            after(self)
            self.onChange?()
        }
    }

    /// A speaker that is muted is heard again when its level is set; so it is shown at once.
    func setVolume(_ volume: Double) {
        self.volume = min(1, max(0, volume))
        isMuted = false
        volumeToSend = ["level": self.volume]
        sendVolume()
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        // A level that is still waiting goes first: it would undo this.
        if let waiting = volumeToSend, waiting["level"] != nil { sendNow(waiting) }
        volumeToSend = ["muted": muted]
        sendVolume()
    }

    /// One at a time, and then the newest: a slider that is dragged moves dozens of
    /// times a second. What the speaker says meanwhile is older than what was asked.
    private func sendVolume() {
        guard volumesOnTheirWay == 0, let next = volumeToSend else { return }
        volumeToSend = nil
        sendNow(next)
    }

    private func sendNow(_ volume: [String: Any]) {
        guard let client else { return }
        volumesOnTheirWay += 1
        client.send(["type": "SET_VOLUME", "volume": volume], .receiver, to: CastClient.receiver) { [weak self] _ in
            guard let self else { return }
            self.volumesOnTheirWay -= 1
            self.sendVolume()
        }
    }

    // MARK: - Losing it, and getting it back

    private func unreachable() {
        keepPlace()
        (isReachable, hadGap) = (false, true)
        client = nil
    }

    /// Tries to get the speaker back; `isLost` when it stays away.
    private func recover() {
        guard !isClosed, !isLost else { return }
        recovering?.cancel()
        recovering = Task { [weak self, timings] in
            // Only the time awake counts: right after sleep the network is not there yet.
            let clock = SuspendingClock()
            let start = clock.now
            while !Task.isCancelled {
                guard let self, !self.isClosed else { return }
                do {
                    try await self.establish()
                    guard !Task.isCancelled else { return }
                    self.isBack()
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self.client = nil
                }
                if start.duration(to: clock.now) > timings.patience { break }
                try? await Task.sleep(for: timings.retry, clock: clock)
            }
            guard let self, !Task.isCancelled else { return }
            SonicLog.cast.warning("the speaker stays out of reach")
            self.isLost = true
            self.onChange?()
        }
    }

    private func isBack() {
        SonicLog.cast.info("the speaker is back")
        isReachable = true
        (wantedPlace, wantedPlay) = (nil, nil)
        // Whether what is on it now is still ours, `mediaChanged` has found out already.
        onChange?()
    }

    func rest() {
        guard !isClosed, client != nil else { return }
        let old = client
        unreachable()
        old?.close()
        onChange?()
    }

    func wake() {
        guard !isClosed, !isLost, client == nil else { return }
        recover()
    }

    func close(stopping: Bool) {
        guard !isClosed else { return }
        keepPlace()
        isClosed = true
        onChange = nil
        recovering?.cancel()
        asking?.cancel()
        guard let client else { return }
        self.client = nil
        guard stopping, session != nil, media != nil, !isTaken, let running else {
            client.close()
            return
        }
        Task {
            // Ends the app, so the speaker is silent and shows nothing of Sonic's.
            _ = try? await client.ask(
                ["type": "STOP", "sessionId": running.sessionId], .receiver, to: CastClient.receiver,
                within: .seconds(3))
            client.close()
        }
    }

    // MARK: - The list

    /// What the speaker is busy with, for the list.
    var activity: SpeakerActivity? {
        if let media, !media.isIdle, let id = media.media?.contentId {
            guard SpeakerMedia.ref(of: id) != nil else { return .app(media.media?.title ?? "Another app") }
            return .episode(title: media.media?.title, isPlaying: media.state != .paused)
        }
        return busyWith.map(SpeakerActivity.app)
    }
}

extension Duration {
    /// In seconds, fractions included.
    var seconds: Double {
        let (whole, atto) = components
        return Double(whole) + Double(atto) / 1e18
    }
}
