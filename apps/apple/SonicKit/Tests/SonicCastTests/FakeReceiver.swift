import Foundation
import SonicPlayback

@testable import SonicCast

/// A Cast speaker in memory. It answers as a real one was seen to: several devices can be
/// connected, all of them hear every change, and what has not changed is left out.
@MainActor
final class FakeReceiver {
    struct Loaded {
        var id: Int
        var media: [String: Any]
        var state: String
        var idleReason: String?
        var time: Double
        var rate: Double
        /// What was put into the queue ahead of it, the first first.
        var before: [[String: Any]] = []
        /// How fast it really goes, at the speed asked for: real ones fall short of theirs.
        var pace = 1.0
        var since = ContinuousClock.now
        /// Where it is by now, while it plays.
        var place: Double { time + since.duration(to: .now).seconds * rate * pace }
    }

    private(set) var links: [FakeLink] = []
    /// Every command, as "type", in the order they came; questions and greetings left out.
    private(set) var commands: [String] = []
    /// The body of the last command of each type.
    private(set) var bodies: [String: [String: Any]] = [:]
    var app: (id: String, name: String, session: String)?
    var loaded: Loaded?
    var volume = 0.4
    var isMuted = false
    /// A speaker whose plug is pulled: nothing is answered, and nobody is told.
    var isSilent = false
    /// Nobody can connect.
    var isGone = false
    /// What a `LOAD` comes to.
    var refusesToLoad = false
    var answersLoadsEarly = true
    /// It takes the episode, and then cannot play it.
    var loadsToError = false
    /// The episode is on its way until `answerHeld`.
    var holdsArrival = false
    /// Commands that get no answer until `answerHeld`.
    var holds: Set<String> = []
    private(set) var asksForStatus = 0
    private var held: [() -> Void] = []
    /// Each run of the app counts from 1 again.
    private var sessions = 0
    private var runs = 0

    func link() -> FakeLink {
        let link = FakeLink(self)
        links.append(link)
        return link
    }

    /// Answers what was held back: all of it, or the first `count`.
    func answerHeld(_ count: Int = .max) {
        holds = []
        holdsArrival = false
        let now = held.prefix(count)
        held = Array(held.dropFirst(count))
        now.forEach { $0() }
    }

    /// Every connection breaks.
    func hangUp() { links.forEach { $0.breakOff("reset") } }

    // MARK: - From others

    /// Something happens on the speaker that no device here asked for.
    func change(_ body: (inout Loaded) -> Void) {
        guard var now = loaded else { return }
        body(&now)
        loaded = now
        tellMedia()
        if now.state == "IDLE" { loaded = nil }
    }

    func open(app name: String?, id: String = "OTHER") {
        loaded = nil
        runs += 1
        sessions = 0
        app = name.map { (id, $0, "run-\(runs)") }
        tellReceiver()
    }

    /// Another device's episode, as the phone puts one there; `note` names the phone.
    func loadFromElsewhere(
        _ id: String, title: String = "From the phone", at time: Double = 0, state: String = "PLAYING",
        note: String? = "phone"
    ) {
        if app?.id != CastSpeaker.app { open(app: "Default Media Receiver", id: CastSpeaker.app) }
        sessions += 1
        var media: [String: Any] = ["contentId": id, "duration": 2700.0, "metadata": ["title": title]]
        if let note { media["customData"] = ["sonicOwner": note] }
        loaded = Loaded(id: sessions, media: media, state: state, time: time, rate: 1)
        tellMedia(whole: true)
    }

    // MARK: - From here

    func received(_ message: CastMessage, from link: FakeLink) {
        guard !isSilent,
            let body = try? JSONSerialization.jsonObject(with: Data(message.payload.utf8)) as? [String: Any],
            let type = body["type"] as? String
        else { return }
        switch type {
        case "CONNECT":
            link.hellos.insert(message.destination)
            return
        case "CLOSE":
            link.hasSaidGoodbye = true
            return
        case "PING":
            link.deliver(["type": "PONG"], .heartbeat, from: message.destination)
            return
        case "PONG": return
        case "GET_STATUS": break
        default:
            commands.append(type)
            bodies[type] = body
        }
        let answer = { [self] in self.answer(type, body, message, link) }
        if holds.contains(type) { held.append(answer) } else { answer() }
    }

