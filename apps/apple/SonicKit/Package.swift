// swift-tools-version: 6.0
//
// SonicKit: everything in the Apple apps that is not UI. It holds the two
// contracts the apps share with Android (the Drive files in schema/, the feed
// corpus in fixtures/feeds/ and search's cases in fixtures/directory/), the
// library (SwiftData), search and playback; sync joins it later
// in phase 2.
//
// The tools version stays at 6.0 so the package builds on any Xcode 16 or
// later, including CI's. Warnings are errors through the command line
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
    ],
    targets: [
        // Shared value types: show ids, instants, exact strings, feed addresses, logging.
        .target(name: "SonicModel"),
        // The Drive file contract: strict JSON, canonical writing, validation, merge.
        .target(name: "SonicSync", dependencies: ["SonicModel"]),
        // The feed reader of fixtures/feeds/README.md.
        .target(name: "SonicFeed", dependencies: ["SonicModel"]),
        // The library: shows, episodes, progress and removal markers in SwiftData,
        // saved episodes and playlists, following and refreshing feeds, OPML and
        // playlist-file import (read with SonicSync's validator), and how lists present them.
        .target(name: "SonicLibrary", dependencies: ["SonicModel", "SonicFeed", "SonicSync"]),
        // Finding shows: the podcast directory, pasted links and Spotify pages
        // (fixtures/directory/README.md). It reads answers with SonicSync's strict JSON reader.
        .target(name: "SonicDirectory", dependencies: ["SonicModel", "SonicSync"]),
        // Playback: the player (AVFoundation), what it records in the library,
        // the sleep timer, chapters, and Now Playing with the system's controls.
        .target(name: "SonicPlayback", dependencies: ["SonicModel", "SonicLibrary"]),

        // Finds the repository root, so tests read the shared fixtures in place.
        .target(name: "SonicTestSupport", path: "Tests/SonicTestSupport"),
        .testTarget(name: "SonicModelTests", dependencies: ["SonicModel", "SonicTestSupport", "SonicSync"]),
        .testTarget(name: "SonicSyncTests", dependencies: ["SonicSync", "SonicTestSupport"]),
        .testTarget(name: "SonicFeedTests", dependencies: ["SonicFeed", "SonicSync", "SonicTestSupport"]),
        .testTarget(name: "SonicLibraryTests", dependencies: ["SonicLibrary", "SonicFeed", "SonicTestSupport"]),
        .testTarget(
            name: "SonicDirectoryTests",
            dependencies: ["SonicDirectory", "SonicSync", "SonicModel", "SonicTestSupport"]),
        .testTarget(
            name: "SonicPlaybackTests",
            dependencies: ["SonicPlayback", "SonicLibrary", "SonicModel", "SonicTestSupport"]),
    ],
    swiftLanguageModes: [.v6]
)
