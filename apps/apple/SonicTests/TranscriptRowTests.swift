import SonicLibrary
import SonicModel
import Testing

@testable import Sonic

/// How the transcript page lists its paragraphs, and what copying it gives.
@Suite("Transcripts in the app")
struct TranscriptRowTests {
    private let paragraphs = [
        TranscriptParagraph(startMs: 0, speaker: "Ada", text: "Hello."),
        TranscriptParagraph(startMs: 1000, speaker: "Ada", text: "The fog came in."),
        TranscriptParagraph(startMs: 2000, speaker: "Ben", text: "Hello, Ada."),
        TranscriptParagraph(startMs: 3000, speaker: "Ada", text: "Quite a fog."),
    ]

    @Test("who speaks is named when it changes")
    func speakers() {
        let rows = TranscriptRow.rows(paragraphs, matching: SearchTerms(""))
        #expect(rows.map(\.namesSpeaker) == [true, false, true, true])
        #expect(
            TranscriptRow.text(paragraphs) == "Ada: Hello.\n\nThe fog came in.\n\nBen: Hello, Ada.\n\nAda: Quite a fog."
        )
    }

    @Test("what a search found keeps its place, and says who speaks from its own first row")
    func search() {
        let rows = TranscriptRow.rows(paragraphs, matching: SearchTerms("fog"))
        #expect(rows.map(\.id) == [1, 3])
        #expect(rows.map(\.namesSpeaker) == [true, false])
        #expect(TranscriptRow.rows(paragraphs, matching: SearchTerms("ben")).map(\.id) == [2])
    }

    @Test("a transcript that names nobody names nobody")
    func noSpeakers() {
        let plain = [TranscriptParagraph(startMs: nil, speaker: nil, text: "Only words.")]
        #expect(TranscriptRow.rows(plain, matching: SearchTerms("")).map(\.namesSpeaker) == [false])
        #expect(TranscriptRow.text(plain) == "Only words.")
    }
}
