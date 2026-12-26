import Foundation
import SonicModel
import SwiftData

/// When the shows were last updated, by id: when the latest episode in their feed came out, in
/// milliseconds since 1970. It is what sorting by recently updated goes by (`LibrarySort`). A
/// show without episodes is not in it.
public typealias LastUpdated = [String: Int64]

extension Library {
    /// When every followed show was last updated.
    ///
    /// It asks for one episode of each show, on a context of its own and off the main thread:
    /// ask again when `onEpisodesChange` says so, not with every save.
    @concurrent
    public func lastUpdated() async -> LastUpdated {
        var updated = LastUpdated()
        do {
            let context = ModelContext(store.modelContainer)
            var shows = FetchDescriptor<Show>()
            shows.propertiesToFetch = [\.showID]
            for show in try context.fetch(shows) {
                updated[show.showID] = try context.fetch(Episode.latest(of: show.showID)).first?.listedAt
            }
        } catch {
            SonicLog.db.error("could not read what was updated: \(String(describing: error), privacy: .public)")
        }
        return updated
    }

    /// Calls `listener`, from any thread, after each save that can change `lastUpdated`: new
    /// episodes, and ones that changed or left their feed. There is one listener.
    public func onEpisodesChange(_ listener: @escaping @Sendable () -> Void) {
        store.episodeChanges.listen(listener)
    }
}

extension Episode {
    /// The latest episode in a show's feed.
    fileprivate static func latest(of showID: String) -> FetchDescriptor<Episode> {
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.showID == showID && $0.inFeed },
            sortBy: [SortDescriptor(\.listedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        descriptor.propertiesToFetch = [\.listedAt]
        return descriptor
    }
}
