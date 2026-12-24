import Foundation
import SonicModel

/// Writes an episode's chapters and its summary: notes on each part, then titles for all of
/// them in one go, so that they differ, then the summary, from the notes.
struct DigestWriter {
    let model: any TextModel
    let lines: [SpokenLine]
    let about: EpisodeAbout
    /// What the episode is in, in English ("German"); nil for English, which needs no word about it.
    let language: String?

    struct Written: Equatable {
        var chapters: [Chapter] = []
        var summary: String?
        var points: [String] = []
    }

    /// `onPart` hears how many of the questions have been answered, from 0 to 1.
    func write(_ parts: [Range<Int>], onPart: (Double) async -> Void) async throws -> Written {
        var notes: [(part: Range<Int>, text: String)] = []
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let said = part.map { lines[$0].text }.joined(separator: " ")
            do {
                let answer = try await model.answer(
                    inLanguage(Self.noting), "Transcript of this part:\n\(said)", limit: 220)
                let text = Self.plain(answer).joined(separator: " ")
                if !text.isEmpty { notes.append((part, text)) }
            } catch let error where !(error is CancellationError) {
                // One part that the model will not touch is no reason to give up the others.
                SonicLog.digest.info("no notes on a part: \(String(describing: error), privacy: .public)")
            }
            await onPart(Double(index + 1) / Double(parts.count + 2))
        }
        guard !notes.isEmpty else { return Written() }
        var written = Written()
        // One part is the episode, which has a title.
        if notes.count > 1 {
            let all = notes.enumerated().map { "\($0.offset + 1): \($0.element.text)" }.joined(separator: "\n")
            let answer = try await model.answer(
                inLanguage(Self.naming), "\(about.text)\n\nNotes:\n\(all)", limit: 40 * notes.count + 40)
            written.chapters = Self.chapters(
                Self.titles(in: answer), of: notes.map { lines[$0.part.lowerBound].startMs })
        }
        await onPart(Double(parts.count + 1) / Double(parts.count + 2))
        let all = notes.map(\.text).joined(separator: "\n\n")
        let answer = try await model.answer(
            inLanguage(Self.summing), "\(about.text)\n\nNotes:\n\(all)", limit: 500)
        (written.summary, written.points) = Self.summary(in: answer)
        return written
    }

    // MARK: - Asking

    private static let noting = """
        You take notes on one part of a podcast, from its transcript. The transcript was made by a machine and has \
        mistakes.
        Write two or three plain sentences: the particular subject of this part with the names, places and things \
        it is about, and any striking fact or claim. Say what is said, not that someone says it: never write "the \
        speaker" or "the transcript". Say only what the transcript says.
        """

    private static let naming = """
        You write the chapter titles of a podcast episode, from notes on its parts. Each part has a number.
        A title is a short headline of three to six words, as in the contents of a magazine: it reads as plain \
        language, not as a list of keywords, and says what that part has that the others have not. No two titles \
        begin alike. Names in "About" are spelled right. No quotation marks, no asterisks, no full stop.
        Answer with one line for each part, in order: its number, a colon, and its title. For example:
        1: Why the bridge fell
        2: A town without a ferry
        3: Who paid for the repairs
        """

    private static let summing = """
        You summarise a podcast episode from notes on its chapters, for someone who decides whether to listen. Say \
        only what the notes say. Names in "About" are spelled right.
        First write two or three plain sentences on what the episode is about. Then an empty line. Then three to \
        five lines that each begin with "- " and hold one thing worth knowing, in one sentence.
        """

    private func inLanguage(_ instructions: String) -> String {
        language.map { "\(instructions)\nWrite in \($0)." } ?? instructions
    }

    // MARK: - Reading answers

    // Made once and never changed.
    private nonisolated(unsafe) static let numbered = #/^\W*(\d+)\s*[:.)]\s*(.+)$/#
    private nonisolated(unsafe) static let bullets = #/^([\-–•*]\s+)+/#

    /// An answer's lines without what the model puts around them, whatever it is told.
    static func plain(_ answer: String) -> [String] {
        answer.split(whereSeparator: \.isNewline)
            .map { line in
                // A star at the start is a point of a list; any other is for emphasis.
                let isPoint = line.hasPrefix("* ")
                let text = (isPoint ? line.dropFirst(2) : line).replacing("*", with: "")
                return ((isPoint ? "- " : "") + text).trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
    }

    /// The titles an answer gives, by the number of their part, from 1.
    static func titles(in answer: String) -> [Int: String] {
        var titles: [Int: String] = [:]
        for line in plain(answer) {
            guard let match = line.wholeMatch(of: numbered), let number = Int(match.output.1) else { continue }
            var title = String(match.output.2).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"“”*"))
            if title.hasSuffix(".") { title.removeLast() }
            guard !title.isEmpty, titles[number] == nil else { continue }
            // "iPhone" and "iOS" stay as they are.
            let isName = title.dropFirst().first?.isUppercase ?? false
            titles[number] = isName ? title : title.prefix(1).uppercased() + title.dropFirst()
        }
        return titles
    }

    /// The parts that have a title. One without, or with that of an earlier one, goes on
    /// with the chapter before it.
    static func chapters(_ titles: [Int: String], of starts: [Int64]) -> [Chapter] {
        var seen = Set<String>()
        let chapters = starts.enumerated().compactMap { index, start -> Chapter? in
            guard let title = titles[index + 1], seen.insert(SearchTerms.fold(title)).inserted else { return nil }
            return Chapter(startMs: start, title: title)
        }
        return chapters.count > 1 ? chapters : []
    }

    static func summary(in answer: String) -> (summary: String?, points: [String]) {
        var (sentences, points): ([String], [String]) = ([], [])
        for line in plain(answer) {
            let text = line.replacing(bullets, with: "").trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
            guard !text.isEmpty else { continue }
            if text.count < line.count, line.starts(with: bullets) {
                points.append(text)
            } else if points.isEmpty {
                sentences.append(text)
            }
        }
        return (sentences.isEmpty ? nil : sentences.joined(separator: " "), Array(points.prefix(5)))
    }
}
