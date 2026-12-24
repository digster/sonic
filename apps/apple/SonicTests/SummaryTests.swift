import Foundation
import SonicLibrary
import SonicModel
import Testing

@testable import Sonic

/// What the window does around summaries; making them is SonicKit's (`SonicDigestTests`).
@MainActor
@Suite("Summaries in the app")
struct SummaryTests {
    private let model = AppModel.preview()
    private let ref = EpisodeRef(showID: "917393e3-1b1e-5cef-ace4-edaa54e1f810", guid: "e")

    @Test("a summary says where it comes from, that it can be wrong, and how much is ads")
    func footnote() {
        var digest = EpisodeDigest(audioMs: 600_000, summary: "Bees.")
        #expect(SummaryText.footnote(digest) == "Made on your Mac, and sometimes wrong. No ads found.")
        digest.ads = [.init(startMs: 0, endMs: 30_000)]
        #expect(SummaryText.footnote(digest).contains("1 ad break found, 30 seconds in all."))
        digest.ads.append(.init(startMs: 60_000, endMs: 150_000))
        #expect(SummaryText.footnote(digest).contains("2 ad breaks found, 2 minutes in all."))
        digest.summary = nil
        #expect(SummaryText.footnote(digest).contains("needs Apple Intelligence"))
    }

    @Test("an episode that cannot be listened to says so, and its page offers to try again")
    func problem() async throws {
        model.summarize(ref)
        for _ in 0..<200 where model.digests.problems[ref] == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.digests.problems[ref] == "This episode has no audio to listen to.")
        #expect(model.digests.stages[ref] == nil)
    }

    @Test("removing a summary takes it out of the library")
    func remove() async throws {
        try await model.library.saveDigest(EpisodeDigest(audioMs: 1_000, summary: "Bees."), transcript: [], of: ref)
        model.removeDigest(ref)
        for _ in 0..<200 where await model.library.digest(of: ref) != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await model.library.digest(of: ref) == nil)
    }
}
