// swift-tools-version: 6.0
//
// SonicKit: everything in the Apple apps that is not UI. It holds the two
// contracts the apps share with Android (the Drive files in schema/, the feed
// corpus in fixtures/feeds/ and search's cases in fixtures/directory/), the
// library (SwiftData), search, playback, listening to episodes and Drive sync.
//
// The tools version stays at 6.0, but SonicDigest wants Xcode 27 (macOS's language
// model), which is CI's too. Warnings are errors through the command line
// (`swift build -Xswiftc -warnings-as-errors`), not unsafeFlags, so Xcode
// can still depend on the package locally.

import PackageDescription

let package = Package(
    name: "SonicKit",
    // The app itself targets the macOS in use (decision D7). The package asks
    // for less, so CI's macOS runner can run its tests whatever OS it has.
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "SonicModel", targets: ["SonicModel"]),
        .library(name: "SonicSync", targets: ["SonicSync"]),
        .library(name: "SonicFeed", targets: ["SonicFeed"]),
        .library(name: "SonicLibrary", targets: ["SonicLibrary"]),
        .library(name: "SonicDirectory", targets: ["SonicDirectory"]),
        .library(name: "SonicPlayback", targets: ["SonicPlayback"]),
        .library(name: "SonicDrive", targets: ["SonicDrive"]),
        .library(name: "SonicSpotify", targets: ["SonicSpotify"]),
        .library(name: "SonicCast", targets: ["SonicCast"]),
        .library(name: "SonicDigest", targets: ["SonicDigest"]),
    ],
    targets: [
        // Shared value types: show ids, instants, exact strings, feed addresses, logging.
        .target(name: "SonicModel"),
        // The Drive file contract: strict JSON, canonical writing, validation, merge.
        .target(name: "SonicSync", dependencies: ["SonicModel"]),
        // The feed reader of fixtures/feeds/README.md.
        .target(name: "SonicFeed", dependencies: ["SonicModel"]),
        // Signing in to a service through the browser (PKCE, a loopback redirect) and
        // keeping what it gives in the Keychain: Google's and Spotify's.
        .target(name: "SonicSignIn", dependencies: ["SonicModel"]),
        // The owner's Google Drive: its REST API and signing in to Google. It
        // moves bytes; what the files mean is SonicSync's, and syncing them SonicLibrary's.
        .target(name: "SonicDrive", dependencies: ["SonicModel", "SonicSignIn", "SonicSync"]),
        // The library: shows, episodes, progress and removal markers in SwiftData,
        // saved episodes and playlists, following and refreshing feeds, OPML and
        // playlist-file import (read with SonicSync's validator), Drive sync, and how
        // lists present them.
        .target(
            name: "SonicLibrary", dependencies: ["SonicModel", "SonicFeed", "SonicSync", "SonicDrive", "SonicSignIn"]),
        // Finding shows: the podcast directory, pasted links and Spotify pages
        // (fixtures/directory/README.md). It reads answers with SonicSync's strict JSON reader.
        .target(name: "SonicDirectory", dependencies: ["SonicModel", "SonicSync"]),
        // Playback: the player (AVFoundation), what it records in the library,
        // the sleep timer, chapters, and Now Playing with the system's controls.
        .target(name: "SonicPlayback", dependencies: ["SonicModel", "SonicLibrary"]),

        // Google Cast's speakers: finding them, and the few messages Sonic needs. Google
        // has no kit for Mac apps, so it is written out here; what playback makes of a
        // speaker is SonicPlayback's (`Speaker`, `SpeakerEngine`).
        .target(name: "SonicCast", dependencies: ["SonicModel", "SonicPlayback"]),

        // Listening to episodes on this Mac: a transcript (macOS's speech recognition), a
        // summary, chapters and the ads (its language model). Nothing leaves the Mac for it;
        // what comes of it is SonicLibrary's to keep and sync (`EpisodeDigest`).
        .target(name: "SonicDigest", dependencies: ["SonicModel", "SonicLibrary"]),

        // The Spotify import: signing in, reading the owner's Spotify library, finding
        // its shows and saved episodes in feeds (fixtures/spotify-import/README.md),
        // and the review that decides what goes into the library.
        .target(
            name: "SonicSpotify",
            dependencies: ["SonicModel", "SonicSync", "SonicSignIn", "SonicDirectory", "SonicLibrary"]),

        // Finds the repository root, so tests read the shared fixtures in place.
        .target(name: "SonicTestSupport", path: "Tests/SonicTestSupport"),
        // A web server inside `URLSession` and a Keychain in memory, for the clients' tests.
        .target(
            name: "SonicWebTestSupport", dependencies: ["SonicModel", "SonicSignIn", "SonicSync"],
            path: "Tests/SonicWebTestSupport"),
        // A Drive in memory, shared by the Drive client's and the sync engine's tests.
        .target(
            name: "SonicDriveTestSupport", dependencies: ["SonicDrive", "SonicModel"],
            path: "Tests/SonicDriveTestSupport"),
        .testTarget(name: "SonicModelTests", dependencies: ["SonicModel", "SonicTestSupport", "SonicSync"]),
        .testTarget(name: "SonicSyncTests", dependencies: ["SonicSync", "SonicTestSupport"]),
        .testTarget(name: "SonicFeedTests", dependencies: ["SonicFeed", "SonicSync", "SonicTestSupport"]),
        .testTarget(
            name: "SonicLibraryTests",
            dependencies: [
                "SonicLibrary", "SonicFeed", "SonicSync", "SonicDrive", "SonicDriveTestSupport", "SonicSignIn",
                "SonicTestSupport", "SonicWebTestSupport",
            ]),
        .testTarget(
            name: "SonicDriveTests",
            dependencies: [
                "SonicDrive", "SonicDriveTestSupport", "SonicSignIn", "SonicSync", "SonicModel", "SonicWebTestSupport",
            ]),
        .testTarget(name: "SonicSignInTests", dependencies: ["SonicSignIn"]),
        .testTarget(
            name: "SonicDirectoryTests",
            dependencies: ["SonicDirectory", "SonicSync", "SonicModel", "SonicTestSupport"]),
        .testTarget(
            name: "SonicSpotifyTests",
            dependencies: [
                "SonicSpotify", "SonicDirectory", "SonicLibrary", "SonicModel", "SonicSignIn", "SonicSync",
                "SonicTestSupport", "SonicWebTestSupport",
            ]),
        .testTarget(
            name: "SonicPlaybackTests",
            dependencies: ["SonicPlayback", "SonicLibrary", "SonicModel", "SonicTestSupport", "SonicWebTestSupport"]),
        .testTarget(
            name: "SonicDigestTests",
            dependencies: ["SonicDigest", "SonicLibrary", "SonicModel", "SonicWebTestSupport"]),
        .testTarget(
            name: "SonicCastTests", dependencies: ["SonicCast", "SonicPlayback", "SonicLibrary", "SonicModel"]),
    ],
    swiftLanguageModes: [.v6]
)
