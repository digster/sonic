import Foundation

/// The bytes are not a feed Sonic reads (fixtures/feeds/README.md).
public struct FeedReadError: Error, CustomStringConvertible, Sendable {
    public enum Kind: String, Sendable {
        /// Not well-formed XML after decoding, or refused before parsing.
        case notXML = "not-xml"
        /// Well-formed, but not RSS with a channel.
        case notRSS = "not-rss"
    }

    public let kind: Kind
    public let message: String

    init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    public var description: String { "\(kind.rawValue): \(message)" }
}

/// An element of a parsed feed: just what the reader needs.
final class XMLNode {
    enum Child {
        case element(XMLNode)
        case text(String)
    }

    /// The namespace URI, empty for none.
    let namespace: String
    let name: String
    /// Attributes without a namespace, by name.
    let attributes: [String: String]
    var children: [Child] = []

    init(namespace: String, name: String, attributes: [String: String]) {
        self.namespace = namespace
        self.name = name
        self.attributes = attributes
    }

    /// All character data inside the element, in document order (ElementTree's itertext).
    var text: String {
        var out = ""
        appendText(to: &out)
        return out
    }

    private func appendText(to out: inout String) {
        for child in children {
            switch child {
            case .text(let text): out += text
            case .element(let element): element.appendText(to: &out)
            }
        }
    }

    var elements: [XMLNode] {
        children.compactMap { if case .element(let element) = $0 { element } else { nil } }
    }
}

/// Bytes to an element tree, by the steps of fixtures/feeds/README.md
/// ("Bytes and XML"). A port of `_parse_xml` in the Python reference.
///
/// Foundation's `XMLParser` (libxml2) is stricter than Android's parser but
/// differs from expat, the reference's parser, in three ways handled here:
/// it decodes by the declared encoding (so the declaration is rewritten to
/// UTF-8), it accepts an element or attribute whose prefix is not bound (so
/// prefixes are tracked), and with any DOCTYPE present it silently drops
/// undefined entities such as `&nbsp;` (so an external DOCTYPE, which is
/// never fetched, is removed before parsing).
enum FeedXML {
    // An internal subset (`<!DOCTYPE rss [ … ]>`) is the entity-expansion attack vector.
    private nonisolated(unsafe) static let internalSubset = #/<!DOCTYPE[^>\[]*\[/#.matchingSemantics(.unicodeScalar)

    // The declaration's encoding pseudo-attribute, whatever its value.
    private nonisolated(unsafe) static let declaredEncoding =
        #/(<\?xml[ \t\n][^>]*?encoding[ \t\n]*=[ \t\n]*)("[^"]*"|'[^']*')/#.matchingSemantics(.unicodeScalar)

    // An external DOCTYPE in the prolog: a name, then nothing, SYSTEM "…" or PUBLIC "…" "…".
    private nonisolated(unsafe) static let externalDoctype =
        #/<!DOCTYPE[ \t\n]+[^ \t\n>\[]+(?:[ \t\n]+(?:SYSTEM[ \t\n]+(?:"[^"]*"|'[^']*')|PUBLIC[ \t\n]+(?:"[^"]*"|'[^']*')[ \t\n]+(?:"[^"]*"|'[^']*')))?[ \t\n]*>/#
        .matchingSemantics(.unicodeScalar)

