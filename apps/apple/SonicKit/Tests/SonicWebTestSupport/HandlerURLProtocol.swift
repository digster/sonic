import Foundation
import SonicModel
import SonicSync
import Synchronization

/// A request as the fake servers see it.
public struct SeenRequest: Sendable {
    public let method: String
    public let url: URL
    public let headers: [String: String]
    public let body: [UInt8]

    public var path: [String] { url.pathComponents.filter { $0 != "/" } }

    public func query(_ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// A form field of an `application/x-www-form-urlencoded` body.
    public func form(_ name: String) -> String? {
        var components = URLComponents()
        components.percentEncodedQuery = String(decoding: body, as: UTF8.self)
        return components.queryItems?.first { $0.name == name }?.value
    }
}

public struct FakeAnswer: Sendable {
    public var status = 200
    public var headers: [String: String] = [:]
    public var body: [UInt8] = []

    public init(status: Int = 200, headers: [String: String] = [:], body: [UInt8] = []) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func json(_ object: JSONObject, status: Int = 200) -> FakeAnswer {
        FakeAnswer(
            status: status, headers: ["Content-Type": "application/json; charset=UTF-8"],
            body: Array(CanonicalJSON.write(object).utf8))
    }
}

/// Hands `URLSession` requests to a handler, so the real client runs with no
/// network. Tests run in parallel, so each server has a host of its own.
public final class HandlerURLProtocol: URLProtocol {
    public typealias Handler = @Sendable (SeenRequest) async throws -> FakeAnswer

    private static let handlers = Mutex<[String: Handler]>([:])

    /// Serves a new host with `handler` and returns its address.
    public static func serve(_ handler: @escaping Handler) -> URL {
        let host = "\(UUID().uuidString.lowercased()).example.com"
        handlers.withLock { $0[host] = handler }
        return URL(string: "https://\(host)")!
    }

    /// A session whose every request goes to `handler`, whatever its host: for a
    /// client whose addresses are fixed.
    public static func configuration(serving handler: @escaping Handler) -> URLSessionConfiguration {
        let configuration = configuration()
        let server = serve(handler).host()!
        configuration.httpAdditionalHeaders?[serverHeader] = server
        return configuration
    }

    private static let serverHeader = "X-Fake-Server"

    public static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        configuration.protocolClasses = [HandlerURLProtocol.self]
        return configuration
    }

    override public class func canInit(with request: URLRequest) -> Bool { true }
    override public class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override public func startLoading() {
        let url = request.url!
        let seen = SeenRequest(
            method: request.httpMethod ?? "GET", url: url, headers: request.allHTTPHeaderFields ?? [:], body: body())
        let handler = Self.handlers.withLock { $0[seen.headers[Self.serverHeader] ?? url.host()!] }
        // The handler may await (the in-memory Drive does); the protocol's own
        // thread waits for it, as a socket would.
        let box = Mutex<Result<FakeAnswer, any Error>?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let result: Result<FakeAnswer, any Error>
            do {
                guard let handler else { throw URLError(.cannotFindHost) }
                result = .success(try await handler(seen))
            } catch {
                result = .failure(error)
            }
            box.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        switch box.withLock({ $0 })! {
        case .success(let answer):
            let response = HTTPURLResponse(
                url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body))
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override public func stopLoading() {}

    /// `URLSession` hands a protocol the body as a stream.
    private func body() -> [UInt8] {
        if let data = request.httpBody { return Array(data) }
        guard let stream = request.httpBodyStream else { return [] }
        stream.open()
        defer { stream.close() }
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 16 << 10)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            bytes += buffer[..<count]
        }
        return bytes
    }
}
