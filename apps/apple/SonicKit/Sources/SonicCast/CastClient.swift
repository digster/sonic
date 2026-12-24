import Foundation
import SonicModel

/// How long things may take. The tests have a hurried one.
struct CastTimings {
    /// A question is sent this often, and answered at once by a speaker that is there.
    var heartbeat: Duration = .seconds(5)
    /// Without a word for this long the speaker counts as gone.
    var silence: Duration = .seconds(15)
    /// Connecting, and the answer to most commands.
    var answer: Duration = .seconds(15)
    /// Loading and jumping: the speaker fetches anew through all the publisher's
    /// redirects, which took up to 20 seconds on a real one.
    var fetching: Duration = .seconds(40)
    /// How often a speaker that plays is asked how far it is.
    var asking: Duration = .seconds(5)
    /// Between two attempts to get a lost speaker back.
    var retry: Duration = .seconds(2)
    /// How long a lost speaker is tried for, counting only the time the Mac is awake.
    var patience: Duration = .seconds(45)
}

/// Why a command came to nothing.
enum CastFailure: Error, Equatable {
    case closed(String)
    case noAnswer
    /// The speaker's own word for it: `LOAD_FAILED`, `INVALID_PLAYER_STATE`…
    case refused(String)
    /// Another command took its place.
    case replaced
}

/// One connection to a speaker: it keeps it alive, matches answers to questions, and
/// passes on what the speaker says by itself.
@MainActor
final class CastClient {
    enum Event {
        case receiver(ReceiverStatus)
        case media(MediaStatus?)
        /// The app that messages went to has gone.
        case appClosed(transport: String)
        /// The connection is over; nothing follows.
        case closed(String)
    }

    enum Channel: String {
        case connection = "urn:x-cast:com.google.cast.tp.connection"
        case heartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
        case receiver = "urn:x-cast:com.google.cast.receiver"
        case media = "urn:x-cast:com.google.cast.media"
    }

    /// The speaker itself, as opposed to an app on it.
    static let receiver = "receiver-0"

    var onEvent: (@MainActor (Event) -> Void)?
    /// When the speaker was last heard, on a clock that goes on while the Mac sleeps.
    private(set) var lastHeard = ContinuousClock.now

    private let link: any CastLink
    private let timings: CastTimings
    /// Names this connection to the speaker, which knows its senders by it.
    private let sender = "sender-\(UUID().uuidString.lowercased().prefix(8))"
    private var reader = CastMessageReader()
    /// Starts anywhere: a speaker tells everyone about a change with the number of whoever
    /// asked for it, and if all counted from 1, one device would take another's answer for its own.
    private var lastRequest = Int.random(in: 1...1_000_000_000)
    typealias Answer = @MainActor (Result<Data, any Error>) -> Void
    private var waiting: [Int: Answer] = [:]
    private var opening: CheckedContinuation<Void, any Error>?
    private var beating: Task<Void, Never>?
    private var isOver = false

    init(_ link: any CastLink, timings: CastTimings) {
        self.link = link
        self.timings = timings
    }

    /// Connects, and returns once the speaker can be talked to.
    func open() async throws {
        link.onEvent = { [weak self] event in self?.handle(event) }
        let limit = Task { [weak self, timings] in
            try await Task.sleep(for: timings.answer)
            self?.end("no answer")
        }
        defer { limit.cancel() }
        try await withCheckedThrowingContinuation { continuation in
            opening = continuation
            link.open()
        }
        connect(to: Self.receiver)
        beating = Task { [weak self, timings] in
            while !Task.isCancelled {
                try? await Task.sleep(for: timings.heartbeat)
                guard let self, !Task.isCancelled else { return }
                self.beat()
            }
        }
    }

    /// Lets the speaker go. What it plays, it goes on playing.
    func close() {
        guard !isOver else { return }
        onEvent = nil
        post(["type": "CLOSE"], .connection, to: Self.receiver)
        end("closed here")
    }

    /// Says hello to an app, which answers nobody that has not.
    func connect(to destination: String) {
        post(["type": "CONNECT", "origin": [:]], .connection, to: destination)
    }

