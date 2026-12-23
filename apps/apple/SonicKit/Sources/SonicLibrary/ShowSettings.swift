import Foundation
import SonicModel
import SwiftData

/// A show's own settings, which sync with its subscription (`settings` in
/// subscriptions.json). Nil means "as on this device": the speed chosen last,
/// no skips, what Settings says. The phone's `ShowSettings`.
public struct ShowSettings: Sendable, Equatable {
    /// 0.5 to 3.
    public var playbackSpeed: Double?
    /// Seconds skipped at the start of an episode, up to `longestSkip`.
    public var skipIntroSec: Int64?
    /// Seconds skipped at its end.
    public var skipOutroSec: Int64?
    /// An `AutoDownload` value, or one a newer version wrote, which is kept.
    public var autoDownload: String?
    /// The phone's; the Mac does not notify, and keeps what is set there.
    public var notifyNewEpisodes: Bool?
    /// Words by which chapters are skipped (`ChapterSkips`), in the order they were added.
    public var skipChapters: [String]

    /// The contract's limit, in seconds.
    public static let longestSkip: Int64 = 600

    public init(
        playbackSpeed: Double? = nil, skipIntroSec: Int64? = nil, skipOutroSec: Int64? = nil,
        autoDownload: String? = nil, notifyNewEpisodes: Bool? = nil, skipChapters: [String] = []
    ) {
        self.playbackSpeed = playbackSpeed
        self.skipIntroSec = skipIntroSec
        self.skipOutroSec = skipOutroSec
        self.autoDownload = autoDownload
        self.notifyNewEpisodes = notifyNewEpisodes
        self.skipChapters = skipChapters
    }

    public init(_ show: Show) {
        self.init(
            playbackSpeed: show.playbackSpeed, skipIntroSec: show.skipIntroSec, skipOutroSec: show.skipOutroSec,
            autoDownload: show.autoDownload, notifyNewEpisodes: show.notifyNewEpisodes,
            skipChapters: SyncRecords.skipChapters(in: show.extrasJSON))
    }

    /// The settings as the contract takes them: within its limits, a speed on a
    /// tenth, and a skip of nothing left out. A file outside them is refused whole.
    var normalised: ShowSettings {
        func skip(_ seconds: Int64?) -> Int64? {
            seconds.map { min($0, Self.longestSkip) }.flatMap { $0 > 0 ? $0 : nil }
        }
        var result = self
        result.playbackSpeed = playbackSpeed.flatMap { speed in
            speed.isFinite ? (min(3, max(0.5, speed)) * 10).rounded() / 10 : nil
        }
        result.skipIntroSec = skip(skipIntroSec)
        result.skipOutroSec = skip(skipOutroSec)
        result.skipChapters = []
        for rule in skipChapters.compactMap(Self.chapterRule)
        where !result.skipChapters.contains(where: { $0.exactlyEquals(rule) }) {
            result.skipChapters.append(rule)
        }
        return result
    }

    /// `words` as a rule for chapters, or nil when they would mean none. The contract
    /// takes 200 characters.
    public static func chapterRule(_ words: String) -> String? {
        let clean = String(String.UnicodeScalarView(words.collapsingWhitespace.unicodeScalars.prefix(200)))
            .trimmingWhitespace
        // A rule means a chapter called just like it, unless there is no word in it.
        return ChapterSkips.matches(clean, title: clean) ? clean : nil
    }
}

extension LibraryStore {
    /// Gives a show its own settings. The same ones again are no change for sync.
    func setSettings(of showID: String, _ settings: ShowSettings, now: Int64) throws {
        let settings = settings.normalised
        guard let show = try show(showID), ShowSettings(show) != settings else { return }
        try saving {
            show.playbackSpeed = settings.playbackSpeed
            show.skipIntroSec = settings.skipIntroSec
            show.skipOutroSec = settings.skipOutroSec
            show.autoDownload = settings.autoDownload
            show.notifyNewEpisodes = settings.notifyNewEpisodes
            show.extrasJSON = SyncRecords.extras(show.extrasJSON, skippingChapters: settings.skipChapters)
            show.changedAt = now
        }
    }

    /// Changes which chapters a show skips; its other settings stay as they are.
    func setSkipChapters(of showID: String, _ rules: [String], now: Int64) throws {
        guard let show = try show(showID) else { return }
        var settings = ShowSettings(show)
        settings.skipChapters = rules
        try setSettings(of: showID, settings, now: now)
    }

    /// Changes the speed a show has of its own; one without is left without.
    func setOwnSpeed(of showID: String, _ speed: Double, now: Int64) throws {
        guard let show = try show(showID), show.playbackSpeed != nil else { return }
        var settings = ShowSettings(show)
        settings.playbackSpeed = speed
        try setSettings(of: showID, settings, now: now)
    }
}

extension Library {
    /// Gives a show its own settings, on this Mac and through sync on the others.
    public func setSettings(of showID: String, _ settings: ShowSettings) async throws {
        try await store.setSettings(of: showID, settings, now: clock.now().millisecondsSinceEpoch)
        SonicLog.app.info("settings of \(showID, privacy: .public) changed")
    }

    /// Changes which chapters a show skips, on this Mac and through sync on the others.
    public func setSkipChapters(of showID: String, _ rules: [String]) async throws {
        try await store.setSkipChapters(of: showID, rules, now: clock.now().millisecondsSinceEpoch)
    }

    /// Remembers a speed chosen in the player for a show that has its own.
    public func setOwnSpeed(of showID: String, _ speed: Double) async throws {
        try await store.setOwnSpeed(of: showID, speed, now: clock.now().millisecondsSinceEpoch)
    }
}
