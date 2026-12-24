import Foundation
import SonicLibrary
import SonicModel
import Testing

@testable import SonicDigest

private let given = ProcessInfo.processInfo.environment["SONIC_LISTEN"].map { URL(filePath: $0) }

/// Listens to a real file with macOS's own models and prints what comes of it, to judge a
/// change of the rules or the questions by. It runs only when it is given one:
///
///     SONIC_LISTEN=/path/episode.mp3 swift test --filter LiveListening
///
/// `SONIC_LISTEN_ABOUT` may name a text file with the title on the first line and notes after it.
@Suite("Listening to a real episode", .enabled(if: given != nil))
struct LiveListeningTests {
    @Test("what comes of it")
    @available(macOS 26, *)
    func listen() async throws {
        let file = try #require(given)
        let english = Locale.Language(identifier: "en-us")
        let model = AppleModel()
        try #require(model.problem(language: english) == nil)
        var about = EpisodeAbout()
        if let path = ProcessInfo.processInfo.environment["SONIC_LISTEN_ABOUT"] {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            about.title = text.split(separator: "\n").first.map(String.init)
            about.notes = text
        }
        let clock = ContinuousClock()
        var began = clock.now
        func took() -> String {
            defer { began = clock.now }
            return (clock.now - began).formatted(.units(allowed: [.seconds], width: .narrow))
        }
        func time(_ ms: Int64) -> String { Formatting.clock(Double(ms) / 1000) }

        let heard = try await AppleSpeech().listen(to: file, language: english) { _ in }
        print("LIVE heard \(heard.lines.count) lines of \(time(heard.audioMs)) in \(took())")
        let ads = try await AdFinder(model: model, lines: heard.lines, about: about, audioMs: heard.audioMs).ads()
        print("LIVE \(ads.count) ads in \(took())")
        for ad in ads { print("LIVE   ad \(time(ad.startMs))–\(time(ad.endMs))  \(ad.startMs)-\(ad.endMs)") }
        let parts = Subjects.parts(of: heard.lines, without: ads)
        let written = try await DigestWriter(model: model, lines: heard.lines, about: about, language: nil)
            .write(parts) { _ in }
        print("LIVE \(parts.count) parts, \(written.chapters.count) chapters in \(took())")
        for chapter in written.chapters { print("LIVE   \(time(chapter.startMs))  \(chapter.title ?? "")") }
        print("LIVE \(written.summary ?? "no summary")")
        for point in written.points { print("LIVE   - \(point)") }
        #expect(!heard.lines.isEmpty)
    }
}
