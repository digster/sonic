import Foundation
import SonicModel
import SwiftData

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

/// A followed show, as an export writes it.
public struct OPMLShow: Sendable, Equatable {
    public let feedURL: String
    public let title: String?
    /// The show's website.
    public let link: String?
    public let folder: String?

    public init(feedURL: String, title: String?, link: String?, folder: String?) {
        self.feedURL = feedURL
        self.title = title
        self.link = link
        self.folder = folder
    }
}

/// OPML subscription lists, which podcast apps pass their shows on in.
public enum OPML {
    /// Reads the shows from a list, such as the one `sonic-tools spotify-import`
    /// writes or another podcast app exports: every `outline` with an `xmlUrl`, at
    /// any depth (folders nest outlines), in order, each feed once. The same rules
    /// as the phone's `Opml.read`.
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

    /// Writes `shows`, given in any order, as a list made at `madeAt` (milliseconds
    /// since 1970): the folders with their shows, then the shows in none. The rules
    /// and their cases are shared with the phone (fixtures/opml-export), so the same
    /// library gives the same file from either app.
    public static func write(_ shows: [OPMLShow], madeAt: Int64) -> String {
        var folders: [ExactString: [ExportedShow]] = [:]
        var loose: [ExportedShow] = []
        for show in shows.map(ExportedShow.init).sorted(by: { $0.order < $1.order }) {
            if let folder = show.folder {
                folders[ExactString(folder), default: []].append(show)
            } else {
                loose.append(show)
            }
        }

        var lines = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<opml version="2.0">"#,
            "  <head>",
            "    <title>Sonic subscriptions</title>",
            "    <dateCreated>\(rfc822(madeAt))</dateCreated>",
            "  </head>",
            "  <body>",
        ]
        let shelves = folders.sorted { SortKey($0.key.value) < SortKey($1.key.value) }
        for (name, held) in shelves {
            let name = escaped(name.value)
            lines.append(#"    <outline text="\#(name)" title="\#(name)">"#)
            lines += held.map { "      " + $0.outline }
            lines.append("    </outline>")
        }
        lines += loose.map { "    " + $0.outline }
        lines += ["  </body>", "</opml>"]
        return lines.map { $0 + "\n" }.joined()
    }

    /// Text by how it reads once folded, as a search folds it, then by what it
    /// is, then by a show's address. The system's own order for titles depends
    /// on the language, so the two apps would not agree on it.
    private struct SortKey: Comparable {
        let parts: [ExactString]

        init(_ text: String, address: String = "") {
            parts = [SearchTerms.reading(text), text, address].map(ExactString.init)
        }

        static func < (lhs: SortKey, rhs: SortKey) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
    }

    /// A show with its text made ready to be written.
    private struct ExportedShow {
        let folder: String?
        let outline: String
        let order: SortKey

        init(_ show: OPMLShow) {
            let title = written(show.title) ?? show.feedURL
            let text = escaped(title)
            let link = show.link.map { #" htmlUrl="\#(escaped($0))""# } ?? ""
            folder = written(show.folder)
            order = SortKey(title, address: show.feedURL)
            outline =
                #"<outline type="rss" text="\#(text)" title="\#(text)" xmlUrl="\#(escaped(show.feedURL))"\#(link)/>"#
        }
    }

    /// A title or a folder's name without what XML 1.0 cannot hold, on one line; nil when nothing is left.
    private static func written(_ text: String?) -> String? {
        guard let text else { return nil }
        let kept = String(String.UnicodeScalarView(text.unicodeScalars.filter(isAllowedInXML))).collapsingWhitespace
        return kept.isEmpty ? nil : kept
    }

    /// XML 1.0's `Char`. A Swift string holds no halves of surrogate pairs to begin with.
    private static func isAllowedInXML(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x9, 0xA, 0xD, 0x20...0xFFFD, 0x10000...0x10FFFF: true
        default: false
        }
    }

    /// `text` between double quotes.
    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
            .replacing("\"", with: "&quot;")
    }

    /// The date as OPML has it, in English and GMT whatever the Mac is set to.
    private static func rfc822(_ milliseconds: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: Date(timeIntervalSince1970: Double(milliseconds / 1000)))
    }
}

extension LibraryStore {
    /// Every followed show, as an export writes it.
    func showsToExport() throws -> [OPMLShow] {
        try modelContext.fetch(FetchDescriptor<Show>()).map {
            OPMLShow(feedURL: $0.feedURL, title: $0.title, link: $0.link, folder: $0.folder)
        }
    }
}

extension Library {
    /// The followed shows as an OPML list, private feeds' keys included; nil when there are none.
    public func exportOPML() async throws -> String? {
        let shows = try await store.showsToExport()
        guard !shows.isEmpty else { return nil }
        SonicLog.feed.info("OPML export: \(shows.count) shows")
        return OPML.write(shows, madeAt: clock.now().millisecondsSinceEpoch)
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
