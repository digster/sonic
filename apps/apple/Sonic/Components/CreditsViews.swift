import SonicDirectory
import SonicFeed
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Who is behind a show or in an episode, on one line that scrolls sideways; a
/// click opens a person's page.
struct PeopleRow: View {
    @Environment(\.openURL) private var openURL
    let people: [Person]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 20) {
                ForEach(people, id: \.self) { person in
                    let link = person.link.flatMap(URL.init(string:))
                    Button {
                        if let link { openURL(link) }
                    } label: {
                        HStack(spacing: 8) {
                            Artwork(address: person.imageURL, title: person.name, size: ArtworkSize.person)
                                .clipShape(.circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(person.name).lineLimit(1)
                                Text(person.role.localizedCapitalized)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(link != nil)
                    .help(link?.host() ?? "")
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// Opens the publisher's page for supporting the show, or a menu when there are several.
struct SupportButton: View {
    let funding: [Funding]

    var body: some View {
        // An address that is none to the system leads nowhere.
        let ways = funding.compactMap { way in URL(string: way.url).map { (way.text ?? way.url, $0) } }
        if ways.count == 1, let (text, url) = ways.first {
            Link(destination: url) { Label("Support the Show", systemImage: "heart") }
                .buttonStyle(.bordered)
                .help(text)
        } else if !ways.isEmpty {
            Menu("Support the Show", systemImage: "heart") {
                ForEach(ways, id: \.1) { text, url in Link(text, destination: url) }
            }
            .fixedSize()
        }
    }
}

/// The shows that a show recommends, each with Follow; a click opens one. Feeds give
/// little but their addresses, so the top of each show's own feed is read, for its
/// name, once its row comes into sight.
struct RecommendedView: View {
    @Environment(AppModel.self) private var model
    @Query private var credits: [FeedCredits]
    @Query private var shows: [Show]
    @State private var known: [String: DirectoryShow] = [:]

    init(showID: String) {
        _credits = Query(FeedCredits.ofShow(showID))
    }

    var body: some View {
        let followed = FollowedShows(
            library: shows.map { ($0.feedURL, $0.showID) }, followedFromSearch: model.search.followedFeeds)
        List(credits.first?.credits.recommended ?? [], id: \.feedURL) { recommended in
            let show =
                known[recommended.feedURL]
                ?? DirectoryShow(id: 0, feedURL: recommended.feedURL, title: recommended.title)
            let id = followed.showID(forFeed: recommended.feedURL)
            NavigationLink(value: id.map(Route.show) ?? .preview(.init(feedURL: show.feedURL, listing: show))) {
                DirectoryShowRow(show: show, followedID: id)
            }
            .task { await name(recommended) }
        }
        .navigationTitle("Recommended by This Show")
    }

    private func name(_ show: Recommendation) async {
        guard known[show.feedURL] == nil,
            case .preview(let preview) = await model.library.previewHead(show.feedURL)
        else { return }
        known[show.feedURL] = DirectoryShow(
            id: 0, feedURL: show.feedURL, title: preview.title ?? show.title, author: preview.author,
            artworkURL: preview.imageURL)
    }
}
