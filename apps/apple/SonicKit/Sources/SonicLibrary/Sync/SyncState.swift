import Foundation
import SonicDrive
import SonicModel

/// Why the last sync did not finish, in terms the owner can act on.
public enum SyncProblem: String, Sendable, Codable {
    /// Google access lapsed or was withdrawn: sign in again.
    case signIn
    /// Google no longer accepts the owner's client (deleted, or its secret replaced): choose the file again.
    case clientRefused
    /// macOS did not let Sonic read its sign-in from the Keychain.
    case keychain
    /// The Sonic folder was deleted or put in the bin: connect again.
    case folderGone
    /// The Drive API is turned off in the Google Cloud project.
    case apiOff
    /// The Drive is full.
    case driveFull
    /// Drive refused for another reason; the message says which.
    case refused
    /// No network, or Drive busy or down: tried again later.
    case offline

    /// Only the owner can put it right, so Sonic does not keep trying on its own.
    var needsOwner: Bool {
        switch self {
        case .signIn, .clientRefused, .keychain: true
        case .folderGone, .apiOff, .driveFull, .refused, .offline: false
        }
    }

    init(_ error: any Error) {
        switch error as? DriveError {
        case .signInRequired: self = .signIn
        case .keychain: self = .keychain
        case .rateLimited, .unavailable, .notFound: self = .offline
        case .refused(_, let reason?, _):
            switch reason {
            case "accessNotConfigured", "SERVICE_DISABLED": self = .apiOff
            case "storageQuotaExceeded": self = .driveFull
            case "invalid_client", "deleted_client", "unauthorized_client": self = .clientRefused
            default: self = .refused
            }
        case .refused, .malformed, nil: self = .refused
        }
    }
}

/// What this Mac remembers about Drive sync between runs.
public struct SyncState: Sendable, Equatable, Codable {
    /// The Sonic folder's Drive id; nil when Drive is not connected.
    public internal(set) var folderID: String?
    public internal(set) var account: String?
    /// False until the first merge with the folder has finished: until then only the owner starts a sync.
    public internal(set) var firstSyncDone = false
    public internal(set) var lastSyncAt: Date?
    public internal(set) var problem: SyncProblem?
    /// Drive's own words for `problem`, for Settings.
    public internal(set) var problemDetail: String?
    public internal(set) var issues: [SyncIssue] = []
    /// Google's clock minus this Mac's, from the last sync.
    var clockOffset: Int64?
    /// `LibraryStore.syncFingerprint` after the last sync; nil when something changed during it.
    var fingerprint: String?

    public init() {}

    public var isConnected: Bool { folderID != nil && firstSyncDone }

    /// Points sync at a folder; a different folder than before starts over with a first connect.
    mutating func connect(folderID: String, account: String?) {
        if self.folderID != folderID {
            firstSyncDone = false
            fingerprint = nil
            lastSyncAt = nil
        }
        self.folderID = folderID
        self.account = account
        problem = nil
        problemDetail = nil
        issues = []
    }

    mutating func failed(_ error: any Error) {
        problem = SyncProblem(error)
        problemDetail = String(describing: error)
    }

    /// Forgets the folder; the library stays on this Mac and in Drive.
    mutating func disconnect(_ problem: SyncProblem? = nil) {
        let offset = clockOffset
        self = SyncState()
        clockOffset = offset
        self.problem = problem
    }
}
