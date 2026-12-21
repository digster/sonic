import Foundation
import SonicModel
import SwiftData

/// Where an episode's chapters came from (`ChapterSet.source`).
public enum ChapterSource: String, Sendable {
    /// The podcast:chapters file the feed names: preferred, it is the richer of the two.
    case json
    /// Chapters inside the audio file, read by the player.
    case embedded
    /// Looked for and none found; looked for again after `ChapterCodec.retryAfterMs`.
    case none
}

/// Chapters to and from JSON: the publisher's podcast:chapters files, and
/// Sonic's own compact encoding for the cache. The phone's `ChapterCodec`.
public enum ChapterCodec {
    /// An episode found without chapters is looked at again after a day.
    public static let retryAfterMs: Int64 = 86_400_000

    /// Reads a podcast:chapters file (github.com/Podcastindex-org/podcast-namespace,
    /// "chapters.md"): `{"version": "1.2.0", "chapters": [{"startTime": 0,
    /// "title": "…", "img": "…", "url": "…", "toc": true}]}`. Start times are
    /// seconds and may have fractions. Chapters with `"toc": false` only change
    /// the artwork and are left out. Links and images are kept only when they
    /// are web addresses. An unreadable file has no chapters.
    public static func parsePodcastChapters(_ data: Data) -> [Chapter] {
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            let items = root["chapters"] as? [Any]
        else { return [] }
        let chapters = items.compactMap { item -> Chapter? in
            guard let item = item as? [String: Any] else { return nil }
            if let toc = item["toc"] as? NSNumber, Self.isBoolean(toc), !toc.boolValue { return nil }
            guard let start = item["startTime"] as? NSNumber, !Self.isBoolean(start) else { return nil }
            let seconds = start.doubleValue
            guard seconds.isFinite else { return nil }
            return Chapter(
                startMs: Int64((seconds * 1000).rounded()),
                title: text(item["title"]),
                url: text(item["url"]).flatMap(webOnly),
                imageURL: text(item["img"]).flatMap(webOnly))
        }
        return Chapters.tidy(chapters)
    }

    /// Sonic's cache encoding: an array of `{"s": startMs, "t": title, "u": url, "i": image}`.
    public static func encode(_ chapters: [Chapter]) -> String {
        let array: [[String: Any]] = chapters.map { chapter in
            var item: [String: Any] = ["s": chapter.startMs]
            if let title = chapter.title { item["t"] = title }
            if let url = chapter.url { item["u"] = url }
            if let image = chapter.imageURL { item["i"] = image }
            return item
        }
        guard let data = try? JSONSerialization.data(withJSONObject: array, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ json: String) -> [Chapter] {
        guard let items = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else {
            return []
        }
        return items.compactMap { item in
            guard let start = (item["s"] as? NSNumber)?.int64Value else { return nil }
            return Chapter(startMs: start, title: text(item["t"]), url: text(item["u"]), imageURL: text(item["i"]))
        }
    }

    /// A string member, trimmed; nil when missing, blank or not a string.
    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func webOnly(_ address: String) -> String? {
        let lowered = address.prefix(8).lowercased()
        return lowered.hasPrefix("https://") || lowered.hasPrefix("http://") ? address : nil
    }

    /// JSONSerialization gives booleans as NSNumbers too; tell them apart.
    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}

// MARK: - The store's side

extension LibraryStore {
    /// The cached chapter set of an episode, as plain values.
    func chapterSet(
        showID: String, guid: String
    ) throws -> (source: ChapterSource, chapters: [Chapter], fetchedAt: Int64)? {
        guard let set = try chapterRow(showID, guid), let source = ChapterSource(rawValue: set.source) else {
            return nil
        }
        return (source, ChapterCodec.decode(set.chaptersJSON), set.fetchedAt)
    }

    /// Stores an episode's chapters (or that it has none), replacing what was cached.
    func saveChapters(showID: String, guid: String, source: ChapterSource, chapters: [Chapter], now: Int64) throws {
        let json = ChapterCodec.encode(chapters)
        try saving {
            if let row = try chapterRow(showID, guid) {
                row.source = source.rawValue
                row.chaptersJSON = json
                row.fetchedAt = now
            } else {
                modelContext.insert(
                    ChapterSet(
                        showID: showID, episodeGuid: guid, source: source.rawValue, chaptersJSON: json, fetchedAt: now))
            }
        }
    }

    private func chapterRow(_ showID: String, _ guid: String) throws -> ChapterSet? {
        var descriptor = FetchDescriptor<ChapterSet>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}

// MARK: - The library's side

extension Library {
    /// An episode's chapters as cached; empty when none are known yet.
    public func chapters(of ref: EpisodeRef) async -> [Chapter] {
        (try? await store.chapterSet(showID: ref.showID, guid: ref.guid))?.chapters ?? []
    }

    /// Makes sure an episode's chapters file has been read: fetched once and
    /// cached; a file that failed or had none is fetched again after a day.
    /// Returns the chapters known afterwards (embedded ones included).
    public func ensureChapters(of ref: EpisodeRef, from address: String?) async -> [Chapter] {
        let cached = try? await store.chapterSet(showID: ref.showID, guid: ref.guid)
        let now = clock.now().millisecondsSinceEpoch
        switch cached?.source {
        case .json?, .embedded?:
            return cached?.chapters ?? []
        case .none?:
            if let cached, now - cached.fetchedAt < ChapterCodec.retryAfterMs { return [] }
        case nil:
            break
        }
        guard let address, let url = FeedAddress.normalise(address) else { return cached?.chapters ?? [] }

        var chapters: [Chapter] = []
        do {
            if case .fetched(let fetched) = try await transport.fetch(url, etag: nil, lastModified: nil) {
                chapters = ChapterCodec.parsePodcastChapters(Data(fetched.bytes))
            }
        } catch {
            SonicLog.player.info(
                "chapters of \(ref.description, privacy: .public) not read: \(error.message, privacy: .public)")
        }
        // Embedded chapters saved meanwhile stay unless the file gave some.
        if chapters.isEmpty, let current = try? await store.chapterSet(showID: ref.showID, guid: ref.guid),
            current.source == .embedded
        {
            return current.chapters
        }
        try? await store.saveChapters(
            showID: ref.showID, guid: ref.guid, source: chapters.isEmpty ? .none : .json, chapters: chapters, now: now)
        return chapters
    }

    /// Keeps the chapters found inside the audio file, unless the publisher's
    /// chapters file gave some (it is the richer of the two).
    public func saveEmbeddedChapters(_ chapters: [Chapter], of ref: EpisodeRef) async {
        let tidy = Chapters.tidy(chapters)
        guard !tidy.isEmpty else { return }
        if let cached = try? await store.chapterSet(showID: ref.showID, guid: ref.guid), cached.source == .json,
            !cached.chapters.isEmpty
        {
            return
        }
        try? await store.saveChapters(
            showID: ref.showID, guid: ref.guid, source: .embedded, chapters: tidy,
            now: clock.now().millisecondsSinceEpoch)
    }
}
