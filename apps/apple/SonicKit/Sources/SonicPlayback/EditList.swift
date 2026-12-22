import Foundation

/// What trim silence leaves out of an episode, and the arithmetic between the
/// two times that gives: a place in the *episode*, which is what everything but
/// the engine means by one, and the time *played* to get there.
struct EditList: Equatable, Sendable {
    /// Left out, in milliseconds of the episode: in order, apart, and never empty.
    let cuts: [Range<Int64>]
    /// How long the episode is, in seconds: no place is behind its end, where an
    /// edited file can come out a fraction of a millisecond late.
    let length: Double
    /// How much the cuts before each one leave out, then all of them.
    private let removed: [Int64]

    init(cuts: [Range<Int64>], length: Double) {
        self.cuts = cuts
        self.length = length
        var removed: [Int64] = [0]
        for cut in cuts { removed.append(removed.last! + cut.upperBound - cut.lowerBound) }
        self.removed = removed
    }

    /// How much shorter it makes the episode, in seconds.
    var saves: Double { Double(removed.last!) / 1000 }

    /// The time played at `place` in the episode, in seconds; inside a cut, that of the cut.
    func played(at place: Double) -> Double {
        let index = firstCut { Double($0.upperBound) / 1000 > place }
        let start = index < cuts.count ? Double(cuts[index].lowerBound) / 1000 : .infinity
        return min(place, start) - Double(removed[index]) / 1000
    }

    /// The place in the episode after `played` seconds; at a cut, the end of it.
    func place(at played: Double) -> Double {
        // A cut is behind once playing has come to where it starts.
        var (low, high) = (0, cuts.count)
        while low < high {
            let middle = (low + high) / 2
            if Double(cuts[middle].lowerBound - removed[middle]) / 1000 <= played {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return min(length, played + Double(removed[low]) / 1000)
    }

    /// The first cut for which `holds`, which is false for some and then true for the rest.
    private func firstCut(where holds: (Range<Int64>) -> Bool) -> Int {
        var (low, high) = (0, cuts.count)
        while low < high {
            let middle = (low + high) / 2
            if holds(cuts[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
