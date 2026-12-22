import Foundation
import SonicModel
import SonicSync
import Synchronization
import Testing

@testable import SonicLibrary

/// Counts calls from any thread.
final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
}

/// A clock a test sets by hand.
private final class SetClock: ChangeClock {
    let value = Mutex<Int64>(1_000_000)
    func now() -> Instant { Instant(millisecondsSinceEpoch: value.withLock { $0 }) }
}

/// The phone's `SyncSupportTest`.
@Suite("Sync's clock and cache")
struct SyncSupportTests {
    private let cache = SyncCache(
        directory: FileManager.default.temporaryDirectory.appending(path: "sonic-cache-\(UUID().uuidString)"))

    @Test("the clock moves forward when Google's runs ahead, never back")
    func clock() {
        let device = SetClock()
        let clock = CorrectedClock(base: device)
        func now() -> Int64 { clock.now().millisecondsSinceEpoch }

        clock.setServerOffset(1_500)  // noise: the Date header has whole seconds
        #expect(now() == 1_000_000)
        clock.setServerOffset(60_000)
        #expect(now() == 1_060_000)
        clock.setServerOffset(-60_000)  // this Mac runs ahead: left alone
        #expect(clock.offset == 0)
        #expect(now() == 1_060_000)  // and never earlier than a reading already given
        device.value.withLock { $0 += 70_000 }
        #expect(now() == 1_070_000)
        clock.setServerOffset(nil)  // no measurement keeps the offset
        #expect(clock.offset == 0)
    }

    @Test("the cache gives a copy back only while Drive's checksum matches")
    func checksum() async throws {
        try await cache.store([1], for: "abc_1", md5: "md5-1")
        #expect(await cache.content(of: "abc_1", md5: "md5-1") == [1])
        #expect(await cache.content(of: "abc_1", md5: "md5-2") == nil)
        #expect(await cache.content(of: "abc_1", md5: nil) == nil)
        #expect(await cache.content(of: "other", md5: "md5-1") == nil)
    }

    @Test("the cache forgets files no longer on Drive, and odd ids are safe")
    func retain() async throws {
        for (id, byte) in [("keep", UInt8(1)), ("drop", 2), ("../../etc", 3)] {
            try await cache.store([byte], for: id, md5: "m")
        }
        await cache.retain(["keep", "../../etc"])
        #expect(await cache.content(of: "keep", md5: "m") == [1])
        #expect(await cache.content(of: "drop", md5: "m") == nil)
        #expect(await cache.content(of: "../../etc", md5: "m") == [3])
    }

    @Test("unknown top-level fields are kept per file, and clearing forgets everything")
    func topLevel() async throws {
        let fields = JSONObject([("future", .string("yes"))])
        try await cache.setTopLevel(fields, of: "saved.json")
        #expect(await cache.topLevel(of: "saved.json") == fields)
        try await cache.setTopLevel(JSONObject(), of: "saved.json")
        #expect(await cache.topLevel(of: "saved.json") == nil)

        try await cache.store([1], for: "a", md5: "m")
        await cache.clear()
        #expect(await cache.content(of: "a", md5: "m") == nil)
    }
}
