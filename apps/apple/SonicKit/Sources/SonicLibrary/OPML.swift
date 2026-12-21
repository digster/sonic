import Foundation
import SonicModel

/// One show listed in an OPML file.
public struct OPMLOutline: Sendable, Equatable {
    public let feedURL: String
    public let title: String?
}

/// Why an OPML file could not be read; `message` is written to be shown.
public struct OPMLError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String

    public var description: String { message }
}

/// Reads the shows from an OPML subscription list, such as the one
/// `sonic-tools spotify-import` writes or another podcast app exports: every
/// `outline` with an `xmlUrl`, at any depth (folders nest outlines), in order,
/// each feed once. The same rules as the phone's `Opml.read`.
public enum OPML {
    public static func read(_ data: Data) throws(OPMLError) -> [OPMLOutline] {
        let collector = OutlineCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        // An OPML file never needs entities from outside itself.
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "unknown error"
            throw OPMLError(message: "The file is not well-formed: \(reason)")
        }
        guard collector.rootName == "opml" else { throw OPMLError(message: "The file is not an OPML list.") }
        return collector.outlines
    }
}

/// Collects outlines as `XMLParser` reports elements. Used on one thread, by one parse.
private final class OutlineCollector: NSObject, XMLParserDelegate {
    private(set) var rootName: String?
    private(set) var outlines: [OPMLOutline] = []
    // Feed addresses compare as written: two spellings are two feeds.
    private var seen = Set<[UInt8]>()

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        if rootName == nil { rootName = elementName }
        guard elementName == "outline", let raw = attributes["xmlUrl"] else { return }
        let url = String(raw.unicodeScalars.trimmingWhitespace)
        guard !url.isEmpty, seen.insert(Array(url.utf8)).inserted else { return }
        let title = (attributes["title"] ?? attributes["text"]).map { String($0.unicodeScalars.trimmingWhitespace) }
        outlines.append(OPMLOutline(feedURL: url, title: title?.isEmpty == false ? title : nil))
    }
}