    private func answer(_ type: String, _ body: [String: Any], _ message: CastMessage, _ link: FakeLink) {
        let request = body["requestId"] as? Int ?? 0
        if message.namespace == CastClient.Channel.receiver.rawValue {
            switch type {
            case "LAUNCH":
                runs += 1
                sessions = 0
                loaded = nil
                app = (body["appId"] as? String ?? "", "Default Media Receiver", "run-\(runs)")
            case "STOP":
                loaded = nil
                app = nil
            case "SET_VOLUME":
                let wanted = body["volume"] as? [String: Any]
                if let level = wanted?["level"] as? Double {
                    // A real one makes itself heard again when its level is set.
                    (volume, isMuted) = (level, false)
                }
                isMuted = wanted?["muted"] as? Bool ?? isMuted
            default: break
            }
            tellReceiver(asker: link, request)
            return
        }
        // An app talks to nobody that has not said hello.
        guard let app, link.hellos.contains(transport(of: app)), message.destination == transport(of: app)
        else { return }
        if type == "GET_STATUS" {
            asksForStatus += 1
            if var now = loaded, now.state == "PLAYING" {
                (now.time, now.since) = (now.place, .now)
                loaded = now
            }
            link.deliver(
                [
                    "type": "MEDIA_STATUS", "requestId": request,
                    "status": loaded.map { [status($0, whole: true)] } ?? [],
                ],
                .media, from: transport(of: app))
            return
        }
        if type == "LOAD" {
            guard !refusesToLoad else {
                link.deliver(
                    ["type": "LOAD_FAILED", "requestId": request, "detailedErrorCode": 104], .media,
                    from: transport(of: app))
                return
            }
            if var old = loaded {
                (old.state, old.idleReason) = ("IDLE", "INTERRUPTED")
                loaded = old
                tellMedia()
            }
            sessions += 1
            var media = body["media"] as? [String: Any] ?? [:]
            media["duration"] = 2700.0
            var its = Loaded(
                id: sessions, media: media, state: "LOADING", time: 0, rate: body["playbackRate"] as? Double ?? 1)
            // A real one answers before it has the episode when its app has just started, and
            // then says "idle", at 0 seconds, with the loading beside it.
            loaded = its
            if answersLoadsEarly { tellMedia(asker: link, request, whole: true) }
            its.state = body["autoplay"] as? Bool == false ? "PAUSED" : "PLAYING"
            its.time = body["currentTime"] as? Double ?? 0
            if loadsToError { (its.state, its.idleReason) = ("IDLE", "ERROR") }
            let arrived = { [self] in
                guard loaded?.id == its.id else { return }
                loaded = its
                tellMedia(asker: answersLoadsEarly ? nil : link, answersLoadsEarly ? 0 : request, whole: true)
            }
            if holdsArrival { held.append(arrived) } else { arrived() }
            return
        }
        guard var now = loaded, now.id == body["mediaSessionId"] as? Int else {
            link.deliver(
                ["type": "INVALID_REQUEST", "requestId": request, "reason": "INVALID_MEDIA_SESSION_ID"], .media,
                from: transport(of: app))
            return
        }
        switch type {
        case "PLAY": now.state = "PLAYING"
        case "PAUSE": now.state = "PAUSED"
        case "SEEK": now.time = body["currentTime"] as? Double ?? now.time
        case "SET_PLAYBACK_RATE": now.rate = body["playbackRate"] as? Double ?? now.rate
        case "QUEUE_INSERT":
            now.before += (body["items"] as? [[String: Any]] ?? []).compactMap { $0["media"] as? [String: Any] }
            loaded = now
            // Told to everyone with the whole queue. (A new note on an entry that is there
            // already, `QUEUE_UPDATE`, is accepted and then shown to nobody.)
            tellMedia(asker: link, request, whole: true)
            return
        default: break
        }
        loaded = now
        tellMedia(asker: link, request)
    }

    // MARK: - Telling

    private func transport(of app: (id: String, name: String, session: String)) -> String { "web-\(app.session)" }

    private func tellReceiver(asker: FakeLink? = nil, _ request: Int = 0) {
        guard !isSilent else { return }
        var status: [String: Any] = ["volume": ["level": volume, "muted": isMuted]]
        if let app {
            status["applications"] = [
                [
                    "appId": app.id, "displayName": app.name, "sessionId": app.session,
                    "transportId": transport(of: app), "isIdleScreen": false,
                ]
            ]
        }
        for link in links {
            link.deliver(
                ["type": "RECEIVER_STATUS", "requestId": link === asker ? request : 0, "status": status], .receiver,
                from: CastClient.receiver)
        }
    }

