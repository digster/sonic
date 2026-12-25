import Foundation
import Observation
import SonicLibrary
import SonicModel
import SwiftUI

/// The order the sidebar lists playlists and shows in: what was chosen, which this Mac
/// keeps, and when each of them was last heard, which "Recents" goes by.
@MainActor
@Observable
final class SidebarOrder {
    var sort: LibrarySort { didSet { defaults.set(sort.rawValue, forKey: Self.key) } }
    /// Nil until the history has been read, so that no list appears in an order it does not keep.
    private(set) var lastHeard: LastHeard?

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let defaults: UserDefaults
    /// The episode that began to play last while the sidebar was there. It stays when it is
    /// paused: its show would drop from the top until the history has the stretch.
    @ObservationIgnored private var started: ListeningStretch?
    @ObservationIgnored private var isReading = false
    /// Something changed while the history was being read.
    @ObservationIgnored private var isStale = false

    private static let key = "library.sort"

    init(library: Library, defaults: UserDefaults) {
        self.library = library
        self.defaults = defaults
        // One a newer version wrote is not known here: the default stands in.
        sort = defaults.string(forKey: Self.key).flatMap(LibrarySort.init(rawValue:)) ?? LibrarySort()
        library.onHeardChange { [weak self] in Task { await self?.read() } }
        read()
    }

    /// Notes that `episode` plays; nil when nothing does.
    func playing(_ episode: EpisodeRef?) {
        guard let episode else { return }
        started = ListeningStretch(
            episode: episode, startedAt: Instant.now().millisecondsSinceEpoch, listenedSec: 0, completed: false)
        read()
    }

    /// Reads when everything was last heard. A sync can bring many changes one after another:
    /// however many come while it reads, it reads once more.
    private func read() {
        isStale = true
        guard !isReading else { return }
        isReading = true
        Task {
            while isStale {
                isStale = false
                let heard = await library.lastHeard(with: started)
                if heard != lastHeard { lastHeard = heard }
            }
            isReading = false
        }
    }
}

/// The control above the sidebar's playlists and shows: it says how they are sorted, and
/// its menu changes that.
struct LibrarySortMenu: View {
    @Binding var sort: LibrarySort

    var body: some View {
        Menu {
            LibrarySortChoices(sort: $sort)
        } label: {
            // Not a `Label`: a sidebar draws its symbol larger and fainter than the words.
            HStack(spacing: 4) {
                Image(systemName: sort.isAscending ? "arrow.up" : "arrow.down")
                    .imageScale(.small)
                Text(sort.order.title)
            }
            .foregroundStyle(.secondary)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        // Not borderless: AppKit draws that one, and its arrow cannot be seen in a dark sidebar.
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        // In line with the rows' badges.
        .padding(.trailing, 4)
        .help("Sort your playlists and shows")
        .accessibilityLabel("Sort by")
        .accessibilityValue("\(sort.order.title), \(sort.order.direction(reversed: sort.reversed))")
    }
}

/// The menu's items: the orders, then the two ways round of the one chosen. As in Spotify,
/// choosing the order that is chosen turns it round too.
struct LibrarySortChoices: View {
    @Binding var sort: LibrarySort

    var body: some View {
        Section("Sort By") {
            ForEach(LibrarySort.Order.allCases, id: \.self) { order in
                Toggle(
                    order.title, isOn: Binding(get: { sort.order == order }, set: { _ in sort = sort.choosing(order) }))
            }
        }
        Section {
            ForEach([false, true], id: \.self) { reversed in
                Toggle(
                    sort.order.direction(reversed: reversed),
                    isOn: Binding(
                        get: { sort.reversed == reversed },
                        set: { _ in sort = LibrarySort(sort.order, reversed: reversed) }))
            }
        }
    }
}

extension LibrarySort.Order {
    var title: String {
        switch self {
        case .recents: "Recents"
        case .added: "Recently Added"
        case .alphabetical: "Alphabetical"
        }
    }

    /// What a way round is called for this order.
    func direction(reversed: Bool) -> String {
        switch self {
        case .recents, .added: reversed ? "Oldest First" : "Latest First"
        case .alphabetical: reversed ? "Z to A" : "A to Z"
        }
    }
}
