import SwiftUI
import UniformTypeIdentifiers

/// A text file for the save panel, in one of the kinds Sonic writes. It only writes them.
struct TextFile: FileDocument {
    /// Bookmarks and their notes.
    static let markdown = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    /// A subscription list; the system has no type of its own for it.
    static let opml = UTType(filenameExtension: "opml", conformingTo: .xml) ?? .xml

    static let readableContentTypes = [markdown, opml]
    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
