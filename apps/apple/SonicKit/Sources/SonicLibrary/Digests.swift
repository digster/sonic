import CryptoKit
import Foundation
import SonicModel
import SonicSync
import SwiftData

// Digests (digests.json) and the transcripts that come with them: what Sonic makes of
// episodes by listening to them. `SonicDigest` makes them; here they are kept and synced.

/// Digests and transcripts as Drive has them (schema/README.md, "Digests and transcripts").
enum DigestFiles {
    /// The name of the file with an episode's transcript. A guid can be an address of any
    /// length, so its hash stands in the name.
    static func transcriptName(of ref: EpisodeRef) -> String {
        let hash = SHA256.hash(data: Data("\(ref.showID)\n\(ref.guid)".utf8))
        return "transcripts-" + hash.prefix(16).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    /// The file itself. The same transcript gives the same bytes: its header has the time
    /// of the transcript, not of writing it.
    static func transcript(
        _ paragraphs: [TranscriptParagraph], of ref: EpisodeRef, audioMs: Int64, changedAt: Int64, generatedBy: String
    ) -> [UInt8] {
        let time = JSONValue.string(Instant(millisecondsSinceEpoch: changedAt).canonical)
        let episode = JSONObject([
            ("podcastId", .string(ref.showID)), ("episodeGuid", .string(ref.guid)), ("changedAt", time),
            ("audioMs", .number(.of(audioMs))),
            (
                "paragraphs",
                .array(
                    paragraphs.map {
                        .object(
                            JSONObject([("startMs", .number(.of($0.startMs ?? 0))), ("text", .string($0.text))]))
                    })
            ),
        ])
        let document = JSONObject([
            ("schemaVersion", .number(.of(1))), ("updatedAt", time), ("generatedBy", .string(generatedBy)),
            ("episodes", .array([.object(episode)])), ("removed", .array([])),
        ])
        return Array(Normalise.write(.transcripts, document).utf8)
    }

    /// What a transcript's file says of `ref`; nil when it is none, or of another episode.
    static func paragraphs(_ bytes: [UInt8], of ref: EpisodeRef) -> [TranscriptParagraph]? {
        let checked = Validator.validate(.transcripts, bytes: bytes)
        guard checked.outcome == .valid,
            let episode = (checked.document?.array("episodes") ?? []).compactMap(\.objectValue)
                .first(where: { SyncRecords.ref($0) == ref })
        else { return nil }
        return (episode.array("paragraphs") ?? []).compactMap(\.objectValue).compactMap { paragraph in
            paragraph.string("text").map {
                TranscriptParagraph(startMs: SyncRecords.whole(paragraph, "startMs"), speaker: nil, text: $0)
            }
        }
    }

    /// A digest as a record. `title` and texts are cut to what the contract allows.
    static func record(_ digest: EpisodeDigest, of ref: EpisodeRef, changedAt: Int64) -> JSONObject {
        func text(_ value: String, _ limit: Int) -> JSONValue {
            .string(String(String.UnicodeScalarView(value.unicodeScalars.prefix(limit))))
        }
        var record = JSONObject([
            ("podcastId", .string(ref.showID)), ("episodeGuid", .string(ref.guid)),
            ("changedAt", .string(Instant(millisecondsSinceEpoch: changedAt).canonical)),
            ("audioMs", .number(.of(max(1, digest.audioMs)))),
        ])
        if let summary = digest.summary, !summary.isEmpty { record["summary"] = text(summary, 4_000) }
        let points = digest.points.filter { !$0.isEmpty }
        if !points.isEmpty { record["points"] = .array(points.map { text($0, 1_000) }) }
        record["chapters"] = .array(
            digest.chapters.compactMap { chapter in
                guard let title = chapter.title, !title.isEmpty else { return nil }
                return .object(
                    JSONObject([("startMs", .number(.of(max(0, chapter.startMs)))), ("title", text(title, 200))]))
            })
        record["ads"] = .array(
            digest.ads.map {
                .object(
                    JSONObject([
                        ("startMs", .number(.of(max(0, $0.startMs)))), ("endMs", .number(.of(max(0, $0.endMs)))),
                    ]))
            })
        if digest.hasTranscript { record["hasTranscript"] = .bool(true) }
        return record
    }

    static func digest(_ record: JSONObject) -> EpisodeDigest? {
        guard let audioMs = SyncRecords.whole(record, "audioMs"), audioMs > 0 else { return nil }
        func objects(_ name: String) -> [JSONObject] { (record.array(name) ?? []).compactMap(\.objectValue) }
        return EpisodeDigest(
            audioMs: audioMs, summary: record.string("summary"),
            points: (record.array("points") ?? []).compactMap(\.stringValue),
            chapters: Chapters.tidy(
                objects("chapters").compactMap { chapter in
                    SyncRecords.whole(chapter, "startMs").map { Chapter(startMs: $0, title: chapter.string("title")) }
                }),
            ads: objects("ads").compactMap { ad in
                guard let start = SyncRecords.whole(ad, "startMs"), let end = SyncRecords.whole(ad, "endMs"),
                    end > start
                else { return nil }
                return EpisodeDigest.Ad(startMs: start, endMs: end)
            }.sorted { $0.startMs < $1.startMs },
            hasTranscript: record["hasTranscript"]?.boolValue ?? false)
    }
}

extension DigestRecord: AssignsChanges {
    convenience init(_ record: JSONObject, showID: String, episodeGuid: String) {
        self.init(showID: showID, episodeGuid: episodeGuid, changedAt: 0, recordJSON: "")
        assign(record)
    }

