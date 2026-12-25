import Foundation
import SonicSignIn

/// Keeps the client id of the owner's Spotify app, in the Keychain.
public struct SpotifyClientStore: Sendable {
    private let secrets: any SecretStore

    /// The login Keychain.
    public init() {
        self.init(
            secrets: KeychainSecretStore(
                service: "io.github.digster.sonic.spotify", account: "Spotify client ID", label: "Sonic: Spotify"))
    }

    init(secrets: any SecretStore) {
        self.secrets = secrets
    }

    /// A store that forgets with the process, for tests and previews.
    public static func inMemory() -> SpotifyClientStore {
        SpotifyClientStore(secrets: MemorySecrets())
    }

    /// The client id kept, or nil. Throws `SpotifyError` when macOS does not allow it.
    public func read() async throws -> String? {
        try await reported { try await secrets.read() }
            .flatMap { SpotifyClientID.cleaned(String(decoding: $0, as: UTF8.self)) }
    }

    public func save(_ clientID: String) async throws {
        try await reported { try await secrets.write(Data(clientID.utf8)) }
    }

    private func reported<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as KeychainError {
            throw SpotifyError(.failed, error.message)
        }
    }
}

actor MemorySecrets: SecretStore {
    private var data: Data?

    func read() -> Data? { data }
    func write(_ data: Data) { self.data = data }
    func delete() { data = nil }
}
