import Foundation
import Security
import SonicModel

/// Where the Google client and sign-in are kept. A protocol, so tests keep them in memory.
public protocol SecretStore: Sendable {
    /// Nil when there is nothing stored.
    func read() async throws -> Data?
    func write(_ data: Data) async throws
}

/// One item in the login Keychain.
///
/// Sonic is signed to run locally, without a developer account, so macOS knows
/// each build by its own fingerprint: the first read by a new build asks the
/// owner to allow it. The calls block while that question is on screen, so they
/// run on a queue of their own, never on the main thread or a task's.
public struct KeychainSecretStore: SecretStore {
    private static let queue = DispatchQueue(label: "io.github.digster.sonic.keychain", qos: .userInitiated)

    private let service: String
    private let account: String

    public init(service: String = "io.github.digster.sonic.google-drive", account: String = "Google Drive sign-in") {
        self.service = service
        self.account = account
    }

    public func read() async throws -> Data? {
        try await onQueue {
            var query = item
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var found: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &found)
            if status == errSecItemNotFound { return nil }
            try check(status, "read")
            return found as? Data
        }
    }

    /// Replaces the item rather than updating it: a new item trusts the build
    /// that made it, where an old one may still belong to an earlier build.
    public func write(_ data: Data) async throws {
        try await onQueue {
            let removed = SecItemDelete(item as CFDictionary)
            if removed != errSecItemNotFound { try check(removed, "replace") }
            var new = item
            new[kSecValueData as String] = data
            new[kSecAttrLabel as String] = "Sonic: Google Drive"
            try check(SecItemAdd(new as CFDictionary, nil), "save")
        }
    }

    /// Removes the item (tests; the app keeps the client for the next sign-in).
    public func delete() async throws {
        try await onQueue {
            let status = SecItemDelete(item as CFDictionary)
            if status != errSecItemNotFound { try check(status, "delete") }
        }
    }

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func check(_ status: OSStatus, _ action: String) throws {
        guard status != errSecSuccess else { return }
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        SonicLog.drive.error("could not \(action, privacy: .public) the Keychain item: \(reason, privacy: .public)")
        throw DriveError.keychain("macOS did not let Sonic use its Keychain item: \(reason)")
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { continuation.resume(with: Result { try body() }) }
        }
    }
}