    func assign(_ record: JSONObject) {
        assign(\.changedAt, SyncRecords.milliseconds(record, "changedAt") ?? 0)
        assign(\.recordJSON, CanonicalJSON.write(record))
    }

    var record: JSONObject? { try? StrictJSONParser.parse(recordJSON).objectValue }

    public var digest: EpisodeDigest? { record.flatMap(DigestFiles.digest) }

    public var ref: EpisodeRef { EpisodeRef(showID: showID, guid: episodeGuid) }

    /// One episode's.
    public static func withKey(_ ref: EpisodeRef) -> FetchDescriptor<DigestRecord> {
        let (showID, guid) = (ref.showID, ref.guid)
        var descriptor = FetchDescriptor<DigestRecord>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }
}

extension LibraryStore {
    func digest(of ref: EpisodeRef) throws -> EpisodeDigest? {
        try modelContext.fetch(DigestRecord.withKey(ref)).first?.digest
    }

    /// Keeps a digest, in place of an earlier one, and its transcript unless the episode's
    /// publisher gives one: that has the speakers' names, and somebody has read it.
    func saveDigest(
        _ digest: EpisodeDigest, transcript: [TranscriptParagraph], of ref: EpisodeRef, now: Int64
    ) throws {
        let paragraphs = transcript.isEmpty ? nil : try TranscriptCodec.encode(transcript)
        let row = try modelContext.fetch(DigestRecord.withKey(ref)).first
        let known = try modelContext.fetch(EpisodeTranscript.withKey(ref)).first
        var digest = digest
        digest.hasTranscript = paragraphs != nil && known?.isMade != false
        let record = DigestFiles.record(digest, of: ref, changedAt: now)
        try saving {
            if let row {
                row.assign(record)
            } else {
                modelContext.insert(DigestRecord(record, showID: ref.showID, episodeGuid: ref.guid))
            }
            if digest.hasTranscript {
                let kept =
                    known
                    ?? EpisodeTranscript(showID: ref.showID, episodeGuid: ref.guid, url: EpisodeTranscript.madeHere)
                kept.url = EpisodeTranscript.madeHere
                kept.paragraphs = paragraphs
                if known == nil { modelContext.insert(kept) }
            } else if let known, known.isMade {
                modelContext.delete(known)
            }
            try clearRemoval(.digests, ref.showID, ref.guid)
        }
    }

    func removeDigest(of ref: EpisodeRef, now: Int64) throws {
        guard let row = try modelContext.fetch(DigestRecord.withKey(ref)).first else { return }
        let transcript = try modelContext.fetch(EpisodeTranscript.withKey(ref)).first
        try saving {
            modelContext.delete(row)
            if let transcript, transcript.isMade { modelContext.delete(transcript) }
            try markRemoved(.digests, ref.showID, ref.guid, now: now)
        }
    }

    func digestSubject(
        of ref: EpisodeRef
    ) throws -> (title: String?, show: String?, notes: String?, language: String?) {
        let episode = try episode(ref.showID, ref.guid)
        let show = try show(ref.showID)
        let cached = episode == nil ? try cachedDetails(of: ref) : nil
        return (episode?.title ?? cached?.title, show?.title ?? cached?.showTitle, episode?.showNotes, show?.language)
    }

    /// The length of the audio that was played here last, in seconds.
    func playedLength(of ref: EpisodeRef) throws -> Int64? { try progress(ref.showID, ref.guid)?.durationSec }

