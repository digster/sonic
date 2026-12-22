import Foundation
import Network
import SonicModel
import Synchronization

/// Why signing in did not work; `message` is written to be shown.
public struct SignInError: Error, Sendable, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    static let declined = SignInError("Sonic was not given access to Google Drive.")
    static let timedOut = SignInError("Google did not answer in time. Try again.")
}

/// Receives Google's answer to a sign-in: a web server of one page, on this
/// Mac only (127.0.0.1) and a free port, that runs while the browser is at
/// Google and sends the browser there back with the result. This is Google's
/// flow for desktop apps (RFC 8252, "Loopback Interface Redirection").
///
/// Any program on this Mac can reach the port, so only a request carrying the
/// sign-in's own random `state` counts; others are answered and forgotten.
final class LoopbackReceiver: Sendable {
    /// What a request turned out to be.
    enum Verdict: Equatable {
        case code(String)
        /// Google's error (`access_denied` when the owner said no).
        case refused(String)
        /// Not the answer to this sign-in: a favicon, another program, an old tab.
        case notOurs
    }

    private static let queue = DispatchQueue(label: "io.github.digster.sonic.loopback")
    private static let maxRequestBytes = 16 << 10

    private let listener: NWListener
    private let verdicts: AsyncStream<Verdict>
    let redirectURI: String

    private init(listener: NWListener, port: UInt16, verdicts: AsyncStream<Verdict>) {
        self.listener = listener
        self.verdicts = verdicts
        redirectURI = "http://127.0.0.1:\(port)"
    }

    deinit {
        listener.cancel()
    }

    func stop() {
        listener.cancel()
    }

    /// Starts listening for the answer that carries `state`.
    static func start(state: String) async throws -> LoopbackReceiver {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw cannotListen(error)
        }
        let (verdicts, continuation) = AsyncStream.makeStream(of: Verdict.self)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            receive(on: connection, head: Data()) { head in
                let verdict = Self.verdict(on: head, state: state)
                respond(to: connection, verdict)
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
                case .failed(let error), .waiting(let error): result = .failure(cannotListen(error))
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
        SonicLog.drive.debug("waiting for Google's answer on port \(port)")
        return LoopbackReceiver(listener: listener, port: port, verdicts: verdicts)
    }

    /// The code Google sends, once it does. Cancelling the task stops the wait.
    func code(timeout: Duration) async throws -> String {
        let verdicts = verdicts
        let verdict = try await withThrowingTaskGroup(of: Verdict?.self) { group in
            group.addTask { await verdicts.first { _ in true } }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw SignInError.timedOut
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        try Task.checkCancellation()
        switch verdict {
        case .code(let code): return code
        case .refused("access_denied"): throw SignInError.declined
        case .refused(let error): throw SignInError("Google refused the sign-in (\(error)).")
        case .notOurs, nil: throw SignInError.timedOut
        }
    }

    // MARK: - Reading the request

    /// What the request with this head (request line and headers) says.
    static func verdict(on head: String, state: String) -> Verdict {
        let parts = head.prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1."),
            let url = URLComponents(string: "http://127.0.0.1\(parts[1])"), url.path == "/" || url.path.isEmpty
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

    private static func respond(to connection: NWConnection, _ verdict: Verdict) {
        let (status, title, text) =
            switch verdict {
            case .code: ("200 OK", "Back to Sonic", "Google has answered. You can close this tab.")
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

    private static func cannotListen(_ error: any Error) -> SignInError {
        SonicLog.drive.error("could not listen for Google's answer: \(String(describing: error), privacy: .public)")
        return SignInError("Sonic could not wait for Google’s answer on this Mac (\(error.localizedDescription)).")
    }
}
