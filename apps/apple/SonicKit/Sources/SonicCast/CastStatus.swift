import Foundation

// What a speaker answers, as far as Sonic reads it. Speakers leave out what has not
// changed, and other apps put what they like into the free fields, so everything is
// optional and what cannot be read counts as missing.

/// The start of every message: what kind it is, and which request it answers.
struct CastEnvelope: Decodable {
    let type: String
    /// 0 or missing when nobody asked.
    let requestId: Int?
    /// Why a request failed; for the log.
    let reason: String?
    let detailedErrorCode: Int?
}

/// What runs on the speaker, and how loud it is.
struct ReceiverStatus: Decodable, Equatable {
    struct App: Decodable, Equatable {
        let appId: String
        let displayName: String?
        let sessionId: String
        /// Where messages for the app go.
        let transportId: String?
        let isIdleScreen: Bool?
    }

    struct Volume: Decodable, Equatable {
        let level: Double?
        let muted: Bool?
    }

    let applications: [App]?
    let volume: Volume?
}

struct ReceiverStatusMessage: Decodable {
    let status: ReceiverStatus
}

/// How the episode on the speaker is doing.
struct MediaStatus: Decodable {
    struct Media: Decodable {
        let contentId: String?
        let contentUrl: String?
        let contentType: String?
        let duration: Double?
        let title: String?
        let note: OwnerNote?

        private enum Key: String, CodingKey { case contentId, contentUrl, contentType, duration, metadata, customData }
        private enum About: String, CodingKey { case title }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            contentId = try? values.decode(String.self, forKey: .contentId)
            contentUrl = try? values.decode(String.self, forKey: .contentUrl)
            contentType = try? values.decode(String.self, forKey: .contentType)
            duration = try? values.decode(Double.self, forKey: .duration)
            title = try? values.nestedContainer(keyedBy: About.self, forKey: .metadata)
                .decode(String.self, forKey: .title)
            note = try? values.decode(OwnerNote.self, forKey: .customData)
        }
    }

    struct Item: Decodable {
        let itemId: Int
        let media: Media?
    }

    /// What goes on beside the state itself.
    struct Extended: Decodable {
        let playerState: String?
    }

    let mediaSessionId: Int
    /// `IDLE`, `PLAYING`, `PAUSED` or `BUFFERING`, by the speaker's word.
    private let playerState: String
    /// `LOADING`, while an episode is on its way: the state itself is "idle" then, at 0 seconds.
    private let extendedStatus: Extended?
    /// Why it is idle: `FINISHED`, `ERROR`, `CANCELLED` or `INTERRUPTED`.
    let idleReason: String?
    let currentTime: Double?
    let playbackRate: Double?
    let currentItemId: Int?
    let media: Media?
    let items: [Item]?

    enum State: Equatable {
        case loading, buffering, playing, paused, finished, failed, stopped
    }

    /// The state with everything that belongs to it. Idle is said of an episode that is on
    /// its way, at its end, broken or stopped alike.
    var state: State {
        switch playerState {
        case "PLAYING": .playing
        case "PAUSED": .paused
        case "IDLE" where extendedStatus?.playerState == "LOADING": .loading
        case "IDLE" where idleReason == "FINISHED": .finished
        case "IDLE" where idleReason == "ERROR": .failed
        case "IDLE": .stopped
        case "LOADING": .loading
        default: .buffering
        }
    }

    /// Who looks after the episode, if this status says: the last device that put its name
    /// into the queue ahead of it (`CastSpeaker.takeOver`), else the one that loaded it.
    var note: OwnerNote? {
        if let items, let current = items.firstIndex(where: { $0.itemId == currentItemId }), current > 0,
            let note = items[current - 1].media?.note
        {
            return note
        }
        return media?.note
    }

    /// Nothing is there, and nothing is coming.
    var isIdle: Bool { [.finished, .failed, .stopped].contains(state) }
    /// Whether `currentTime` is a place in the episode.
    var hasPlace: Bool { !isIdle && state != .loading }
}

struct MediaStatusMessage: Decodable {
    /// One at most; none when nothing is loaded.
    let status: [MediaStatus]
}

/// The note Sonic leaves with an episode on a speaker: which of the owner's devices
/// looks after it. Two devices can be connected to one speaker and hear the same, so
/// without it both would record the listening, and both go on with their own Up Next.
/// The phone reads and writes the same field (`CastSpeakers.kt`).
struct OwnerNote: Decodable, Equatable {
    static let key = "sonicOwner"

    let sonicOwner: String
}
