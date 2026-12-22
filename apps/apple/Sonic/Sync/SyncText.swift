import Foundation
import SonicLibrary

/// What Drive sync tells the owner, in words: the phone's texts, for a Mac.
enum SyncText {
    static func problem(_ problem: SyncProblem, detail: String?) -> String {
        switch problem {
        case .signIn: "Google sign-in has lapsed, so sync is paused. Your library here keeps working."
        case .clientRefused: "Google no longer accepts the client file Sonic has. Choose a new one."
        case .keychain:
            "macOS did not let Sonic read its Google sign-in. Click Sync Now, then Always Allow."
        case .folderGone:
            "The Sonic folder is no longer in your Drive, so sync stopped. Connect again to start a new folder."
        case .apiOff:
            "The Drive API is turned off in your Google Cloud project. Turn it on there, then sync again."
        case .driveFull: "Your Google Drive is full, so Sonic cannot save to it."
        case .refused: "Drive refused: \(detail ?? "no reason given")"
        case .offline: "Drive could not be reached. Sonic will try again."
        }
    }

    static func issue(_ issue: SyncIssue) -> String {
        switch issue {
        case .newer(let file):
            "\(file) in Drive was written by a newer version of Sonic. Update Sonic to sync it; until then it is left as it is."
        case .unreadable(let file, _): "\(file) in Drive cannot be read, so it is not used."
        case .emptyLibrary(let shows):
            shows == 1
                ? "Drive’s list would unfollow the 1 show on this Mac."
                : "Drive’s list would unfollow all \(shows) shows on this Mac."
        case .cannotWrite(let file, let reason):
            "Sonic could not write \(file) to Drive (\(reason)). Please report this."
        }
    }

    /// "3 shows, 1 saved episode, progress for 40 episodes", or "nothing new".
    static func counts(_ counts: SyncCounts) -> String {
        func some(_ count: Int, _ one: String, _ many: String) -> String? {
            count == 0 ? nil : count == 1 ? one : many.replacing("%", with: count.formatted())
        }
        let parts = [
            some(counts.shows, "1 show", "% shows"),
            some(counts.savedEpisodes, "1 saved episode", "% saved episodes"),
            some(counts.playlists, "1 playlist", "% playlists"),
            some(counts.bookmarks, "1 bookmark", "% bookmarks"),
            some(counts.progress, "progress for 1 episode", "progress for % episodes"),
            some(counts.historyEntries, "1 history entry", "% history entries"),
        ].compactMap(\.self)
        return parts.isEmpty ? "nothing new" : parts.joined(separator: ", ")
    }

    static func firstMerge(_ report: SyncReport) -> String {
        """
        Your Drive already has a Sonic library, and so does this Mac. Merging brings them together; nothing is \
        removed from either.

        Adds to this Mac: \(counts(report.addedHere)).
        Adds to Drive: \(counts(report.addedToDrive)).
        """
    }

    /// What Home shows when sync waits for the owner: a question about the first
    /// merge or Drive's data, or a stop only they can end. Nil when nothing does.
    static func attention(_ sync: SyncCoordinator) -> String? {
        if sync.firstMerge != nil { return "Your Drive already has a Sonic library. Merge it with this Mac’s?" }
        let state = sync.state
        let question = state.issues.first {
            switch $0 {
            case .emptyLibrary, .unreadable: true
            case .newer, .cannotWrite: false
            }
        }
        if let question { return issue(question) }
        switch state.problem {
        case .signIn?, .clientRefused?, .keychain?, .folderGone?, .apiOff?, .driveFull?:
            return problem(state.problem!, detail: state.problemDetail)
        case .refused?, .offline?, nil:
            return nil
        }
    }
}
