import Foundation
import Testing

@testable import SonicLibrary

@Suite("Show notes")
struct ShowNotesTests {
    private func text(_ notes: String) -> String {
        String(ShowNotes.attributed(notes).characters)
    }

    /// The links in the notes, as (linked text, address).
    private func links(_ notes: String) -> [(String, String)] {
        let attributed = ShowNotes.attributed(notes)
        return attributed.runs.compactMap { run in
            run.link.map { (String(attributed[run.range].characters), $0.absoluteString) }
        }
    }

    @Test("plain text keeps its line breaks, and its addresses become links")
    func plain() {
        #expect(text("First line\r\nSecond line\n\nThird") == "First line\nSecond line\n\nThird")
        let found = links("More at https://example.com/notes. Thanks!")
        #expect(found.map(\.0) == ["https://example.com/notes"])
        #expect(found.map(\.1) == ["https://example.com/notes"])
    }

    @Test("paragraphs, line breaks and white space read as a browser shows them")
    func blocks() {
        #expect(text("<p>One\n   two</p><p>Three<br>Four<br/><br />Five</p>") == "One two\n\nThree\nFour\n\nFive")
        #expect(text("  <div>Lead</div>  <p>  Body  </p>  ") == "Lead\n\nBody")
        #expect(text("<h2>Topics</h2><p>Bridges</p>") == "Topics\n\nBridges")
    }