    // What may come before a DOCTYPE: the declaration, white space, comments and PIs.
    private nonisolated(unsafe) static let prolog =
        #/(?:<\?xml[ \t\n][^>]*\?>)?(?:[ \t\n]+|<!--(?:[^\-]|-[^\-])*-->|<\?[^>]*\?>)*/#.matchingSemantics(
            .unicodeScalar)

    static func parse(_ data: [UInt8]) throws(FeedReadError) -> XMLNode {
        var text = try FeedText.decode(data)
        if text.isEmpty { throw FeedReadError(.notXML, "the document is empty") }
        let head = String(String.UnicodeScalarView(text.unicodeScalars.prefix(4096)))
        if head.contains(internalSubset) {
            throw FeedReadError(.notXML, "a DOCTYPE with an internal subset is refused")
        }
        // The text is handed over as UTF-8, so the declaration must say so.
        if let match = text.prefixMatch(of: declaredEncoding) {
            text.replaceSubrange(match.output.2.startIndex..<match.output.2.endIndex, with: "\"UTF-8\"")
        }
        if let prologEnd = text.prefixMatch(of: prolog)?.range.upperBound,
            let doctype = text[prologEnd...].prefixMatch(of: externalDoctype)
        {
            text.removeSubrange(doctype.range)
        }
        return try build(Data(text.utf8))
    }

    private static func build(_ data: Data) throws(FeedReadError) -> XMLNode {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false  // an external DTD is never fetched
        let builder = TreeBuilder()
        parser.delegate = builder
        let parsed = parser.parse()
        if let failure = builder.failure { throw FeedReadError(.notXML, failure) }
        guard parsed, let root = builder.root else {
            let message = builder.parseError ?? parser.parserError.map { "\($0)" } ?? "not well-formed"
            throw FeedReadError(.notXML, message)
        }
        if !builder.stack.isEmpty { throw FeedReadError(.notXML, "the document ends inside an element") }
        return root
    }

    /// Builds the tree from `XMLParser`'s events and checks what libxml2 lets through.
    private final class TreeBuilder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []
        /// Prefixes in scope, with how many declarations currently bind each.
        var prefixes: [String: Int] = ["xml": 1]
        /// A rule broken that libxml2 does not report.
        var failure: String?
        /// libxml2's own message, which `parserError` leaves out.
        var parseError: String?

        func fail(_ parser: XMLParser, _ message: String) {
            if failure == nil { failure = message }
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
            prefixes[prefix, default: 0] += 1
        }

        func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
            prefixes[prefix, default: 1] -= 1
        }

        private func isBound(_ qualifiedName: String) -> Bool {
            guard let colon = qualifiedName.firstIndex(of: ":") else { return true }
            return (prefixes[String(qualifiedName[..<colon])] ?? 0) > 0
        }

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String] = [:]
        ) {
            if root != nil, stack.isEmpty { return fail(parser, "content after the root element") }
            if let qualifiedName, !isBound(qualifiedName) {
                return fail(parser, "unbound prefix in <\(qualifiedName)>")
            }
            var plain: [String: String] = [:]
            for (name, value) in attributes {
                if !isBound(name) { return fail(parser, "unbound prefix in attribute \(name)") }
                if value.unicodeScalars.contains(where: FeedText.isForbidden) {
                    return fail(parser, "a reference to a forbidden character")
                }
                // Prefixed attributes have a namespace; the reader only reads plain ones.
                if !name.contains(":") { plain[name] = value }
            }
            let element = XMLNode(namespace: namespaceURI ?? "", name: elementName, attributes: plain)
            if let parent = stack.last { parent.children.append(.element(element)) } else { root = element }
            stack.append(element)
        }

        func parser(
            _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?
        ) {
            stack.removeLast()
        }

        private func characters(_ parser: XMLParser, _ text: String) {
            if text.unicodeScalars.contains(where: FeedText.isForbidden) {
                return fail(parser, "a reference to a forbidden character")
            }
            guard let current = stack.last else {
                if text.unicodeScalars.contains(where: { !FeedText.isXMLSpace($0) }) {
                    fail(parser, "text outside the root element")
                }
                return
            }
            current.children.append(.text(text))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            characters(parser, string)
        }

        func parser(_ parser: XMLParser, foundIgnorableWhitespace whitespaceString: String) {
            characters(parser, whitespaceString)
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            characters(parser, String(decoding: block, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
            let message = (parseError as NSError).userInfo["NSXMLParserErrorMessage"] as? String
            if self.parseError == nil { self.parseError = message?.trimmingCharacters(in: .newlines) }
        }
    }
}
