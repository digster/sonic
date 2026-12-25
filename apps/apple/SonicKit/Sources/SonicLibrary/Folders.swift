import Foundation
import SonicModel
import SwiftData

/// A folder and the shows that carry its name. A folder is nothing more than
/// that name (`ShowFolder`), so it is made from the shows and never stored.
public struct FolderOfShows: Identifiable {
    public let name: String
    public let shows: [Show]

    public var id: ExactString { ExactString(name) }
}

/// A place in the list of shows: a folder, or a show that is in none.
public enum ShelfItem: Identifiable {
    case folder(FolderOfShows)
    case show(Show)

    /// A folder can be called what a show's id is.
    public enum ID: Hashable {
        case folder(ExactString)
        case show(String)
    }

    public var id: ID {
        switch self {
        case .folder(let folder): .folder(folder.id)
        case .show(let show): .show(show.showID)
        }
    }
}

/// Shows put in their folders: the folders by name, and the shows that are in none. The
/// sidebar lists them one among the other (`LibrarySort.shelved`).
public struct ShelvedShows {
    public let folders: [FolderOfShows]
    public let loose: [Show]

    /// `shows` in the order to list them in, which each folder keeps.
    public init(_ shows: [Show]) {
        var held: [ExactString: [Show]] = [:]
        var loose: [Show] = []
        for show in shows {
            if let folder = show.folder {
                held[ExactString(folder), default: []].append(show)
            } else {
                loose.append(show)
            }
        }
        folders = held.map { FolderOfShows(name: $0.key.value, shows: $0.value) }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        self.loose = loose
    }
}

extension LibraryStore {
    /// Puts shows in the folder called `name`, or in none (nil). Returns the
    /// folder used; nil for none, and for a name that is no name, which moves nothing.
    func move(_ showIDs: [String], toFolder name: String?, now: Int64) throws -> String? {
        let shows = try modelContext.fetch(FetchDescriptor<Show>())
        var folder: String?
        if let name {
            folder = ShowFolder.named(name, existing: shows.compactMap(\.folder))
            if folder == nil { return nil }
        }
        let moving = Set(showIDs)
        try saving { put(shows.filter { moving.contains($0.showID) }, inFolder: folder, now: now) }
        return folder
    }

    /// Makes the folder called `name` hold exactly `members`: see `Library.saveFolder`.
    func saveFolder(_ original: String?, name: String, members: Set<String>, now: Int64) throws -> String? {
        let shows = try modelContext.fetch(FetchDescriptor<Show>())
        func isInOriginal(_ show: Show) -> Bool {
            guard let original, let folder = show.folder else { return false }
            return folder.exactlyEquals(original)
        }
        // Its own name is no other folder: "news" can become "News".
        let others = shows.filter { !isInOriginal($0) }.compactMap(\.folder)
        guard let folder = ShowFolder.named(name, existing: others) else { return nil }
        try saving {
            put(shows.filter { isInOriginal($0) && !members.contains($0.showID) }, inFolder: nil, now: now)
            put(shows.filter { members.contains($0.showID) }, inFolder: folder, now: now)
        }
        return folder
    }

    /// Takes every show out of a folder, which ends it.
    func removeFolder(_ name: String, now: Int64) throws {
        let shows = try modelContext.fetch(FetchDescriptor<Show>(predicate: #Predicate { $0.folder == name }))
        try saving { put(shows, inFolder: nil, now: now) }
    }

    /// A show's folder syncs with its subscription, so moving stamps it;
    /// staying where it is does not.
    private func put(_ shows: [Show], inFolder folder: String?, now: Int64) {
        for show in shows where show.folder.map(ExactString.init) != folder.map(ExactString.init) {
            show.folder = folder
            show.changedAt = now
        }
    }
}

extension Library {
    /// Puts shows in the folder called `name`, or in none (nil). A name that
    /// reads as a folder already there means that one. Returns the folder used.
    @discardableResult
    public func move(_ showIDs: [String], toFolder name: String?) async throws -> String? {
        try await store.move(showIDs, toFolder: name, now: clock.now().millisecondsSinceEpoch)
    }

    /// Makes the folder called `name` hold exactly `members`: a new one, or the
    /// one called `original`, renamed when the names differ. A name that reads as
    /// another folder joins it, whose shows stay. With no members the folder is
    /// gone, as an empty one is none. Returns the folder used, nil for no name.
    @discardableResult
    public func saveFolder(_ original: String?, name: String, members: Set<String>) async throws -> String? {
        try await store.saveFolder(original, name: name, members: members, now: clock.now().millisecondsSinceEpoch)
    }

    /// Takes every show out of a folder, which ends it. The shows stay followed.
    public func removeFolder(_ name: String) async throws {
        try await store.removeFolder(name, now: clock.now().millisecondsSinceEpoch)
    }
}
