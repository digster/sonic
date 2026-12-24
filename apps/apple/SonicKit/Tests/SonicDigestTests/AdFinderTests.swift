import Foundation
import SonicModel
import Testing

@testable import SonicDigest

/// The rules around the model: where it is asked, what is made of its answers, and what
/// is never taken for an ad whatever it says. The shapes are those of real episodes.
@Suite("Finding ads")
struct AdFinderTests {
    private static let talk = "We were talking about the garden."

    private func ads(
        _ lines: [SpokenLine], _ model: ScriptedModel, audioMs: Int64? = nil
    ) async throws -> [EpisodeDigest.Ad] {
        try await AdFinder(
            model: model, lines: lines, about: EpisodeAbout(title: "Gardens"),
            audioMs: audioMs ?? (lines.last?.endMs ?? 0)
        ).ads()
    }

    /// Says these lines are ads when it is asked for ads, and agrees with everything.
    private func finds(_ answer: String) -> ScriptedModel {
        ScriptedModel { instructions, _ in Question(instructions) == .ads ? answer : "advertisement" }
    }

    @Test(
        "what an ad says",
        arguments: [
            ("Visit odo.com to book a demo.", true, true),
            ("That's code orchard, at fernwoodtools.com.", true, true),
            ("Head to factormeals.com slash talk show 50 off.", true, true),
            ("Get 15% off your first order.", true, true),
            ("Go to dreamhollow dot com.", true, true),
            ("Subscribe today, with a one week free trial.", true, true),
            ("This episode is brought to you by Acme.", false, true),
            ("Tell you about our second sponsor.", false, true),
            ("Thanks to Fernwood for supporting the show.", false, true),
            ("Thanks for supporting your local station.", false, false),
            ("Email us at americast@bbc.co.uk.", false, false),
            ("I wrote the code myself.", false, false),
            ("Amazon has to raise its prices.", false, false),
        ])
    func cues(_ text: String, leads: Bool, isCue: Bool) {
        #expect(AdCues.leadsSomewhere(text) == leads)
        #expect(AdCues.isIn(text) == isCue)
    }

    @Test("without a cue, nobody is asked and nothing is found")
    func noCues() async throws {
        let model = finds("1-20: Amazon")
        #expect(try await ads(said(Array(repeating: Self.talk, count: 40)), model).isEmpty)
        #expect(model.questions.isEmpty)
    }

