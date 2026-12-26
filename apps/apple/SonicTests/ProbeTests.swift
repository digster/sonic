import AppKit
import OSLog
import Testing

@testable import Sonic

extension WindowTests {
    /// Throwaway: a click, and then a press that is held while two seconds are up since the click.
    @MainActor
    @Suite("Probe")
    struct ProbeTests {
        private enum Spot: String { case upNext, playlist, saved, bar }
        private static let log = Logger(subsystem: "io.github.digster.sonic", category: "probe")
        private static let posts = ProcessInfo.processInfo.environment["PROBE_POST"] != nil

        private func send(_ type: NSEvent.EventType, _ point: NSPoint, _ test: TestWindow) throws {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: test.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0))
            if Self.posts { NSApp.postEvent(event, atStart: false) } else { test.window.sendEvent(event) }
        }

        /// A window with something to click at, and where.
        private func ready(_ spot: Spot) async throws -> (TestWindow, NSPoint) {
            let test = try await TestWindow(episodes: 2)
            if spot == .bar {
                await test.model.player.play(test.ref(2))
                try await test.settle()
                return (test, NSPoint(x: 100, y: 43))
            }
            let place: PageLinkTests.Place = spot == .upNext ? .upNext : spot == .playlist ? .playlist : .saved
            try await PageLinkTests().open(place, test)
            let list = try #require(test.list)
            let row = list.convert(list.rect(ofRow: place.row), to: nil)
            return (test, NSPoint(x: row.minX + 85, y: row.midY + 9))
        }

        private func round(_ first: Spot?, _ second: Spot, after: Int, hold: Int) async throws {
            let (b, there) = try await ready(second)
            defer { b.window.close() }
            var opened = "-"
            var release = ContinuousClock.now
            if let first {
                let (a, here) = try await ready(first)
                defer { a.window.close() }
                try send(.leftMouseDown, here, a)
                try await Task.sleep(for: .milliseconds(30))
                try send(.leftMouseUp, here, a)
                release = .now
                opened = try await a.until { !a.model.path.isEmpty } ? "yes" : "NO"
                try await Task.sleep(until: release + .milliseconds(after))
            }
            let hit = b.window.contentView?.superview?.hitTest(there)
            let down = ContinuousClock.now
            try send(.leftMouseDown, there, b)
            try await Task.sleep(until: down + .milliseconds(hold))
            let up = ContinuousClock.now
            try send(.leftMouseUp, there, b)
            let second_opened = try await b.until { !b.model.path.isEmpty }
            let view = hit.map { "\(Unmanaged.passUnretained($0).toOpaque())" } ?? "none"
            let line =
                "\(second_opened ? "opened" : "LOST") \(first?.rawValue ?? "nothing") > \(second.rawValue) pressed "
                + "\(down - release) to \(up - release) after the release; first opened: \(opened); on view \(view)"
            Self.log.notice("\(line, privacy: .public)")
        }

        @Test func probe() async throws {
            for second in [Spot.saved, .bar, .upNext] {
                try await round(nil, second, after: 0, hold: 300)
                for first in [Spot.saved, .upNext] {
                    for after in [1_000, 1_850, 1_850, 1_850, 2_300] {
                        try await round(first, second, after: after, hold: 300)
                    }
                }
            }
        }
    }
}
