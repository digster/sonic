import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/chapter-skips; the phone runs the same ones.
@Suite("Skipping chapters")
struct ChapterSkipsTests {
    struct MatchCase: Decodable, CustomTestStringConvertible {
        let name: String
        let rule: String
        let title: String?
        let matches: Bool

        var testDescription: String { name }
    }

    struct SkipCase: Decodable, CustomTestStringConvertible {
        struct Titled: Decodable {
            let startMs: Int64
            let title: String?
        }

        struct Range: Decodable {
            let startMs: Int64
            let endMs: Int64?
        }

        struct Start: Decodable {
            let at: Int64
            let start: Int64
        }

        struct Inside: Decodable {
            let at: Int64
            let inside: Bool
        }

        let name: String
        let inside: [Inside]
        let rules: [String]
        let chapters: [Titled]
        let ranges: [Range]
        let starts: [Start]

        var testDescription: String { name }
    }

    private struct File: Decodable {
        var matches: [MatchCase] = []
        var skips: [SkipCase] = []
    }

    // A file that cannot be read gives no cases, which `hasCases` reports.
    private static let file =
        (try? JSONDecoder().decode(File.self, from: Data(RepoRoot.bytes("fixtures/chapter-skips/cases.json"))))
        ?? File()
    static let matchCases = file.matches
    static let skipCases = file.skips

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.matchCases.isEmpty && !Self.skipCases.isEmpty)
    }

    @Test("every shared case of matches", arguments: matchCases)
    func matches(_ given: MatchCase) {
        #expect(ChapterSkips.matches(given.rule, title: given.title) == given.matches)
    }

    @Test("every shared case of skips", arguments: skipCases)
    func skips(_ given: SkipCase) {
        let skips = ChapterSkips(
            rules: given.rules, chapters: given.chapters.map { Chapter(startMs: $0.startMs, title: $0.title) })
        #expect(skips.ranges == given.ranges.map { ChapterSkips.Range(startMs: $0.startMs, endMs: $0.endMs) })
        for place in given.inside { #expect((skips.range(at: place.at) != nil) == place.inside) }
        for start in given.starts { #expect(skips.start(leftAtMs: start.at) == start.start) }
    }
}