    @Test("an ad in the middle, from its first word to the episode's next")
    func middle() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[20] = "Our sponsor this week is Fernwood."
        lines[21] = "It cuts on the pull stroke."
        lines[22] = "Get yours at fernwood.com."
        let found = try await ads(said(lines), finds("21-23: Fernwood"))
        #expect(found == [.init(startMs: 100_000, endMs: 115_000)])
    }

    @Test("a line too many at its end is given back, and a cue right after it taken in")
    func edges() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[20] = "Our sponsor this week is Fernwood."
        lines[21] = "It cuts on the pull stroke."
        lines[22] = "Get yours at fernwood.com."
        #expect(try await ads(said(lines), finds("21-28: Fernwood")).first?.endMs == 120_000)  // one line of thanks
        #expect(try await ads(said(lines), finds("22-22: Fernwood")).first?.endMs == 115_000)
    }

    @Test("one that was put in begins after the silence before it")
    func silence() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[20] = "Growing businesses have one problem."
        lines[21] = "Odu brings it all together."
        lines[22] = "Visit odu.com."
        let found = try await ads(said(lines, pauses: [20: 18]), finds("22-23: Odu"))
        #expect(found.first?.startMs == 117_800)  // a breath before the first word
    }

    @Test("the greeting after an ad is the episode's, when there is a silence before it")
    func greeting() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[20] = "Our sponsor this week is Claude."
        lines[21] = "It works with your files."
        lines[22] = "That is claude.ai slash solve."
        lines[23] = "Hello, it's Justin."
        let found = try await ads(said(lines, pauses: [23: 2], each: 4), finds("21-24: Claude"))
        #expect(found == [.init(startMs: 80_000, endMs: 93_700)])
    }

    @Test("ads at the very start and the very end reach them")
    func ends() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[1] = "Go to dreamhollow.com."
        lines[2] = "Dreamhollow keeps you comfortable at dreamhollow.com."
        lines[57] = "Visit odu.com."
        lines[58] = "That is odu.com."
        let model = finds("2-3: Dreamhollow\n58-59: Odu")
        let found = try await ads(said(lines), model, audioMs: 303_000)
        #expect(found.first?.startMs == 0)
        #expect(found.last?.endMs == 303_000)
    }

    @Test("the second of three in a row, which the model forgot, is asked about")
    func gap() async throws {
        var lines = Array(repeating: Self.talk, count: 80)
        for index in 20..<24 { lines[index] = "Odu is at odu.com." }
        for index in 24..<32 { lines[index] = "It works with the tools you use." }
        for index in 32..<36 { lines[index] = "The car is at car.ca." }
        #expect(
            try await ads(said(lines), finds("21-24: Odu\n33-36: Car")) == [.init(startMs: 100_000, endMs: 180_000)])
        let stern = ScriptedModel { instructions, prompt in
            switch Question(instructions) {
            case .ads: "21-24: Odu\n33-36: Car"
            default: prompt.contains("Marked lines:\n25.") ? "episode" : "advertisement"
            }
        }
        #expect(try await ads(said(lines), stern).count == 2)
    }

    @Test("a cue that no answer covers is asked about again, closer up")
    func secondLook() async throws {
        var lines = Array(repeating: Self.talk, count: 200)
        for index in 20..<24 { lines[index] = "Odu is at odu.com." }
        for index in 34..<38 { lines[index] = "The car is at car.ca." }
        let model = ScriptedModel { instructions, prompt in
            guard Question(instructions) == .ads else { return "advertisement" }
            return prompt.contains("\n10. ") ? "21-24: Odu" : "35-38: Car"
        }
        let found = try await ads(said(lines), model)
        #expect(found.contains { $0.startMs <= 170_000 && $0.endMs >= 190_000 })
    }

    @Test("what the model calls the episode is left alone")
    func judged() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        for index in 20..<24 { lines[index] = "The Slap Chop was sold at slapchop.com." }
        let model = ScriptedModel { instructions, _ in
            Question(instructions) == .ads ? "21-24: Slap Chop" : "episode"
        }
        #expect(try await ads(said(lines), model).isEmpty)
    }

    @Test("a sponsor who talks for over a minute says where to go")
    func evidence() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[20] = "This is brought to you by Ronco."
        lines[35] = "Brought to you by Ronco."
        #expect(try await ads(said(lines), finds("21-36: Ronco")).isEmpty)
        #expect(try await ads(said(lines), finds("21-22: Ronco")).count == 1)
    }

    @Test("a few seconds of one are a quotation")
    func tooShort() async throws {
        var lines = Array(repeating: Self.talk, count: 60)
        lines[20] = "This is a paid presentation, brought to you by Ronco."
        #expect(try await ads(said(lines), finds("21-21: Ronco")).isEmpty)
    }

    @Test("an answer is taken as far as it makes sense")
    func answers() {
        let window = 10..<30
        #expect(AdFinder.ranges(in: "none", within: window).isEmpty)
        #expect(AdFinder.ranges(in: "- 12-19: Acme\n25 – 28 : Odu", within: window) == [11...18, 24...27])
        #expect(AdFinder.ranges(in: "1-15: Acme, 28-99: Odu", within: window) == [10...14, 27...29])
        #expect(AdFinder.ranges(in: "19-12: Acme", within: window).isEmpty)
        #expect(AdFinder.ranges(in: "1-5: Acme", within: window).isEmpty)
        #expect(AdFinder.ranges(in: "Lines twelve to nineteen", within: window).isEmpty)
    }

    @Test("the model gets what is around a cue, and not the whole episode")
    func window() async throws {
        var lines = Array(repeating: Self.talk, count: 400)  // six words each
        lines[200] = "Visit odu.com."
        let model = finds("none")
        _ = try await ads(said(lines), model)
        let prompt = try #require(model.questions.first).prompt
        #expect(prompt.contains("\n150. ") && prompt.contains("\n201. Visit odu.com.") && prompt.contains("\n250. "))
        #expect(!prompt.contains("\n100. ") && !prompt.contains("\n300. "))
    }

    @Test("the model is told what the episode is about")
    func about() async throws {
        var lines = Array(repeating: Self.talk, count: 20)
        lines[10] = "Visit odu.com."
        let model = finds("none")
        _ = try await ads(said(lines), model)
        #expect(model.questions.allSatisfy { $0.prompt.hasPrefix("Episode: Gardens") })
    }
}
