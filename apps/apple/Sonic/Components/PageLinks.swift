import SonicLibrary
import SonicModel
import SwiftUI

/// An episode's title, which opens its page.
struct EpisodeTitleLink: View {
    @Environment(AppModel.self) private var model
    let ref: EpisodeRef
    let title: String?
    /// Its colour until it is pointed at.
    var rest: HierarchicalShapeStyle = .primary
    /// The player is there whatever the page is: from it, a search ends.
    var leavesSearch = false

    var body: some View {
        Button {
            model.open(.episode(showID: ref.showID, guid: ref.guid), leavingSearch: leavesSearch)
        } label: {
            Text(title ?? "Untitled episode")
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.quietLink(rest))
    }
}

/// The name of an episode's show, which opens the show's page; plain text when there is
/// none to open.
struct ShowNameLink: View {
    @Environment(AppModel.self) private var model
    let name: String
    /// The show's page (`EpisodeSummary.showRoute`).
    let route: Route?
    var leavesSearch = false

    var body: some View {
        if let route {
            Button(name) { model.open(route, leavingSearch: leavesSearch) }
                .buttonStyle(.quietLink(.secondary))
        } else {
            Text(name)
                .foregroundStyle(.secondary)
        }
    }
}

extension EpisodeSummary {
    /// The page of the episode's show: the library's, or for a show that is not followed
    /// the one read from its feed. Nil when not even the feed is known.
    var showRoute: Route? {
        if isFollowed { return .show(ref.showID) }
        return feedURL.map { .preview(ShowPreviewRequest(feedURL: $0, listing: nil)) }
    }
}
