import Foundation
import SonicModel

/// An HTTP answer from Google, whole.
struct GoogleAnswer: Sendable {
    let status: Int
    let body: [UInt8]
    let retryAfterSeconds: Int?
    /// Google's clock minus this Mac's, from the Date header; nil without one.
    let clockOffset: Int64?
}

/// Sends requests to Google (Drive's API and the sign-in endpoints) and turns
/// connection failures into `DriveError.unavailable`. Statuses are the caller's.
struct GoogleHTTP: Sendable {
    private let session: URLSession

    init(configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration)
    }

    /// No cache, no cookies, and Sonic's generic user agent; an upload of a
    /// megabyte or two has a minute to get anywhere.
    static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        return configuration
    }

    func send(_ request: URLRequest, maxBytes: Int) async throws -> GoogleAnswer {
        let sentAt = Instant.now()
        do {
            let (stream, response) = try await session.bytes(for: request)
            let receivedAt = Instant.now()
            guard let http = response as? HTTPURLResponse else {
                throw DriveError.malformed("the answer was not HTTP")
            }
            if http.expectedContentLength > maxBytes { throw Self.tooLarge(maxBytes) }
            var body: [UInt8] = []
            body.reserveCapacity(Int(clamping: max(0, http.expectedContentLength)))
            for try await byte in stream {
                body.append(byte)
                if body.count > maxBytes { throw Self.tooLarge(maxBytes) }
            }
            return GoogleAnswer(
                status: http.statusCode, body: body,
                retryAfterSeconds: http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) },
                clockOffset: http.value(forHTTPHeaderField: "Date").flatMap(Self.httpDate).map {
                    Self.clockOffset(serverSecond: $0, sentAt: sentAt, receivedAt: receivedAt)
                })
        } catch let error as DriveError {
            throw error
        } catch let error as URLError where error.code != .cancelled {
            throw DriveError.unavailable("Google could not be reached: \(error.localizedDescription)")
        } catch {
            // A cancelled sync is no failure: it must not be recorded as one.
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            throw DriveError.unavailable("Google could not be reached: \(error.localizedDescription)")
        }
    }

    private static func tooLarge(_ maxBytes: Int) -> DriveError {
        .malformed("the answer is larger than \(maxBytes) bytes")
    }

    /// Google's time minus this Mac's, against the middle of the exchange. The
    /// header has whole seconds: the server's time lies within the second it names.
    static func clockOffset(serverSecond: Instant, sentAt: Instant, receivedAt: Instant) -> Int64 {
        let midpoint = (sentAt.millisecondsSinceEpoch + receivedAt.millisecondsSinceEpoch) / 2
        return serverSecond.millisecondsSinceEpoch + 500 - midpoint
    }

    /// `Tue, 22 Dec 2026 14:14:34 GMT` (RFC 9110's preferred form, the one Google sends).
    static func httpDate(_ text: String) -> Instant? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.date(from: text).map(Instant.init)
    }
}
