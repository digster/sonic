import Foundation
import SonicModel

/// Finds the way over https to the audio at a plain `http://` address (the phone's
/// `SecureSteps`). The BBC's audio needs it: its hosts answer over https, and still
/// redirect to plain addresses, which macOS refuses.
///
/// `AVPlayer` follows redirects by itself and fails at such a one, so the way is looked
/// up before it is given the address. That costs a start half a second or more, so only
/// an address that is plain in the feed is looked up: three of 37 surveyed shows' were.
public actor AudioRoute {
    private let session: URLSession
    private let clock: any ChangeClock
    private var known: [URL: (best: URL, foundAt: Instant)] = [:]

    /// Where a redirect led can be good for a while only: hosts sign such addresses.
    private static let goodFor: Int64 = 10 * 60_000
    private static let maxSteps = 20

    /// `configuration` is for tests; the defaults suit the app.
    public init(
        configuration: URLSessionConfiguration = URLSessionFeedFetcher.defaultConfiguration(),
        clock: any ChangeClock = SystemClock()
    ) {
        configuration.timeoutIntervalForRequest = 10  // someone waits for the sound
        session = URLSession(configuration: configuration)
        self.clock = clock
    }

    /// Where to play or download `address` from. One that is not plain stays as it is.
    public func best(for address: URL) async -> URL {
        guard let secure = Self.secure(address), secure != address else { return address }
        let now = clock.now()
        if let found = known[address],
            now.millisecondsSinceEpoch - found.foundAt.millisecondsSinceEpoch < Self.goodFor
        {
            return found.best
        }
        guard let best = await look(from: secure) else { return secure }
        known[address] = (best, now)
        return best
    }

    private static func secure(_ url: URL) -> URL? { URL(string: SecureAddress.of(url.absoluteString)) }

    /// Follows the redirects from `secure`, each over https. Nil when they lead nowhere:
    /// what plays the address then fails by itself, and says why.
    private func look(from secure: URL) async -> URL? {
        var step = secure
        var meetsPlain = false
        for _ in 0..<Self.maxSteps {
            switch await ask(step) {
            // The player can go this way by itself, unless it would meet a plain step.
            case .arrived: return meetsPlain ? step : secure
            case .redirected(let next):
                guard let upgraded = Self.secure(next) else { return nil }
                meetsPlain = meetsPlain || upgraded != next
                step = upgraded
            case .failed: return nil
            }
        }
        return nil
    }

    private enum Answer {
        case arrived
        case redirected(URL)
        case failed
    }

    private func ask(_ url: URL) async -> Answer {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        guard let (body, response) = try? await session.bytes(for: request, delegate: RedirectStopper())
        else { return .failed }
        body.task.cancel()  // its headers are all that is wanted
        guard let http = response as? HTTPURLResponse else { return .failed }
        switch http.statusCode {
        case 200..<300: return .arrived
        case 301, 302, 303, 307, 308:
            let next = http.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0, relativeTo: url) }
            return next.map { .redirected($0.absoluteURL) } ?? .failed
        default: return .failed
        }
    }
}

/// Hands a redirect over as the answer, not followed.
private final class RedirectStopper: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
