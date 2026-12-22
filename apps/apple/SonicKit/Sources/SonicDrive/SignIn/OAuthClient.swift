import SonicSync

/// The owner's own Google client for the Mac app (README, "Connecting Google
/// Drive"): the id and secret of a Desktop app client in their Cloud project.
/// Google counts a desktop client's secret as not confidential, but it stays
/// out of the repository and lives in the Keychain all the same.
public struct OAuthClient: Codable, Sendable, Equatable {
    public let id: String
    public let secret: String

    public init(id: String, secret: String) {
        self.id = id
        self.secret = secret
    }

    /// Why a file is not a client Sonic can use; written to be shown.
    public struct FileError: Error, Sendable, Equatable {
        public let message: String
    }

    /// Reads the JSON file Google's console offers when a client is created.
    ///
    /// Only the id and the secret are taken. The file names Google's sign-in
    /// addresses too, but Sonic uses its own: a doctored file must not be able
    /// to send the secret somewhere else.
    public init(file bytes: [UInt8]) throws(FileError) {
        guard let root = (try? StrictJSONParser.parse(bytes))?.objectValue else {
            throw FileError(message: "That file is not a Google client file.")
        }
        guard let client = root["installed"]?.objectValue else {
            throw FileError(
                message: root.contains("web")
                    ? "That file is for a web client. In the Google Cloud console, create a client of type Desktop app."
                    : "That file is not a Google client file. Download the JSON of your Desktop app client.")
        }
        guard let id = client.string("client_id"), id.hasSuffix(".apps.googleusercontent.com"),
            let secret = client.string("client_secret"), !secret.isEmpty
        else {
            throw FileError(message: "That client file has no client id or secret. Download it again.")
        }
        self.init(id: id, secret: secret)
    }
}
