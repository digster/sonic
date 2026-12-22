import SonicModel

/// A file or folder in the owner's Drive, with what sync needs of it.
///
/// `md5` is Drive's checksum of the content: sync compares it with the one it
/// last saw to skip downloading a file nobody changed. Folders have none.
public struct DriveFile: Sendable, Equatable {
    public var id: String
    public var name: String
    public var md5: String?
    public var createdTime: Instant?
    public var trashed: Bool

    public init(id: String, name: String, md5: String? = nil, createdTime: Instant? = nil, trashed: Bool = false) {
        self.id = id
        self.name = name
        self.md5 = md5
        self.createdTime = createdTime
        self.trashed = trashed
    }
}

/// Why a Drive request failed. Retryable failures (the network, Drive being
/// busy or down) are worth trying again later; the others need the owner.
public enum DriveError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Access was refused or has lapsed: the owner has to sign in again.
    case signInRequired(String = "Google sign-in is needed again")
    /// Refused for a reason sign-in does not fix, such as the Drive API not
    /// being turned on in the Cloud project or the Drive being full. `reason` is
    /// Google's own code (`accessNotConfigured`, `storageQuotaExceeded`,
    /// `invalid_client`…).
    case refused(status: Int, reason: String?, message: String)
    /// The file or folder is gone (404).
    case notFound(String)
    /// Too many requests (429, or 403 with a rate-limit reason).
    case rateLimited(retryAfterSeconds: Int?)
    /// No network, a timeout, or Drive failing (5xx).
    case unavailable(String)
    /// Drive answered something Sonic cannot read.
    case malformed(String)
    /// macOS did not let Sonic read or write its sign-in in the Keychain.
    case keychain(String)

    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .unavailable: true
        case .signInRequired, .refused, .notFound, .malformed, .keychain: false
        }
    }

    public var description: String {
        switch self {
        case .signInRequired(let message), .notFound(let message), .unavailable(let message),
            .malformed(let message), .keychain(let message):
            message
        case .refused(_, _, let message): message
        case .rateLimited: "Drive asked to slow down"
        }
    }
}

/// Access tokens for Drive. Behind a protocol so the HTTP client and its tests
/// know nothing of sign-in.
public protocol AccessTokens: Sendable {
    /// A current token; throws `DriveError.signInRequired` when only the owner can grant one.
    func token() async throws -> String

    /// Forgets a token Drive refused, so the next `token()` is a fresh one.
    func invalidate(_ token: String) async
}

/// The few Drive operations sync uses, all within the one folder Sonic keeps
/// (plan, "The Drive folder"). With the drive.file scope Drive shows Sonic only
/// what Sonic created, so a search by name cannot find the owner's other files.
/// The phone's `DriveApi` (`:core:drive`).
public protocol DriveAPI: Sendable {
    /// The oldest folder called `name` that Sonic can see and that is not in the bin; nil if none.
    func findFolder(named name: String) async throws -> DriveFile?

    /// Creates a folder called `name` at the top of My Drive.
    func createFolder(named name: String) async throws -> DriveFile

    /// A file or folder by id, in the bin or not; throws `DriveError.notFound` when it is gone.
    func file(_ id: String) async throws -> DriveFile

    /// The files in a folder that are not in the bin, oldest first.
    func files(in folderID: String) async throws -> [DriveFile]

    /// A file's content.
    func download(_ fileID: String) async throws -> [UInt8]

    /// Creates a JSON file called `name` in the folder.
    func create(in folderID: String, name: String, content: [UInt8]) async throws -> DriveFile

    /// Replaces a file's content.
    func update(_ fileID: String, content: [UInt8]) async throws -> DriveFile

    /// Moves a file to the bin, where the owner can still restore it.
    func trash(_ fileID: String) async throws

    /// The signed-in account's address, for Settings; nil if Drive does not say.
    func accountEmail() async throws -> String?

    /// How far Google's clock is ahead of this Mac's, in milliseconds, from the
    /// last answer that carried a date; nil before any. Sync corrects its change
    /// times by it (plan, "Sync edge cases": device clocks disagree).
    func serverClockOffset() -> Int64?
}