    /// Sends a command or a question, and returns the message that answers it.
    @discardableResult
    func ask(
        _ body: [String: Any], _ channel: Channel, to destination: String, within limit: Duration? = nil
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            send(body, channel, to: destination, within: limit) { continuation.resume(with: $0) }
        }
    }

    /// The same without waiting: it is on its way when this returns, so commands given one
    /// after the other arrive in that order. `answered` is called once.
    func send(
        _ body: [String: Any], _ channel: Channel, to destination: String, within limit: Duration? = nil,
        answered: @escaping Answer
    ) {
        guard !isOver else { return answered(.failure(CastFailure.closed("already"))) }
        lastRequest += 1
        let request = lastRequest
        let timeout = Task { [weak self, limit = limit ?? timings.answer] in
            try await Task.sleep(for: limit)
            self?.waiting.removeValue(forKey: request)?(.failure(CastFailure.noAnswer))
        }
        waiting[request] = {
            timeout.cancel()
            answered($0)
        }
        post(body.merging(["requestId": request]) { $1 }, channel, to: destination)
    }

    private func post(_ body: [String: Any], _ channel: Channel, to destination: String) {
        // Only what is written here goes in, so it is always valid JSON.
        guard let json = try? JSONSerialization.data(withJSONObject: body) else { return }
        let message = CastMessage(
            source: sender, destination: destination, namespace: channel.rawValue,
            payload: String(decoding: json, as: UTF8.self))
        link.send(message.frame)
    }

    /// The connection can be dead without anyone having said so: after the Mac slept,
    /// or when the speaker's plug was pulled.
    private func beat() {
        if lastHeard.duration(to: .now) > timings.silence {
            end("silent")
        } else {
            post(["type": "PING"], .heartbeat, to: Self.receiver)
        }
    }

    private func handle(_ event: CastLinkEvent) {
        switch event {
        case .opened:
            lastHeard = .now
            opening?.resume()
            opening = nil
        case .received(let data):
            lastHeard = .now
            do {
                for message in try reader.read(data) where !isOver { handle(message) }
            } catch {
                end("not a speaker's answer")
            }
        case .closed(let reason): end(reason)
        }
    }

    private func handle(_ message: CastMessage) {
        let json = Data(message.payload.utf8)
        guard let channel = Channel(rawValue: message.namespace),
            let envelope = try? JSONDecoder().decode(CastEnvelope.self, from: json)
        else { return }
        // First what it says, then who asked: a command's answer is the state it led to.
        switch (channel, envelope.type) {
        case (.heartbeat, "PING"): post(["type": "PONG"], .heartbeat, to: message.source)
        case (.connection, "CLOSE"):
            if message.source == Self.receiver {
                end("closed by the speaker")
            } else {
                onEvent?(.appClosed(transport: message.source))
            }
        case (.receiver, "RECEIVER_STATUS"):
            if let status = try? JSONDecoder().decode(ReceiverStatusMessage.self, from: json) {
                onEvent?(.receiver(status.status))
            }
        case (.media, "MEDIA_STATUS"):
            if let status = try? JSONDecoder().decode(MediaStatusMessage.self, from: json) {
                onEvent?(.media(status.status.first))
            }
        default: break
        }
        guard let request = envelope.requestId, let asker = waiting.removeValue(forKey: request) else { return }
        switch envelope.type {
        case "RECEIVER_STATUS", "MEDIA_STATUS": asker(.success(json))
        case "LOAD_CANCELLED": asker(.failure(CastFailure.replaced))
        default:
            let why = [envelope.type, envelope.reason, envelope.detailedErrorCode.map(String.init)]
            asker(.failure(CastFailure.refused(why.compactMap(\.self).joined(separator: " "))))
        }
    }

    private func end(_ reason: String) {
        guard !isOver else { return }
        isOver = true
        beating?.cancel()
        link.close()
        opening?.resume(throwing: CastFailure.closed(reason))
        opening = nil
        let askers = waiting.values
        waiting = [:]
        askers.forEach { $0(.failure(CastFailure.closed(reason))) }
        onEvent?(.closed(reason))
        onEvent = nil
    }
}
