import AppKit
import SonicLibrary
import SwiftUI

/// Show notes laid out for reading: headings, lists with hanging markers,
/// chapters close together, and room between paragraphs.
///
/// One text view holds it all, so a selection can run from one paragraph into
/// the next, which a stack of `Text`s does not allow; and `Text` itself knows
/// nothing of indents or of space between paragraphs.
struct NotesText: NSViewRepresentable {
    let blocks: [NoteBlock]
    /// Plays the episode from a timestamp, in seconds.
    let onTimestamp: (Int64) -> Void

    /// Lines longer than about 90 characters are hard to follow back.
    static let maxWidth: CGFloat = 660

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        // TextKit 1, built by hand: it gives an exact height for a width, which
        // is all SwiftUI asks (`sizeThatFits`).
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: Self.maxWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = NSTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.onTimestamp = onTimestamp
        let linkColor = context.environment.linkColor
        if context.coordinator.linkColor != linkColor {
            context.coordinator.linkColor = linkColor
            // Underlined as well: in Graphite the colour alone hardly differs from the text's.
            view.linkTextAttributes = [
                .foregroundColor: NSColor(linkColor), .cursor: NSCursor.pointingHand,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]
        }
        // Setting the text again would drop the selection.
        guard context.coordinator.blocks != blocks else { return }
        context.coordinator.blocks = blocks
        view.textStorage?.setAttributedString(NotesLayout.attributedString(blocks))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let layout = view.layoutManager, let container = view.textContainer else { return nil }
        let width = min(proposal.width ?? Self.maxWidth, Self.maxWidth)
        guard width > 0, width.isFinite else { return nil }
        if container.size.width != width {
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: layout.usedRect(for: container).height.rounded(.up))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        fileprivate var blocks: [NoteBlock] = []
        fileprivate var linkColor: Color?
        fileprivate var onTimestamp: (Int64) -> Void = { _ in }

        /// Timestamps play; other links are the system's to open.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL, let seconds = ShowNotes.timestampSeconds(url) else { return false }
            onTimestamp(seconds)
            return true
        }
    }
}

/// How each kind of block looks: its font, its indents, and the space after it.
enum NotesLayout {
    static let bodySize: CGFloat = 14
    private static let indent: CGFloat = 20

    static func attributedString(_ blocks: [NoteBlock]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let next = index + 1 < blocks.count ? blocks[index + 1].kind : nil
            let text = NSMutableAttributedString()
            let font = font(for: block.kind)
            if case .item(let marker, _) = block.kind {
                // The tab takes the text to the hanging indent, marker or not.
                text.append(NSAttributedString(string: marker + "\t", attributes: [.font: font]))
            }
            for run in block.text.runs {
                // A line separator keeps a line break inside its paragraph, so it gets no paragraph's space.
                let string = String(block.text[run.range].characters).replacingOccurrences(of: "\n", with: "\u{2028}")
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: styled(font, run.inlinePresentationIntent ?? [])
                ]
                if let link = run.link { attributes[.link] = link }
                text.append(NSAttributedString(string: string, attributes: attributes))
            }
            if next != nil { text.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
            let whole = NSRange(location: 0, length: text.length)
            text.addAttribute(
                .paragraphStyle, value: style(block.kind, before: next, isFirst: index == 0), range: whole)
            text.addAttribute(
                .foregroundColor, value: block.kind == .quote ? NSColor.secondaryLabelColor : .labelColor, range: whole)
            result.append(text)
        }
        return result
    }

    static func font(for kind: NoteBlock.Kind) -> NSFont {
        guard case .heading(let level) = kind else { return .systemFont(ofSize: bodySize) }
        let size: CGFloat =
            switch level {
            case 1, 2: 18
            case 3: 16
            default: bodySize
            }
        return .systemFont(ofSize: size, weight: .semibold)
    }

    /// `font` in the bold and italics of a run; a heading is bold as it is.
    private static func styled(_ font: NSFont, _ intent: InlinePresentationIntent) -> NSFont {
        var traits = font.fontDescriptor.symbolicTraits
        if intent.contains(.stronglyEmphasized), !traits.contains(.bold) { traits.insert(.bold) }
        if intent.contains(.emphasized) { traits.insert(.italic) }
        guard traits != font.fontDescriptor.symbolicTraits else { return font }
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
    }

    static func style(_ kind: NoteBlock.Kind, before next: NoteBlock.Kind?, isFirst: Bool) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = spacing(kind, before: next)
        switch kind {
        case .heading:
            // On top of the space after the paragraph before it: a heading belongs to what follows.
            style.paragraphSpacingBefore = isFirst ? 0 : 8
        case .item(_, let depth):
            let text = indent * CGFloat(depth)
            style.firstLineHeadIndent = text - indent + 4
            style.headIndent = text
            style.tabStops = [NSTextTab(textAlignment: .left, location: text)]
        case .quote:
            style.firstLineHeadIndent = indent
            style.headIndent = indent
        case .paragraph, .moment:
            break
        }
        return style
    }

    /// The space between a block and the next: little inside a list, more between paragraphs.
    private static func spacing(_ kind: NoteBlock.Kind, before next: NoteBlock.Kind?) -> CGFloat {
        switch (kind, next) {
        case (_, nil): 0
        case (.item, .item), (.moment, .moment): 5
        case (.heading, _): 5
        default: 12
        }
    }
}
