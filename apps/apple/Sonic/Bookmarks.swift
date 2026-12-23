import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// What the bookmark sheet is open for: a new bookmark (`bookmarkID` is nil) or
/// one that is there. It holds the episode and the moment, not "what is playing
/// now", which may move on while the note is written.
struct BookmarkRequest: Identifiable, Equatable {
    let ref: EpisodeRef
    let positionSec: Int64
    var bookmarkID: String?
    var note: String?

    var id: String { bookmarkID ?? "new" }

    init(ref: EpisodeRef, positionSec: Int64, bookmarkID: String? = nil, note: String? = nil) {
        self.ref = ref
        self.positionSec = positionSec
        self.bookmarkID = bookmarkID
        self.note = note
    }

    init(_ bookmark: BookmarkSummary) {
        self.init(
            ref: bookmark.episode, positionSec: bookmark.positionSec, bookmarkID: bookmark.id, note: bookmark.note)
    }
}

/// Bookmarks: what the player, the pages and the menus ask for.
extension AppModel {
    /// Opens the sheet for the moment that is playing.
    func bookmarkThisMoment() {
        guard let ref = player.episode?.ref else { return }
        bookmarkRequest = BookmarkRequest(ref: ref, positionSec: Int64(max(0, player.position)))
    }

    /// Makes the bookmark, or gives one that is there its new note.
    func save(_ request: BookmarkRequest, note: String) {
        listen("could not save a bookmark in \(request.ref)") {
            if let id = request.bookmarkID {
                try await $0.setNote(note, ofBookmark: id)
            } else {
                try await $0.addBookmark(at: request.positionSec, in: request.ref, note: note)
            }
        }
    }

    func removeBookmark(_ id: String) {
        listen("could not remove bookmark \(id)") { try await $0.removeBookmark(id) }
    }
}

extension Bookmark {
    /// The bookmark as the shared rules (their order, the Markdown) take it,
    /// with the library's own copy of its episode first.
    func summary(_ episode: EpisodeSummary?) -> BookmarkSummary {
        BookmarkSummary(
            id: bookmarkID, episode: ref, positionSec: positionSec, note: note, madeAt: madeAt,
            title: episode?.title ?? title, showTitle: episode?.showTitle ?? showTitle,
            publishedAt: episode?.publishedAt ?? publishedAt)
    }
}

/// Bookmarks (a sidebar place): every bookmark, by episode, the one bookmarked
/// last first. They can be copied or saved as Markdown.
struct BookmarksView: View {
    @Query private var bookmarks: [Bookmark]

    var body: some View {
        WithEpisodes(HistoryRows.distinct(bookmarks.map(\.ref))) { episodes in
            BookmarkList(
                episodes: BookmarkedEpisode.episodes(of: bookmarks.map { $0.summary(episodes.summary($0.ref)) }),
                index: episodes)
        }
        .overlay {
            if bookmarks.isEmpty {
                ContentUnavailableView {
                    Label("No bookmarks yet", systemImage: SidebarItem.bookmarks.systemImage)
                } description: {
                    Text("Click the flag in the player, or press ⌘B, to mark a moment and write a note about it.")
                }
            }
        }
        .navigationTitle("Bookmarks")
    }
}