    private func tellMedia(asker: FakeLink? = nil, _ request: Int = 0, whole: Bool = false) {
        guard !isSilent, let app, let loaded else { return }
        for link in links where link.hellos.contains(transport(of: app)) {
            link.deliver(
                [
                    // To everyone alike: a device reads the numbers of others' requests too.
                    "type": "MEDIA_STATUS", "requestId": request,
                    "status": [status(loaded, whole: whole)],
                ], .media, from: transport(of: app))
        }
    }

    private func status(_ loaded: Loaded, whole: Bool) -> [String: Any] {
        var status: [String: Any] = [
            "mediaSessionId": loaded.id, "playerState": loaded.state == "LOADING" ? "IDLE" : loaded.state,
            "currentTime": loaded.time,
            "playbackRate": loaded.rate, "currentItemId": 100,
        ]
        status["idleReason"] = loaded.idleReason
        if loaded.state == "LOADING" {
            status["extendedStatus"] = ["playerState": "LOADING", "mediaSessionId": loaded.id]
        }
        if whole {
            status["media"] = loaded.media
            status["items"] =
                loaded.before.enumerated().map { ["itemId": $0.offset + 101, "media": $0.element] as [String: Any] }
                + [["itemId": 100, "media": loaded.media]]
        }
        return status
    }
}

/// The line to a `FakeReceiver`. Everything arrives a moment later, as over a network,
/// and in two pieces.
@MainActor
final class FakeLink: CastLink {
    var onEvent: (@MainActor (CastLinkEvent) -> Void)?
    var hellos: Set<String> = []
    var hasSaidGoodbye = false
    private(set) var isOver = false
    /// Weak: what is still on its way when a test is over arrives nowhere.
    private weak var receiver: FakeReceiver?
    private var reader = CastMessageReader()

    init(_ receiver: FakeReceiver) { self.receiver = receiver }

    func open() {
        later { [self] in receiver?.isGone != false ? breakOff("no route") : onEvent?(.opened) }
    }

    func send(_ data: Data) {
        guard !isOver, let messages = try? reader.read(data) else { return }
        later { [self] in messages.forEach { receiver?.received($0, from: self) } }
    }

    func close() { isOver = true }

    func breakOff(_ reason: String) {
        guard !isOver else { return }
        isOver = true
        onEvent?(.closed(reason))
    }

    func deliver(_ body: [String: Any], _ channel: CastClient.Channel, from source: String) {
        guard !isOver, let json = try? JSONSerialization.data(withJSONObject: body) else { return }
        let frame = CastMessage(
            source: source, destination: "*", namespace: channel.rawValue,
            payload: String(decoding: json, as: UTF8.self)
        ).frame
        let half = frame.count / 2
        later { [self] in
            guard !isOver else { return }
            onEvent?(.received(frame.prefix(half)))
            onEvent?(.received(frame.dropFirst(half)))
        }
    }

    private var queue: [@MainActor () -> Void] = []

    /// In the order they were given, as a network delivers.
    private func later(_ body: @escaping @MainActor () -> Void) {
        queue.append(body)
        guard queue.count == 1 else { return }
        Task {
            while let next = queue.first {
                await Task.yield()
                next()
                queue.removeFirst()
            }
        }
    }
}

extension CastTimings {
    /// For tests in which everything is answered. The limits are far off, so a slow
    /// machine does not run into them.
    static let hurried = CastTimings(
        heartbeat: .milliseconds(20), silence: .seconds(4), answer: .seconds(4), fetching: .seconds(4),
        retry: .milliseconds(20), patience: .seconds(4))
    /// For tests of what happens at the limits.
    static let impatient = CastTimings(
        heartbeat: .milliseconds(20), silence: .milliseconds(150), answer: .milliseconds(300),
        fetching: .milliseconds(300), retry: .milliseconds(20), patience: .milliseconds(300))
}

/// Waits until `condition` holds, for five seconds at most; true when it does. A shorter
/// `limit` is for what is not expected to come.
@MainActor
func eventually(within limit: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let start = ContinuousClock.now
    while !condition() {
        guard start.duration(to: .now) < limit else { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}
