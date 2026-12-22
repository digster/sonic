import Foundation
import SonicFeed
import SonicModel
import SonicTestSupport
import Testing

@testable import SonicLibrary

/// Every case in fixtures/transcripts; the phone runs the same ones.
@Suite("Reading transcripts")
struct TranscriptReaderTests {
    struct Choice: Decodable, CustomTestStringConvertible {
        struct File: Decodable {
            let url: String
            let type: String?
        }

        let name: String
        let transcripts: [File]
        let url: String?

        var testDescription: String { name }
    }

    struct Case: Decodable, CustomTestStringConvertible {
        struct Paragraph: Decodable {
            let startMs: Int64?
            let speaker: String?
            let text: String
        }

        let name: String
        let text: String
        let paragraphs: [Paragraph]?

        var testDescription: String { name }
    }

    private struct File<Item: Decodable>: Decodable { let cases: [Item] }

    /// A file that cannot be read gives no cases, which `hasCases` reports.
    private static func cases<Item: Decodable>(_ file: String) -> [Item] {
        guard let bytes = try? RepoRoot.bytes("fixtures/transcripts/\(file)") else { return [] }
        return (try? JSONDecoder().decode(File<Item>.self, from: Data(bytes)))?.cases ?? []
    }

    static let choices: [Choice] = cases("choice.json")
    static let files: [Case] = cases("cases.json")

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.choices.isEmpty && !Self.files.isEmpty)
    }

    @Test("which file is read", arguments: choices)
    func choice(_ given: Choice) {
        let transcripts = given.transcripts.map { Transcript(url: $0.url, type: $0.type, language: nil, rel: nil) }
        #expect(TranscriptReader.choose(transcripts) == given.url)
    }

    @Test("what a file says", arguments: files)
    func read(_ given: Case) {
        let expected = given.paragraphs?.map {
            TranscriptParagraph(startMs: $0.startMs, speaker: $0.speaker, text: $0.text)
        }
        #expect(TranscriptReader.read(given.text) == expected)
    }
}
