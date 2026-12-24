import os

/// Sonic's loggers: one `os.Logger` per area, with the same category names as
/// the Android app's Logcat tags, so a log from either device reads the same.
///
/// Read them in Console.app or from a terminal:
/// `log stream --level debug --predicate 'subsystem == "io.github.digster.sonic"'`.
/// Debug messages are kept in memory only and info messages are not persisted
/// by default, which is the platform's own policy; nothing leaves the Mac.
public enum SonicLog {
    public static let subsystem = "io.github.digster.sonic"

    /// Start-up, wiring and anything without a better home.
    public static let app = Logger(subsystem: subsystem, category: "sonic.app")
    /// Drive sync runs and their decisions.
    public static let sync = Logger(subsystem: subsystem, category: "sonic.sync")
    /// Fetching and reading feeds.
    public static let feed = Logger(subsystem: subsystem, category: "sonic.feed")
    /// Search: the podcast directory and pasted links.
    public static let search = Logger(subsystem: subsystem, category: "sonic.search")
    /// Playback.
    public static let player = Logger(subsystem: subsystem, category: "sonic.player")
    /// Finding speakers, and what they say.
    public static let cast = Logger(subsystem: subsystem, category: "sonic.cast")
    /// Episode downloads.
    public static let digest = Logger(subsystem: subsystem, category: "sonic.digest")
    /// Downloads.
    public static let downloads = Logger(subsystem: subsystem, category: "sonic.downloads")
    /// Manual playlists and playlist files.
    public static let playlists = Logger(subsystem: subsystem, category: "sonic.playlists")
    /// Drive's REST API.
    public static let drive = Logger(subsystem: subsystem, category: "sonic.drive")
    /// The Spotify import: signing in, reading the library, matching.
    public static let spotify = Logger(subsystem: subsystem, category: "sonic.spotify")
    /// The local database: saves that fail, migrations.
    public static let db = Logger(subsystem: subsystem, category: "sonic.db")
}
