import Foundation
import SonicSignIn
import Synchronization

/// A `SecretStore` in memory, for tests.
public final class MemorySecretStore: SecretStore {
    private let state = Mutex<(data: Data?, failure: KeychainError?)>((nil, nil))

    public init() {}

    /// Makes every call fail, as when the owner refuses Keychain access; nil puts it right.
    public func fail(with error: KeychainError?) { state.withLock { $0.failure = error } }

    public var stored: Data? { state.withLock { $0.data } }

    public func read() async throws -> Data? {
        try state.withLock { state in
            if let failure = state.failure { throw failure }
            return state.data
        }
    }

    public func write(_ data: Data) async throws {
        try state.withLock { state in
            if let failure = state.failure { throw failure }
            state.data = data
        }
    }

    public func delete() async throws {
        try state.withLock { state in
            if let failure = state.failure { throw failure }
            state.data = nil
        }
    }
}
