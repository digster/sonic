import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import SwiftUI

/// An episode's transcript. A click on a paragraph plays from there. While the
/// episode plays, the paragraph being said is marked and kept in sight, until
/// the page is scrolled by hand; a button goes back to it. The field at the top
/// lists the paragraphs that match.
struct TranscriptView: View {
    @Environment(AppModel.self) private var model
    let ref: EpisodeRef
    /// The paragraph that search found: the page opens there, with it marked.
    var found: Int?
    @Query private var transcripts: [EpisodeTranscript]
    /// What asking for it came to; nil while it is on its way.
    @State private var result: TranscriptResult?
    /// Bumped to ask again.
    @State private var attempts = 0

    init(ref: EpisodeRef, found: Int? = nil) {
        self.ref = ref
        self.found = found
        _transcripts = Query(EpisodeTranscript.withKey(ref))
    }

    var body: some View {
        Group {
            switch result {
            case nil:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .found(let paragraphs):
                TranscriptText(
                    ref: ref, paragraphs: paragraphs, found: found, isMade: transcripts.first?.isMade ?? false)
            case .missing:
                ContentUnavailableView(
                    "No transcript", systemImage: "text.quote",
                    description: Text("There is nothing Sonic can read in this episode’s transcript."))
            case .failed(let reason):
                ContentUnavailableView {
                    Label("The transcript could not be downloaded", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(reason)
                } actions: {
                    Button("Try Again") { attempts += 1 }
                }
            }
        }
        .navigationTitle("Transcript")
        .task(id: attempts) {
            result = nil
            result = await model.library.transcript(of: ref)
        }
    }
}

/// The paragraphs, for reading, searching and playing from.
private struct TranscriptText: View {
    @Environment(AppModel.self) private var model
    let ref: EpisodeRef
    let paragraphs: [TranscriptParagraph]
    let found: Int?
    /// Whether Sonic wrote it down, which it does with mistakes.
    let isMade: Bool
    @State private var search = ""
    /// The paragraph being said, when this episode is the one in the player.
    @State private var current: Int?
    /// Scrolling by hand stops the page from following the episode; so does opening it at a place.
    @State private var follows: Bool

    init(ref: EpisodeRef, paragraphs: [TranscriptParagraph], found: Int?, isMade: Bool) {
        self.ref = ref
        self.paragraphs = paragraphs
        self.found = found
        self.isMade = isMade
        _follows = State(initialValue: found == nil)
    }

    var body: some View {
        let terms = SearchTerms(search)
        let shown = TranscriptRow.rows(paragraphs, matching: terms)
        ScrollViewReader { page in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { row in
                        TranscriptParagraphView(row: row, isCurrent: row.id == current, isFound: row.id == found) {
                            play(from: row.paragraph)
                        }
                    }
                }
                .frame(maxWidth: 760)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .onScrollPhaseChange { _, phase in
                // Its own scrolling is `.animating`.
                if phase == .interacting || phase == .tracking { follows = false }
            }
            .onAppear { if let found { page.scrollTo(found, anchor: Self.place) } }
            .onChange(of: current) { if terms.isEmpty { follow(page) } }
            .onChange(of: follows) { follow(page) }
            .onChange(of: terms.isEmpty) { if terms.isEmpty { follow(page, animated: false) } }
            .overlay(alignment: .bottom) {
                if !follows, current != nil, terms.isEmpty {
                    Button("Back to Now", systemImage: "arrow.down.to.line") { follows = true }
                        // It floats over what is said, as the player does.
                        .buttonStyle(.glassProminent)
                        .padding(16)
                }
            }
        }
        .overlay {
            if shown.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Search the transcript", text: $search, prompt: Text("Search the transcript"))
                    .textFieldStyle(.roundedBorder)
                if isMade {
                    Text("Written down by your Mac, which mishears names now and then.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem {
                Button("Copy Transcript", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(TranscriptRow.text(paragraphs), forType: .string)
                }
                .help("Copy the whole transcript")
            }
        }
        // The player says where it is twice a second. A view of its own hears that,
        // so the page is drawn again only when the paragraph changes.
        .background { CurrentParagraph(ref: ref, paragraphs: paragraphs, current: $current) }
    }

