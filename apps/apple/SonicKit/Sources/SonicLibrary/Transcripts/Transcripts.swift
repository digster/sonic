import Foundation
import SonicFeed
import SonicModel
import SwiftData

/// What asking for an episode's transcript came to.
public enum TranscriptResult: Sendable, Equatable {
    case found([TranscriptParagraph])
    /// The feed names none, or nothing in it could be read. Not `none`, which an
    /// optional result would take for nil.
    case missing
    /// It could not be fetched, for this reason; asking again may work.
    case failed(String)
}

extension [TranscriptParagraph] {
    /// The paragraph being said at `seconds`; nil before the first, and in a transcript without times.
    public func index(at seconds: Double) -> Int? {
        let position = Int64((seconds * 1000).rounded())
        return lastIndex { paragraph in paragraph.startMs.map { $0 <= position } ?? false }
    }
}

/// Sonic's own encoding of a transcript for the cache.
enum TranscriptCodec {
    private struct Item: Codable {
        let s: Int64?
        let w: String?
        let t: String
    }

    static func encode(_ paragraphs: [TranscriptParagraph]) throws -> Data {
        try JSONEncoder().encode(paragraphs.map { Item(s: $0.startMs, w: $0.speaker, t: $0.text) })
    }

    static func decode(_ data: Data) -> [TranscriptParagraph]? {
        try? JSONDecoder().decode([Item].self, from: data).map {
            TranscriptParagraph(startMs: $0.s, speaker: $0.w, text: $0.t)
        }
    }
}

extension EpisodeTranscript: AssignsChanges {
    /// The address of a transcript that Sonic made on this Mac: no feed names it, and no
    /// feed takes it away. This Mac sends it to Drive.
    static let madeHere = "sonic:made-here"
    /// The same, made on another device: it comes from Drive and is never sent back, as an
    /// old copy would take the place of a new one there.
    static let madeElsewhere = "sonic:made-elsewhere"

    /// Whether Sonic made it, rather than the publisher.
    public var isMade: Bool { Self.isMade(url) }

    static func isMade(_ url: String) -> Bool { url == madeHere || url == madeElsewhere }

    /// One episode's row, if its feed names a transcript.
    public static func withKey(_ ref: EpisodeRef) -> FetchDescriptor<EpisodeTranscript> {
        let (showID, guid) = (ref.showID, ref.guid)
        var descriptor = FetchDescriptor<EpisodeTranscript>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }
}

extension LibraryStore {
    /// Keeps which transcript each of a feed's episodes has. One that is in another
    /// file now is read again when it is next opened. Call it inside `saving`.
    func storeTranscripts(of showID: String, from feed: Feed) throws {
        var known: [ExactString: EpisodeTranscript] = [:]
        for row in try transcripts(of: showID) { known[ExactString(row.episodeGuid)] = row }
        for item in feed.items {
            let key = ExactString(item.key)
            guard let url = TranscriptReader.choose(item.transcripts) else {
                // In the feed, without one: it has been taken away.
                if let row = known[key], !row.isMade { modelContext.delete(row) }
                continue
            }
            if let row = known[key] {
                if !row.url.exactlyEquals(url) {
                    row.url = url
                    row.paragraphs = nil
                }
            } else {
                modelContext.insert(EpisodeTranscript(showID: showID, episodeGuid: item.key, url: url))
            }
        }
    }

    /// Lets a show's transcripts go, but for those Sonic made: they cannot be fetched again,
    /// and stay with their digests. Call it inside `saving`.
    func removeTranscripts(of showID: String) throws {
        for row in try transcripts(of: showID) where !row.isMade { modelContext.delete(row) }
    }

    private func transcripts(of showID: String) throws -> [EpisodeTranscript] {
        try modelContext.fetch(FetchDescriptor<EpisodeTranscript>(predicate: #Predicate { $0.showID == showID }))
    }

    func transcript(_ ref: EpisodeRef) throws -> (url: String, paragraphs: Data?)? {
        try modelContext.fetch(EpisodeTranscript.withKey(ref)).first.map { ($0.url, $0.paragraphs) }
    }

    /// Keeps what the file at `url` said, unless the feed names another by now.
    func saveTranscript(_ paragraphs: Data, from url: String, of ref: EpisodeRef) throws {
        guard let row = try modelContext.fetch(EpisodeTranscript.withKey(ref)).first, row.url.exactlyEquals(url)
        else { return }
        try saving { row.paragraphs = paragraphs }
    }
}

extension Library {
    /// An episode's transcript, from the file its feed names. It is fetched when it
    /// is first opened, and kept, so it is there offline and in an instant after that.
    public func transcript(of ref: EpisodeRef) async -> TranscriptResult {
        guard let known = try? await store.transcript(ref) else { return .missing }
        if let paragraphs = known.paragraphs.flatMap(TranscriptCodec.decode) {
            return .found(EpisodeTranscript.isMade(known.url) ? await inTime(paragraphs, of: ref) : paragraphs)
        }
        if known.url == EpisodeTranscript.madeElsewhere { return await madeTranscript(of: ref) }
        let bytes: [UInt8]
        do {
            guard case .fetched(let fetched) = try await transport.fetch(known.url, etag: nil, lastModified: nil)
            else { return .missing }
            bytes = fetched.bytes
        } catch {
            SonicLog.player.warning(
                "transcript of \(ref.description, privacy: .public) not fetched: \(error.message, privacy: .public)")
            return .failed(error.message)
        }
        guard let paragraphs = TranscriptReader.read(String(decoding: bytes, as: UTF8.self)) else {
            SonicLog.player.warning("nothing to read in the transcript of \(ref.description, privacy: .public)")
            return .missing
        }
        if let data = try? TranscriptCodec.encode(paragraphs) {
            try? await store.saveTranscript(data, from: known.url, of: ref)
        }
        return .found(paragraphs)
    }
}
