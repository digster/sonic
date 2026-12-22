import Foundation
import Network
import SonicModel
import Synchronization
import os

/// Why signing in did not work; `message` is written to be shown.
public struct SignInError: Error, Sendable, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

}

/// Whose sign-in a `LoopbackReceiver` waits for: what it calls the service, and
/// where the service sends the browser back to.
package struct SignInService: Sendable {
    /// "Google".
    let name: String
    /// What to say when the owner said no.
    let declined: String
    /// The path of the redirect address, as registered with the service.
    let path: String
    let log: Logger

    package init(name: String, declined: String, path: String = "/", log: Logger) {
        self.name = name
        self.declined = declined
        self.path = path
        self.log = log
    }

    var timedOut: SignInError { SignInError("\(name) did not answer in time. Try again.") }
}

/// Receives a service's answer to a sign-in: a web server of one page, on this
/// Mac only (127.0.0.1) and a free port, that runs while the browser is at the
/// service and sends the browser there back with the result. This is the flow
/// for desktop apps (RFC 8252, "Loopback Interface Redirection").
///
/// Any program on this Mac can reach the port, so only a request carrying the
/// sign-in's own random `state` counts; others are answered and forgotten.
package final class LoopbackReceiver: Sendable {
    /// What a request turned out to be.
    package enum Verdict: Equatable, Sendable {
        case code(String)
        /// The service's error (`access_denied` when the owner said no).
        case refused(String)
        /// Not the answer to this sign-in: a favicon, another program, an old tab.
        case notOurs
    }

    private static let queue = DispatchQueue(label: "io.github.digster.sonic.loopback")
    private static let maxRequestBytes = 16 << 10

    private let service: SignInService
    private let listener: NWListener
    private let verdicts: AsyncStream<Verdict>
    package let redirectURI: String

    private init(
        service: SignInService, listener: NWListener, port: UInt16, verdicts: AsyncStream<Verdict>
    ) {
        self.service = service
        self.listener = listener
        self.verdicts = verdicts
        // The bare root is registered, and compared, without its slash.
        redirectURI = "http://127.0.0.1:\(port)" + (service.path == "/" ? "" : service.path)
    }

    deinit {
        listener.cancel()
    }

    package func stop() {
        listener.cancel()
    }

    /// Starts listening for the answer that carries `state`.
    package static func start(_ service: SignInService, state: String) async throws -> LoopbackReceiver {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw cannotListen(error, service)
        }
        let (verdicts, continuation) = AsyncStream.makeStream(of: Verdict.self)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            receive(on: connection, head: Data()) { head in
                let verdict = Self.verdict(on: head, state: state, path: service.path)
                respond(to: connection, verdict, service)
                if verdict != .notOurs { continuation.yield(verdict) }
            }
        }
        // The handler may report several states; the continuation takes one.
        let ready = Mutex<CheckedContinuation<UInt16, any Error>?>(nil)
        let port: UInt16 = try await withCheckedThrowingContinuation { waiter in
            ready.withLock { $0 = waiter }
            listener.stateUpdateHandler = { [weak listener] state in
                let result: Result<UInt16, any Error>
                switch state {
                case .ready: result = .success(listener?.port?.rawValue ?? 0)
                case .failed(let error), .waiting(let error): result = .failure(cannotListen(error, service))
                case .cancelled: result = .failure(CancellationError())
                case .setup: return
                @unknown default: return
                }
                ready.withLock { waiter in
                    waiter?.resume(with: result)
                    waiter = nil
                }
            }
            listener.start(queue: queue)
        }
        service.log.debug("waiting for \(service.name, privacy: .public)'s answer on port \(port)")
        return LoopbackReceiver(service: service, listener: listener, port: port, verdicts: verdicts)
    }

    /// The code the service sends, once it does. Cancelling the task stops the wait.
    package func code(timeout: Duration) async throws -> String {
        let (verdicts, service) = (verdicts, service)
        let verdict = try await withThrowingTaskGroup(of: Verdict?.self) { group in
            group.addTask { await verdicts.first { _ in true } }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw service.timedOut
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        try Task.checkCancellation()
        switch verdict {
        case .code(let code): return code
        case .refused("access_denied"): throw SignInError(service.declined)
        case .refused(let error): throw SignInError("\(service.name) refused the sign-in (\(error)).")
        case .notOurs, nil: throw service.timedOut
        }
    }

    // MARK: - Reading the request

    /// What the request with this head (request line and headers) says.
    static func verdict(on head: String, state: String, path: String = "/") -> Verdict {
        let parts = head.prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1."),
            let url = URLComponents(string: "http://127.0.0.1\(parts[1])"),
            url.path == path || (path == "/" && url.path.isEmpty)
        else { return .notOurs }
        func value(_ name: String) -> String? { url.queryItems?.first { $0.name == name }?.value }
        guard let answered = value("state"), answered.exactlyEquals(state) else { return .notOurs }
        if let error = value("error") { return .refused(error) }
        guard let code = value("code"), !code.isEmpty else { return .refused("no code") }
        return .code(code)
    }

    /// Collects bytes until the headers end; a request that never gets there is dropped.
    private static func receive(
        on connection: NWConnection, head: Data, then finish: @escaping @Sendable (String) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: maxRequestBytes) { data, _, isDone, error in
            var head = head
            if let data { head.append(data) }
            if head.range(of: Data("\r\n\r\n".utf8)) != nil {
                finish(String(decoding: head, as: UTF8.self))
            } else if isDone || error != nil || head.count > maxRequestBytes {
                connection.cancel()
            } else {
                receive(on: connection, head: head, then: finish)
            }
        }
    }

    // MARK: - The page the browser ends on

    private static func respond(to connection: NWConnection, _ verdict: Verdict, _ service: SignInService) {
        let (status, title, text) =
            switch verdict {
            case .code: ("200 OK", "Back to Sonic", "\(service.name) has answered. You can close this tab.")
            case .refused: ("200 OK", "Not connected", "Sonic was not given access. You can close this tab.")
            case .notOurs: ("404 Not Found", "Nothing here", "This page is only for signing in to Sonic.")
            }
        let page = """
            <!doctype html><html lang="en"><head><meta charset="utf-8"><title>\(title)</title>
            <meta name="viewport" content="width=device-width"><style>
            :root{color-scheme:light dark}body{font:17px/1.5 system-ui;display:grid;place-content:center;
            min-height:90vh;text-align:center;margin:0 24px}h1{font-size:28px;margin:0 0 8px}p{margin:0;opacity:.7}
            </style></head><body><h1>\(title)</h1><p>\(text)</p></body></html>
            """
        let answer = """
            HTTP/1.1 \(status)\r
            Content-Type: text/html; charset=utf-8\r
            Content-Length: \(page.utf8.count)\r
            Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r
            Referrer-Policy: no-referrer\r
            Cache-Control: no-store\r
            Connection: close\r
            \r
            \(page)
            """
        connection.send(
            content: Data(answer.utf8), contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() })
    }

    private static func cannotListen(_ error: any Error, _ service: SignInService) -> SignInError {
        service.log.error("could not listen for the sign-in's answer: \(String(describing: error), privacy: .public)")
        return SignInError(
            "Sonic could not wait for \(service.name)’s answer on this Mac (\(error.localizedDescription)).")
    }
}