    private func follow(_ page: ScrollViewProxy, animated: Bool = true) {
        guard follows, let current else { return }
        if animated {
            withAnimation { page.scrollTo(current, anchor: Self.place) }
        } else {
            page.scrollTo(current, anchor: Self.place)
        }
    }

    /// Where on the page the paragraph that matters is put.
    private static let place = UnitPoint(x: 0.5, y: 0.33)

    private func play(from paragraph: TranscriptParagraph) {
        guard let start = paragraph.startMs else { return }
        model.play(ref, from: Double(start) / 1000)
    }
}

/// Keeps `current` at the paragraph being said; nil while another episode is in the player.
private struct CurrentParagraph: View {
    @Environment(AppModel.self) private var model
    let ref: EpisodeRef
    let paragraphs: [TranscriptParagraph]
    @Binding var current: Int?

    var body: some View {
        let player = model.player
        let index = player.episode?.ref == ref ? paragraphs.index(at: player.position) : nil
        Color.clear
            .onChange(of: index, initial: true) { current = index }
    }
}

/// A paragraph as the page lists it.
struct TranscriptRow: Identifiable, Equatable {
    /// Its place in the whole transcript, also when a search lists only some.
    let id: Int
    let paragraph: TranscriptParagraph
    /// Who speaks is said when it changes, and over the first of what a search found.
    let namesSpeaker: Bool

    static func rows(_ paragraphs: [TranscriptParagraph], matching terms: SearchTerms) -> [TranscriptRow] {
        var rows: [TranscriptRow] = []
        for (index, paragraph) in paragraphs.enumerated() where terms.matches(paragraph.text, paragraph.speaker) {
            let changes = rows.last.map { $0.paragraph.speaker != paragraph.speaker } ?? true
            rows.append(
                TranscriptRow(id: index, paragraph: paragraph, namesSpeaker: changes && paragraph.speaker != nil))
        }
        return rows
    }

    /// The whole transcript as text: "Ada: Hello.", a line between paragraphs.
    static func text(_ paragraphs: [TranscriptParagraph]) -> String {
        rows(paragraphs, matching: SearchTerms(""))
            .map { row in
                row.namesSpeaker ? "\(row.paragraph.speaker ?? ""): \(row.paragraph.text)" : row.paragraph.text
            }
            .joined(separator: "\n\n")
    }
}

private struct TranscriptParagraphView: View {
    let row: TranscriptRow
    let isCurrent: Bool
    let isFound: Bool
    let play: () -> Void

    var body: some View {
        let start = row.paragraph.startMs
        Button(action: play) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    if let start {
                        Text(BookmarkedEpisode.moment(start / 1000))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if row.namesSpeaker, let speaker = row.paragraph.speaker {
                        Text(speaker)
                            .fontWeight(.semibold)
                    }
                }
                .font(.callout)
                Text(row.paragraph.text)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(background, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .disabled(start == nil)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .contextMenu {
            if start != nil { Button("Play from Here", systemImage: "play", action: play) }
            Button("Copy", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.paragraph.text, forType: .string)
            }
        }
    }

    private var background: AnyShapeStyle {
        if isCurrent { return AnyShapeStyle(.tint.opacity(0.18)) }
        return isFound ? AnyShapeStyle(.yellow.opacity(0.22)) : AnyShapeStyle(.clear)
    }
}

/// Opens an episode's transcript; there is no button when its feed names none.
struct TranscriptButton: View {
    @Environment(AppModel.self) private var model
    @Query private var transcripts: [EpisodeTranscript]
    let ref: EpisodeRef
    /// The player bar has room for the picture only.
    var iconOnly = false

    init(ref: EpisodeRef, iconOnly: Bool = false) {
        self.ref = ref
        self.iconOnly = iconOnly
        _transcripts = Query(EpisodeTranscript.withKey(ref))
    }

    var body: some View {
        if !transcripts.isEmpty {
            let button = Button("Transcript", systemImage: "text.quote") { model.openTranscript(ref) }
                .help("Read the episode’s transcript")
            if iconOnly {
                button
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            } else {
                button
            }
        }
    }
}