    @Test("lists get bullets and numbers")
    func lists() {
        #expect(
            text("<p>In this episode:</p><ul><li>Bells</li><li>Rivets</li></ul><p>Bye</p>")
                == "In this episode:\n\n• Bells\n• Rivets\n\nBye")
        #expect(text("<ol><li>One</li><li>Two</li></ol>") == "1. One\n2. Two")
    }

    @Test("character references are decoded, and unknown ones kept as written")
    func entities() {
        #expect(
            text("<p>Tom &amp; Jerry &ndash; caf&eacute; &#8217;s &#x1F399; &bogus; a&b</p>")
                == "Tom & Jerry – café ’s 🎙 &bogus; a&b")
        #expect(text("<p>&#0; &#xD800;</p>") == "\u{FFFD} \u{FFFD}")
    }

    @Test("only web and mail links are kept")
    func safeLinks() {
        let notes = """
            <p><a href="https://example.com/a?x=1&amp;y=2">site</a>, <a href='mailto:hi@example.com'>mail</a>, \
            <a href="javascript:alert(1)">trap</a>, <a href=file:///etc/passwd>file</a>, <A HREF="HTTP://EXAMPLE.COM">caps</A></p>
            """
        let found = links(notes)
        #expect(found.map(\.0) == ["site", "mail", "caps"])
        #expect(found.map(\.1) == ["https://example.com/a?x=1&y=2", "mailto:hi@example.com", "HTTP://EXAMPLE.COM"])
        #expect(text(notes) == "site, mail, trap, file, caps")
    }

    @Test("bare addresses in HTML become links, without the sentence's punctuation")
    func bareAddressesInHTML() {
        let found = links("<p>See (https://example.com/a) and https://example.com/b.</p>")
        #expect(found.map(\.1) == ["https://example.com/a", "https://example.com/b"])
    }

    @Test("bold and italic survive as presentation intents")
    func emphasis() {
        let attributed = ShowNotes.attributed("<p>A <b>bold</b> and <em>soft</em> <strong><i>both</i></strong></p>")
        var intents: [String: InlinePresentationIntent] = [:]
        for run in attributed.runs {
            if let intent = run.inlinePresentationIntent {
                intents[String(attributed[run.range].characters)] = intent
            }
        }
        #expect(intents["bold"] == .stronglyEmphasized)
        #expect(intents["soft"] == .emphasized)
        #expect(intents["both"] == [.stronglyEmphasized, .emphasized])
    }

    @Test("scripts, styles, comments and images leave nothing behind")
    func hidden() {
        let notes = """
            <!DOCTYPE html><style>p { color: red }</style><script>alert("<p>no</p>")</script>\
            <!-- a comment <b>here</b> --><p>Shown<img src="https://tracker.example.com/pixel.gif"></p>\
            <SCRIPT type="text/javascript">x()</SCRIPT>
            """
        #expect(text(notes) == "Shown")
    }

    @Test("broken HTML never fails")
    func broken() {
        #expect(text("<p>1 < 2 and <b>open bold</p><p>next") == "1 < 2 and open bold\n\nnext")
        #expect(text("<p>Cut off <a href=\"https://example.com") == "Cut off")
        #expect(text("&") == "&")
        #expect(text("") == "")
        #expect(text("<p></p>") == "")
    }

    // MARK: - Blocks

    /// The blocks as "kind: text", which reads well when one is wrong.
    private func blocks(_ notes: String) -> [String] {
        ShowNotes.blocks(notes, timestampsUpTo: .max).map { block in
            let text = String(block.text.characters)
            return switch block.kind {
            case .paragraph: "p: \(text)"
            case .heading(let level): "h\(level): \(text)"
            case .item(let marker, let depth): "\(String(repeating: ">", count: depth))\(marker) \(text)"
            case .moment: "t: \(text)"
            case .quote: "q: \(text)"
            }
        }
    }

    @Test("what feeds use as spacing makes no blocks")
    func spacing() {
        // Patterns of real feeds: The Rest Is History, The a16z Show, Huberman Lab, 99% Invisible.
        #expect(blocks("<p>One</p>\n<p><br></p>\n<p>&nbsp;</p><p> \u{2060} </p><p>Two</p>") == ["p: One", "p: Two"])
        #expect(blocks("<p><br>Resources:</p><p>After<br></p>") == ["p: Resources:", "p: After"])
        #expect(
            blocks("<p>One<br /><br />Two<br>&nbsp;<br>Three<br>Four</p>") == ["p: One", "p: Two", "p: Three\nFour"])
        #expect(blocks("<p><p>Inner</p></p><br/> <p>Next</p>") == ["p: Inner", "p: Next"])
        #expect(blocks("<p>One&nbsp;thing&nbsp;</p>") == ["p: One\u{A0}thing"])
    }

    @Test("a short bold line above something is a heading; bold text elsewhere is not")
    func boldHeadings() {
        #expect(
            blocks("<p><strong>Sponsors:</strong></p><p>Thanks</p><h3>Links</h3><p><b>Bye</b></p>")
                == ["h4: Sponsors:", "p: Thanks", "h3: Links", "p: Bye"])
        #expect(blocks("<p><b>Guest</b>:</p><p>Ada</p>") == ["h4: Guest:", "p: Ada"])
        #expect(blocks("<p><b>Guest:</b> Ada</p><p>Bye</p>") == ["p: Guest: Ada", "p: Bye"])
        #expect(blocks("<p><b>Transcript:</b><br />here</p><p>Bye</p>") == ["p: Transcript:\nhere", "p: Bye"])
        // A bold link is something to follow, and a long bold text something to read.
        #expect(blocks(#"<p><b><a href="https://e.com">Join</a></b></p><p>Bye</p>"#) == ["p: Join", "p: Bye"])
        let long = String(repeating: "word ", count: 20).trimmingCharacters(in: .whitespaces)
        #expect(blocks("<p><b>\(long)</b></p><p>Bye</p>") == ["p: \(long)", "p: Bye"])
        #expect(blocks("<p><b>* * *</b></p><p>Bye</p>") == ["p: * * *", "p: Bye"])
    }

    @Test("lists keep their markers, their depth and their items' paragraphs")
    func listBlocks() {
        #expect(
            blocks("<ul><li>One</li><li><p>Two</p><p>More of two</p></li><li>Three<ol><li>Inner</li></ol></li></ul>Bye")
                == [">• One", ">• Two", "> More of two", ">• Three", ">>1. Inner", "p: Bye"])
        #expect(blocks("<ul><li>A<ul><li>B</li></ul>still A</li></ul>") == [">• A", ">>◦ B", "> still A"])
        #expect(blocks("<ol><li></li><li>Second</li></ol>") == [">2. Second"])
        #expect(blocks("<li>Stray</li>") == [">• Stray"])
    }

    @Test("a paragraph that starts with a timestamp is a moment, one that has it later is not")
    func moments() {
        #expect(
            blocks("<p>(0:00) Intro</p><p>[1:02:03] Letters</p><p>12:34 - Bridges</p><p>At 12:34 we talk</p>")
                == ["t: (0:00) Intro", "t: [1:02:03] Letters", "t: 12:34 - Bridges", "p: At 12:34 we talk"])
        let moment = ShowNotes.blocks("<p>(1:30) Bells</p>", timestampsUpTo: .max).first
        #expect(moment?.text.runs.compactMap(\.link).map(ShowNotes.timestampSeconds) == [90])
    }

    @Test("quotes are blocks of their own")
    func quotes() {
        #expect(
            blocks("<p>He said</p><blockquote><p>Never</p>again</blockquote><p>Bye</p>")
                == ["p: He said", "q: Never", "q: again", "p: Bye"])
    }

    @Test("plain text gets paragraphs from blank lines and items from bullets")
    func plainBlocks() {
        #expect(
            blocks("First\nline\r\n\r\n\n\nTopics:\n- Bells\n•  Rivets\nBye - for now\n-5 degrees")
                == ["p: First\nline", "p: Topics:", ">• Bells", ">• Rivets", "p: Bye - for now\n-5 degrees"])
    }

    // MARK: - Timestamps

    private func stamps(_ text: String) -> [Int64] {
        ShowNotes.timestamps(in: text).map(\.seconds)
    }

    @Test("m:ss and h:mm:ss name a second")
    func timestamps() {
        #expect(stamps("Intro 0:00, the bridge at 12:34 and letters at 1:02:03.") == [0, 754, 3723])
        #expect(stamps("(05:07)") == [307])
    }

    @Test("clock times, longer runs and impossible times are not timestamps")
    func notTimestamps() {
        #expect(stamps("Doors open 10:30 am, or 7:15pm, or 9:00 p.m.") == [])
        #expect(stamps("Call 555:12:34:99 or 2026:12:21") == [])
        #expect(stamps("12:61 and 1:60:00") == [])
        #expect(stamps("１２:３４ in wide digits") == [])
        #expect(stamps("at 10:30 amplifiers hum") == [630])
    }

    @Test("timestamps become links that play, within the episode and outside other links")
    func timestampLinks() throws {
        let notes = #"<p>At 1:30 we talk. <a href="https://e.com/2:00">See 2:00</a>. Then 3:00:00.</p>"#
        let text = ShowNotes.attributed(notes, timestampsUpTo: 3600)
        let links = text.runs.compactMap { run in run.link.map { (String(text[run.range].characters), $0) } }
        #expect(links.map(\.0) == ["1:30", "See 2:00"])
        let url = try #require(links.first?.1)
        #expect(ShowNotes.timestampSeconds(url) == 90)
        #expect(ShowNotes.timestampSeconds(URL(string: "https://e.com")!) == nil)
        #expect(ShowNotes.attributed("At 1:30.").runs.allSatisfy { $0.link == nil })
    }

    @Test("a player's clock reads m:ss, or h:mm:ss past the hour")
    func clock() {
        #expect(Formatting.clock(0) == "0:00")
        #expect(Formatting.clock(65.9) == "1:05")
        #expect(Formatting.clock(3723) == "1:02:03")
        #expect(Formatting.clock(.nan) == "0:00")
    }
}