    func downloadsWithoutDigest() throws -> [EpisodeRef] {
        let done = DownloadState.done.rawValue
        let digested = Set(try modelContext.fetch(FetchDescriptor<DigestRecord>()).map(\.ref))
        return try modelContext.fetch(
            FetchDescriptor<Download>(
                predicate: #Predicate { $0.state == done }, sortBy: [SortDescriptor(\.requestedAt, order: .reverse)])
        )
        .map { EpisodeRef(showID: $0.showID, guid: $0.episodeGuid) }
        .filter { ref in
            guard !digested.contains(ref) else { return false }
            return try progress(ref.showID, ref.guid)?.played != true
        }
    }

    /// The digests whose transcript was made on this Mac.
    func madeTranscripts() throws -> [(ref: EpisodeRef, changedAt: Int64, audioMs: Int64)] {
        let made = EpisodeTranscript.madeHere
        let held = Set(
            try modelContext.fetch(
                FetchDescriptor<EpisodeTranscript>(predicate: #Predicate { $0.url == made && $0.paragraphs != nil })
            ).map { EpisodeRef(showID: $0.showID, guid: $0.episodeGuid) })
        guard !held.isEmpty else { return [] }
        return try modelContext.fetch(FetchDescriptor<DigestRecord>()).compactMap { row in
            guard held.contains(row.ref), SyncRecords.isValidKey(row.showID, row.episodeGuid), let digest = row.digest,
                digest.hasTranscript
            else { return nil }
            return (row.ref, row.changedAt, digest.audioMs)
        }
    }

    func madeParagraphs(of ref: EpisodeRef) throws -> [TranscriptParagraph]? {
        guard let row = try modelContext.fetch(EpisodeTranscript.withKey(ref)).first,
            row.url == EpisodeTranscript.madeHere
        else { return nil }
        return row.paragraphs.flatMap(TranscriptCodec.decode)
    }

    /// The episodes whose digests were removed lately.
    func removedDigests() throws -> [EpisodeRef] {
        let kind = Kind.digests.rawValue
        return try modelContext.fetch(FetchDescriptor<Removal>(predicate: #Predicate { $0.kind == kind }))
            .map { EpisodeRef(showID: $0.key1, guid: $0.key2) }
    }
}

extension Library {
    /// What Sonic made of an episode, here or on another device.
    public func digest(of ref: EpisodeRef) async -> EpisodeDigest? {
        try? await store.digest(of: ref)
    }

    /// Keeps what was made of an episode. Its transcript is kept too, unless the publisher gives one.
    public func saveDigest(
        _ digest: EpisodeDigest, transcript: [TranscriptParagraph], of ref: EpisodeRef
    ) async throws {
        try await store.saveDigest(
            digest, transcript: transcript, of: ref, now: clock.now().millisecondsSinceEpoch)
    }

    /// What the feed says of an episode, for whoever listens to it. `notes` is HTML.
    package func digestSubject(
        of ref: EpisodeRef
    ) async -> (title: String?, show: String?, notes: String?, language: String?) {
        (try? await store.digestSubject(of: ref)) ?? (nil, nil, nil, nil)
    }

    /// The finished downloads that have no digest, the newest first; played ones are left out.
    package func downloadsWithoutDigest() async -> [EpisodeRef] {
        (try? await store.downloadsWithoutDigest()) ?? []
    }

    /// Removes an episode's digest and the transcript made with it, on every device.
    public func removeDigest(of ref: EpisodeRef) async throws {
        try await store.removeDigest(of: ref, now: clock.now().millisecondsSinceEpoch)
    }

    /// Says how to get a transcript that another device made.
    public func fetchMadeTranscripts(
        with fetch: @escaping @Sendable (EpisodeRef) async throws -> [TranscriptParagraph]?
    ) {
        madeTranscripts.withLock { $0 = fetch }
    }

    /// A made transcript without its times, when the audio played here is known to be another
    /// than the one that was listened to.
    func inTime(_ paragraphs: [TranscriptParagraph], of ref: EpisodeRef) async -> [TranscriptParagraph] {
        guard let digest = await digest(of: ref), let length = try? await store.playedLength(of: ref),
            !digest.fits(durationMs: length * 1000)
        else { return paragraphs }
        return paragraphs.map { TranscriptParagraph(startMs: nil, speaker: $0.speaker, text: $0.text) }
    }

    /// One that another device made: fetched when it is first opened, and kept.
    func madeTranscript(of ref: EpisodeRef) async -> TranscriptResult {
        guard let fetch = madeTranscripts.withLock({ $0 }) else { return .missing }
        do {
            guard let paragraphs = try await fetch(ref), !paragraphs.isEmpty else { return .missing }
            if let data = try? TranscriptCodec.encode(paragraphs) {
                try? await store.saveTranscript(data, from: EpisodeTranscript.madeElsewhere, of: ref)
            }
            return .found(await inTime(paragraphs, of: ref))
        } catch {
            SonicLog.sync.warning(
                "transcript of \(ref.description, privacy: .public) not fetched: \(String(describing: error), privacy: .public)"
            )
            return .failed("Google Drive did not give it. Check your connection and try again.")
        }
    }
}
