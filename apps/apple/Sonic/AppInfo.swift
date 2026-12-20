import Foundation

/// Facts about this build, read from its Info.plist.
enum AppInfo {
    /// The marketing version, such as `0.1.0` (MARKETING_VERSION in the project).
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    /// The `generatedBy` header this app writes into every Drive file
    /// (schema/README.md): `sonic-mac/<version>`, as the phone writes `sonic-android/<version>`.
    static let generatedBy = "sonic-mac/\(version)"
}
