import Foundation
import SonicModel
import Testing

@testable import SonicDigest

@Suite("Chapters and summaries")
struct DigestWriterTests {
    private static let apples = [
        "The apple trees in the orchard were planted by my grandfather.",
        "Every apple variety needs a cellar, and some keep until spring.",
        "Cider apples are bitter, and nobody eats a cider apple fresh.",
    ]
    private static let trains = [
        "The railway came to the valley and the station opened in summer.",
        "A steam locomotive pulled the first train over the bridge.",
        "The driver of the train wrote a diary about the railway line.",
    ]

    /// Two subjects, some minutes each.
    private static let twoSubjects = said(
        (0..<60).map { apples[$0 % 3] } + (0..<60).map { trains[$0 % 3] }, each: 6)

    @Test("an episode is divided where its words change")
    func divided() throws {
        let parts = Subjects.parts(of: Self.twoSubjects, without: [])
        #expect(parts.first?.lowerBound == 0 && parts.last?.upperBound == 120)
        for (one, next) in zip(parts, parts.dropFirst()) { #expect(one.upperBound == next.lowerBound) }
        #expect(parts.contains { abs($0.lowerBound - 60) <= 3 })
    }

    @Test("a division is moved to where somebody takes a breath")
    func breath() {
        let lines = said(
            (0..<60).map { Self.apples[$0 % 3] } + (0..<60).map { Self.trains[$0 % 3] }, pauses: [61: 2.5], each: 6)
        #expect(Subjects.parts(of: lines, without: []).contains { $0.lowerBound == 61 })
    }

    @Test("no part is too long, whatever is said")
    func monotonous() {
        let lines = said(Array(repeating: "The same thing again and again.", count: 400), each: 6)  // 40 minutes
        let parts = Subjects.parts(of: lines, without: [])
        let longest = Subjects.longest(of: 2_400_000)
        #expect(parts.count > 4)
        #expect(parts.allSatisfy { lines[$0.upperBound - 1].endMs - lines[$0.lowerBound].startMs <= longest })
    }

    @Test("a short episode is one part, and an ad divides and is in none")
    func adsDivide() {
        let short = said((0..<40).map { Self.apples[$0 % 3] })
        #expect(Subjects.parts(of: short, without: []) == [0..<40])
        #expect(
            Subjects.parts(of: short, without: [.init(startMs: 100_000, endMs: 120_000)]) == [0..<20, 24..<40])
        #expect(Subjects.parts(of: [], without: []).isEmpty)
    }

    private func write(_ model: ScriptedModel, language: String? = nil) async throws -> DigestWriter.Written {
        try await DigestWriter(
            model: model, lines: Self.twoSubjects, about: EpisodeAbout(title: "Old things"), language: language
        ).write([0..<60, 60..<120]) { _ in }
    }

    @Test("notes on each part, titles for all of them at once, then the summary")
    func written() async throws {
        let model = ScriptedModel { instructions, prompt in
            switch Question(instructions) {
            case .notes: prompt.contains("cider") ? "Apples keep in a cellar." : "The railway opened."
            case .titles: "1: Apples in the cellar\n2: The first train"
            default: "Two old things.\n\n- Cider apples are bitter.\n- The driver kept a diary."
            }
        }
        let written = try await write(model)
        #expect(written.chapters.map(\.title) == ["Apples in the cellar", "The first train"])
        #expect(written.chapters.map(\.startMs) == [0, 360_000])
        #expect(written.summary == "Two old things.")
        #expect(written.points == ["Cider apples are bitter.", "The driver kept a diary."])
        #expect(model.questions.count == 4)
        #expect(model.questions[2].prompt.contains("1: Apples keep in a cellar.\n2: The railway opened."))
        #expect(!model.questions.contains { $0.instructions.contains("Write in") })
    }

    @Test("a part the model will not touch does not take the others with it")
    func refused() async throws {
        let model = ScriptedModel { instructions, prompt in
            switch Question(instructions) {
            case .notes:
                if prompt.contains("cider") { throw ScriptedModel.Refusal() } else { return "The railway opened." }
            case .titles: return "1: The first train"
            default: return "A railway."
            }
        }
        let written = try await write(model)
        #expect(written.chapters.isEmpty)  // one is no division
        #expect(written.summary == "A railway.")
    }

    @Test("other languages are answered in themselves")
    func otherLanguage() async throws {
        let model = ScriptedModel { _, _ in "1: Etwas" }
        _ = try await write(model, language: "German")
        #expect(model.questions.allSatisfy { $0.instructions.hasSuffix("Write in German.") })
    }

    @Test("titles lose what the model puts around them, and a repeated or missing one is no chapter")
    func titles() {
        let answer = """
            ```
            1: **“The birth of the pitch.”**
            2. the first train
            3: iPhone as a turning point
            4: The First Train
            6: Late
            ```
            """
        let titles = DigestWriter.titles(in: answer)
        #expect(titles[1] == "The birth of the pitch")
        #expect(titles[2] == "The first train")
        #expect(titles[3] == "iPhone as a turning point")
        let chapters = DigestWriter.chapters(titles, of: [0, 10, 20, 30, 40, 50])
        #expect(chapters.map(\.startMs) == [0, 10, 20, 50])
        #expect(DigestWriter.chapters([1: "All of it"], of: [0, 10]).isEmpty)  // one is no division
    }

    @Test("a summary is read however its points are marked")
    func summaries() {
        let read = DigestWriter.summary(
            in: "It is about *Fireball*.\nAnd bees.\n\n```\n- - - One.\n* Two.\n• Three.\n- Four.\n- Five.\n- Six.\n```"
        )
        #expect(read.summary == "It is about Fireball. And bees.")
        #expect(read.points == ["One.", "Two.", "Three.", "Four.", "Five."])
        #expect(DigestWriter.summary(in: "").summary == nil)
    }
}
