import Foundation

/// The order shows and playlists are listed in, and which way round. The rule and its
/// cases are shared with the phone (fixtures/library-sort).
public struct LibrarySort: Sendable, Hashable {
    public enum Order: String, CaseIterable, Sendable {
        /// What was used last, first.
        case recents
        /// What came into the library last, first.
        case added
        /// What last had something new, first: a show an episode, a playlist a change.
        case updated
        /// By name, from A.
        case alphabetical
    }

    /// What sorting asks of a show, a playlist or a folder. Times are milliseconds since 1970.
    public struct Key: Sendable {
        let id: String
        let name: String
        let addedAt: Int64?
        let usedAt: Int64?
        let updatedAt: Int64?

        public init(id: String, name: String, addedAt: Int64?, usedAt: Int64?, updatedAt: Int64?) {
            self.id = id
            self.name = name
            self.addedAt = addedAt
            self.usedAt = usedAt
            self.updatedAt = updatedAt
        }
    }

    public let order: Order
    /// The other way round than the order has by itself.
    public let reversed: Bool

    public init(_ order: Order = .recents, reversed: Bool = false) {
        self.order = order
        self.reversed = reversed
    }

    /// Whether it goes up: from A to Z, or from the oldest to the latest.
    public var isAscending: Bool { (order == .alphabetical) != reversed }

    /// What choosing `order` leads to: the one already chosen turns round.
    public func choosing(_ order: Order) -> LibrarySort {
        LibrarySort(order, reversed: order == self.order && !reversed)
    }

    /// `items` in this order.
    public func sorted<Item>(_ items: [Item], by key: (Item) -> Key) -> [Item] {
        // The keys are made once: a comparison is made many times over.
        items.map { (item: $0, key: key($0)) }.sorted { isBefore($0.key, $1.key) }.map(\.item)
    }

    private func isBefore(_ lhs: Key, _ rhs: Key) -> Bool {
        if order != .alphabetical {
            switch (date(of: lhs), date(of: rhs)) {
            case (let left?, let right?) where left != right: return (left < right) == reversed
            // What has no date is last, whichever way round.
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
        }
        switch lhs.name.localizedStandardCompare(rhs.name) {
        case .orderedSame: return lhs.id.codePointCompare(rhs.id) < 0
        case let byName: return (byName == .orderedAscending) != (order == .alphabetical && reversed)
        }
    }

    private func date(of key: Key) -> Int64? {
        switch order {
        // Following a show, or making a playlist, is using it.
        case .recents: [key.addedAt, key.usedAt].compactMap(\.self).max()
        case .added: key.addedAt
        case .updated: key.updatedAt
        case .alphabetical: nil
        }
    }
}

/// As the setting keeps it: "added", or "added reversed".
extension LibrarySort: RawRepresentable {
    private static let turned = " reversed"

    public init?(rawValue: String) {
        let reversed = rawValue.hasSuffix(Self.turned)
        guard let order = Order(rawValue: reversed ? String(rawValue.dropLast(Self.turned.count)) : rawValue)
        else { return nil }
        self.init(order, reversed: reversed)
    }

    public var rawValue: String { order.rawValue + (reversed ? Self.turned : "") }
}
