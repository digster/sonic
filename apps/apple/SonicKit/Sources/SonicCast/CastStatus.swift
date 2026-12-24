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
        let duration: Double?
        let title: String?
        let note: OwnerNote?

        private enum Key: String, CodingKey { case contentId, duration, metadata, customData }
        private enum About: String, CodingKey { case title }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            contentId = try? values.decode(String.self, forKey: .contentId)
            duration = try? values.decode(Double.self, forKey: .duration)
            title = try? values.nestedContainer(keyedBy: About.self, forKey: .metadata)
                .decode(String.self, forKey: .title)
            note = try? values.decode(OwnerNote.self, forKey: .customData)
        }
    }

    struct Item: Decodable {
        let itemId: Int
        let note: OwnerNote?

        private enum Key: String, CodingKey { case itemId, customData }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            itemId = try values.decode(Int.self, forKey: .itemId)
            note = try? values.decode(OwnerNote.self, forKey: .customData)
        }
    }

    let mediaSessionId: Int
    /// `IDLE`, `PLAYING`, `PAUSED`, `BUFFERING` or `LOADING`.
    let playerState: String
    /// Why it is idle: `FINISHED`, `ERROR`, `CANCELLED` or `INTERRUPTED`.
    let idleReason: String?
    let currentTime: Double?
    let playbackRate: Double?
    let currentItemId: Int?
    let media: Media?
    let items: [Item]?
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
