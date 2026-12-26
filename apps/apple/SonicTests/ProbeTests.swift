import AppKit
import Testing

@testable import Sonic

extension WindowTests {
    /// Throwaway: what becomes of the recognizers after a click on a title, and of a click elsewhere right after.
    @MainActor
    @Suite("Probe")
    struct ProbeTests {
        private struct Seen {
            let recognizer: NSGestureRecognizer
            let view: String
        }

        private func recognizers(_ test: TestWindow) -> [Seen] {
            func all(in view: NSView) -> [Seen] {
                view.gestureRecognizers.map { Seen(recognizer: $0, view: String(describing: type(of: view)).prefix(24).description) }
                    + view.subviews.flatMap(all)
            }
            return (test.window.contentView?.superview).map(all) ?? []
        }

        private func active(_ seen: [Seen]) -> [String] {
            seen.filter { [.began, .changed].contains($0.recognizer.state) }.map {
                "\(type(of: $0.recognizer))#\($0.recognizer.state.rawValue)@\($0.view)\($0.recognizer.view?.window == nil ? "(gone)" : "")"
            }
        }

        private func milliseconds(_ start: ContinuousClock.Instant) -> Int {
            let past = ContinuousClock.now - start
            return Int(past.components.seconds * 1000 + past.components.attoseconds / 1_000_000_000_000_000)
        }

        private func round(_ place: PageLinkTests.Place, _ line: PageLinkTests.Line) async throws -> String {
            let pages = PageLinkTests()
            let other = try await TestWindow()
            defer { other.window.close() }
            try await pages.open(.saved, other)
            let test = try await TestWindow()
            defer { test.window.close() }
            try await pages.open(place, test)

            let seen = recognizers(test)
            let start = ContinuousClock.now
            try await pages.click(line, in: place, test)
            let (opened, atOnce) = (test.model.path.count, active(seen))
            // Elsewhere, right after: as a person goes on to something else.
            let otherStart = milliseconds(start)
            try await pages.click(.title, in: .saved, other)
            let otherOpened = other.model.path.count
            let otherEnd = milliseconds(start)
            var rest = active(seen)
            while !rest.isEmpty, milliseconds(start) < 6_000 {
                try await Task.sleep(for: .milliseconds(20))
                rest = active(seen)
            }
            return "\(place).\(line) opened=\(opened) active=\(atOnce) other=\(otherOpened) (\(otherStart)-\(otherEnd) ms) quiet after \(milliseconds(start)) ms"
        }

        @Test func probe() async throws {
            let rounds = Int(ProcessInfo.processInfo.environment["PROBE_ROUNDS"] ?? "") ?? 2
            var lines = [String]()
            for _ in 0..<rounds {
                for place in [PageLinkTests.Place.upNext, .playlist, .saved] {
                    lines.append(try await round(place, .title))
                }
            }
            Attachment.record(Array(lines.joined(separator: "\n").appending("\n").utf8), named: "probe.txt")
        }
    }
}
