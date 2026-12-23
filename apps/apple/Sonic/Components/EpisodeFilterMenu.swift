import SonicModel
import SwiftUI

/// Narrows a list of episodes: by how far they have been heard, whether they are
/// on this Mac or saved, and their length. The icon is filled while it does.
struct EpisodeFilterMenu: View {
    @Binding var filter: EpisodeFilter

    var body: some View {
        Menu {
            Picker("Listened", selection: $filter.listened) {
                Text("Any").tag(EpisodeFilter.Listened?.none)
                ForEach(EpisodeFilter.Listened.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            .pickerStyle(.inline)
            Picker("Length", selection: $filter.length) {
                Text("Any").tag(EpisodeFilter.Length?.none)
                ForEach(EpisodeFilter.Length.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            .pickerStyle(.inline)
            Section("Only") {
                Toggle("Downloaded", isOn: $filter.downloaded)
                Toggle("Saved", isOn: $filter.saved)
            }
            Divider()
            Button("Clear Filters") { filter = EpisodeFilter() }
                .disabled(filter.isEmpty)
        } label: {
            Label(
                filter.isEmpty ? "Filter" : filter.summary,
                systemImage: "line.3.horizontal.decrease.circle" + (filter.isEmpty ? "" : ".fill"))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .help("Show only some of the episodes")
    }
}

extension EpisodeFilter {
    /// "Unplayed, Saved": what is set, for the menu's label.
    var summary: String {
        [listened?.title, downloaded ? "Downloaded" : nil, saved ? "Saved" : nil, length?.title]
            .compactMap(\.self).joined(separator: ", ")
    }
}

extension EpisodeFilter.Listened {
    fileprivate var title: String {
        switch self {
        case .unplayed: "Unplayed"
        case .inProgress: "In Progress"
        case .played: "Played"
        }
    }
}

extension EpisodeFilter.Length {
    fileprivate var title: String {
        switch self {
        case .short: "Under 30 min"
        case .medium: "30 to 60 min"
        case .long: "Over an hour"
        }
    }
}

/// A search field for the page it is on, small enough to sit beside a heading.
struct PageSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        // A heading's own weight would reach in here.
        .font(.body)
        .fontWeight(.regular)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
        .frame(width: 200)
    }
}
