import AppKit
import SonicLibrary
import SwiftUI
import Testing

@testable import Sonic

/// How show notes are laid out; what the blocks are is SonicKit's (`ShowNotesTests`).
@MainActor
@Suite("Show notes on the page")
struct NotesLayoutTests {
    private let notes = """
        <h2>Bridges</h2><p>One<br>two <b>bold</b></p>
        <ul><li>Bells, at <a href="https://e.com">length</a></li><li>Rivets</li></ul><p>(1:30) Letters</p>
        """

    private func attributes(of text: String, in whole: NSAttributedString) throws -> [NSAttributedString.Key: Any] {
        let range = (whole.string as NSString).range(of: text)
        try #require(range.location != NSNotFound)
        return whole.attributes(at: range.location, effectiveRange: nil)
    }

    @Test("a line break stays inside its paragraph, and each block is one paragraph")
    func paragraphs() {
        let text = NotesLayout.attributedString(ShowNotes.blocks(notes))
        #expect(
            text.string
                == "Bridges\nOne\u{2028}two bold\n•\tBells, at length\n•\tRivets\n(1:30) Letters")
        #expect(NotesLayout.attributedString([]).length == 0)
    }

    @Test("headings are larger, bold is bold, links are kept, and items hang from their marker")
    func styles() throws {
        let text = NotesLayout.attributedString(ShowNotes.blocks(notes, timestampsUpTo: .max))
        let heading = try #require(try attributes(of: "Bridges", in: text)[.font] as? NSFont)
        let body = try #require(try attributes(of: "One", in: text)[.font] as? NSFont)
        #expect(heading.pointSize > body.pointSize)
        let bold = try #require(try attributes(of: "bold", in: text)[.font] as? NSFont)
        #expect(bold.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(!body.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(try attributes(of: "length", in: text)[.link] as? URL == URL(string: "https://e.com"))
        #expect(try attributes(of: "1:30", in: text)[.link] as? URL == URL(string: "sonic-timestamp:90"))

        let item = try #require(try attributes(of: "Bells", in: text)[.paragraphStyle] as? NSParagraphStyle)
        #expect(item.headIndent > item.firstLineHeadIndent)
        #expect(item.tabStops.map(\.location) == [item.headIndent])
    }

    @Test("the text takes the height its width needs, and no more width than reads well")
    func size() throws {
        let long = ShowNotes.blocks("<p>" + String(repeating: "A bridge hums in the wind. ", count: 40) + "</p>")
        func height(at width: CGFloat) -> CGSize {
            let view = NSHostingView(
                rootView: NotesText(blocks: long) { _ in }.frame(width: width, alignment: .leading))
            return view.fittingSize
        }
        #expect(height(at: 300).height > height(at: 600).height * 1.6)
        #expect(height(at: 600).height > 100)
        // Past the widest line that reads well, more room changes nothing.
        #expect(height(at: 900).height == height(at: 1400).height)
    }
}
