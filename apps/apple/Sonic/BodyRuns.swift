/// Counts how often the views that take long to draw are asked for their body, for the tests: a
/// view that runs again for every step of a resize looks right, and only makes the window slow.
/// Does nothing in a Release build.
@MainActor
enum BodyRuns {
    #if DEBUG
        private(set) static var counts: [String: Int] = [:]

        static func reset() { counts = [:] }
    #endif

    /// Called in the body of `view`, as `let _ = BodyRuns.count(Self.self)`.
    static func count<V>(_ view: V.Type) {
        #if DEBUG
            counts["\(view)", default: 0] += 1
        #endif
    }
}
