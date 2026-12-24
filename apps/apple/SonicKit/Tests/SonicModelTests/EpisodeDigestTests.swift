import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/digests; the phone runs the same ones.
@Suite("Digests")
struct EpisodeDigestTests {
    struct FitCase: Decodable, CustomTestStringConvertible {
        let name: String
        let audioMs: Int64
        let durationMs: Int64?
        let fits: Bool

        var testDescription: String { name }
    }

    struct SkipCase: Decodable, CustomTestStringConvertible {
        struct Titled: Decodable {
            let startMs: Int64
            let title: String?
        }

        struct Stretch: Decodable {
            let startMs: Int64
            let endMs: Int64?
        }

        let name: String
        let rules: [String]
        let chapters: [Titled]
        let ads: [Stretch]
        let durationMs: Int64
        let ranges: [Stretch]

        var testDescription: String { name }
    }

    private struct File: Decodable {
        var fits: [FitCase] = []
        var skips: [SkipCase] = []
    }

    // A file that cannot be read gives no cases, which `hasCases` reports.
    private static let file =
        (try? JSONDecoder().decode(File.self, from: Data(RepoRoot.bytes("fixtures/digests/cases.json")))) ?? File()
    static let fitCases = file.fits
    static let skipCases = file.skips

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.fitCases.isEmpty && !Self.skipCases.isEmpty)
    }

    @Test("every shared case of fits", arguments: fitCases)
    func fits(_ given: FitCase) {
        #expect(EpisodeDigest(audioMs: given.audioMs).fits(durationMs: given.durationMs) == given.fits)
    }

    @Test("every shared case of skips", arguments: skipCases)
    func skips(_ given: SkipCase) {
        let chapters = given.chapters.map { Chapter(startMs: $0.startMs, title: $0.title) }
        let skips = ChapterSkips(rules: given.rules, chapters: chapters).adding(
            ads: given.ads.map { EpisodeDigest.Ad(startMs: $0.startMs, endMs: $0.endMs ?? 0) },
            durationMs: given.durationMs)
        #expect(skips.ranges == given.ranges.map { ChapterSkips.Range(startMs: $0.startMs, endMs: $0.endMs) })
    }

    @Test("an ad holds its start and not its end")
    func adAt() {
        let digest = EpisodeDigest(audioMs: 60_000, ads: [.init(startMs: 1_000, endMs: 2_000)])
        #expect(digest.ad(at: 999) == nil)
        #expect(digest.ad(at: 1_000) != nil && digest.ad(at: 1_999) != nil)
        #expect(digest.ad(at: 2_000) == nil)
    }
}
