import Foundation
import Security
import SonicModel

/// macOS did not let Sonic read or write a Keychain item; `message` is written to be shown.
public struct KeychainError: Error, Sendable, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

/// Where a sign-in is kept. A protocol, so tests keep it in memory.
public protocol SecretStore: Sendable {
    /// Nil when there is nothing stored.
    func read() async throws -> Data?
    func write(_ data: Data) async throws
    /// Removes what is stored; having nothing is no failure.
    func delete() async throws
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
    private let label: String

    /// `service` and `account` identify the item: changing either loses what is
    /// stored. `label` is its name in Keychain Access.
    public init(service: String, account: String, label: String) {
        self.service = service
        self.account = account
        self.label = label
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
            new[kSecAttrLabel as String] = label
            try check(SecItemAdd(new as CFDictionary, nil), "save")
        }
    }

    /// Removes the item; having none is no failure.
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
        SonicLog.app.error("could not \(action, privacy: .public) the Keychain item: \(reason, privacy: .public)")
        throw KeychainError("macOS did not let Sonic use its Keychain item: \(reason)")
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { continuation.resume(with: Result { try body() }) }
        }
    }
}