private struct BookmarkList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.calendar) private var calendar
    @State private var isExporterShown = false
    let episodes: [BookmarkedEpisode]
    let index: EpisodeIndex

    var body: some View {
        List {
            ForEach(episodes) { group in
                Section {
                    ForEach(group.bookmarks) { BookmarkRow(bookmark: $0) }
                } header: {
                    header(group)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Menu("Export", systemImage: "square.and.arrow.up") {
                    Button("Save as Markdown…") { isExporterShown = true }
                    Button("Copy as Markdown") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(markdown, forType: .string)
                    }
                }
                .disabled(episodes.isEmpty)
                .help("Save or copy every bookmark as Markdown")
            }
        }
        .fileExporter(
            isPresented: $isExporterShown, document: MarkdownFile(text: markdown),
            contentType: MarkdownFile.type, defaultFilename: "Sonic bookmarks"
        ) { result in
            if case .failure(let error) = result {
                SonicLog.app.error("could not export the bookmarks: \(error)")
                model.notice = Notice(title: "The file could not be saved", message: error.localizedDescription)
            }
        }
    }

    private var markdown: String { BookmarkedEpisode.markdown(episodes, calendar: calendar) }

    /// The episode over its bookmarks; a click opens its page.
    private func header(_ group: BookmarkedEpisode) -> some View {
        let details = group.bookmarks.first
        return Button {
            model.openEpisodePage(group.episode)
        } label: {
            HStack(spacing: 10) {
                Artwork(address: index.summary(group.episode)?.artworkURL, title: details?.showTitle, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(details?.title ?? "Untitled episode")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(details?.showTitle ?? "")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Open the episode’s page")
        .padding(.vertical, 4)
    }
}

/// A bookmark: its moment, which plays from there, and its note.
struct BookmarkRow: View {
    @Environment(AppModel.self) private var model
    let bookmark: BookmarkSummary

    var body: some View {
        let moment = BookmarkedEpisode.moment(bookmark.positionSec)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(moment, action: play)
                .buttonStyle(.themedLink)
                .monospacedDigit()
                .frame(minWidth: 56, alignment: .trailing)
                .help("Play from \(moment)")
            Text(bookmark.note ?? "No note")
                .foregroundStyle(bookmark.note == nil ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit Bookmark", systemImage: "pencil") { model.bookmarkRequest = BookmarkRequest(bookmark) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Change the note")
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Play from Here", systemImage: "play", action: play)
            Button("Edit Note…", systemImage: "pencil") { model.bookmarkRequest = BookmarkRequest(bookmark) }
            Divider()
            Button("Remove Bookmark", systemImage: "trash", role: .destructive) { model.removeBookmark(bookmark.id) }
        }
    }

    private func play() {
        model.play(bookmark.episode, from: Double(bookmark.positionSec))
    }
}

/// An episode's bookmarks, on its page.
struct EpisodeBookmarks: View {
    @Query private var bookmarks: [Bookmark]

    init(ref: EpisodeRef) {
        _bookmarks = Query(Bookmark.ofEpisode(ref))
    }

    var body: some View {
        if !bookmarks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bookmarks")
                    .font(.headline)
                ForEach(BookmarkedEpisode.episodes(of: bookmarks.map { $0.summary(nil) }).flatMap(\.bookmarks)) {
                    BookmarkRow(bookmark: $0)
                }
            }
        }
    }
}

/// Asks for a bookmark's note, which may stay empty. One that is there already can be removed.
struct BookmarkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var note: String
    @FocusState private var isNoteFocused: Bool
    private let request: BookmarkRequest

    init(request: BookmarkRequest) {
        self.request = request
        _note = State(initialValue: request.note ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bookmark at \(BookmarkedEpisode.moment(request.positionSec))")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            // Return saves; Option-Return starts another line.
            TextField("Note", text: $note, prompt: Text("Note (optional)"), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...10)
                .focused($isNoteFocused)
                .onSubmit(save)
            HStack {
                if let id = request.bookmarkID {
                    Button("Remove", role: .destructive) {
                        model.removeBookmark(id)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { isNoteFocused = true }
    }

    private func save() {
        model.save(request, note: note)
        dismiss()
    }
}

/// The player's flag: bookmarks the moment that is playing.
struct BookmarkButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Bookmark This Moment", systemImage: "flag") { model.bookmarkThisMoment() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(model.player.episode == nil)
            .help("Bookmark this moment (⌘B)")
    }
}

/// A Markdown file, for the save panel. Sonic only writes them.
struct MarkdownFile: FileDocument {
    static let type = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    static let readableContentTypes = [type]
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
