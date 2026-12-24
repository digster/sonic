import AppKit
import SonicLibrary
import SonicModel
import SonicSpotify
import SwiftData
import SwiftUI

extension SpotifySaves {
    /// The app's own: the Keychain, and Spotify's page in the default browser.
    static func live(library: Library, defaults: UserDefaults) -> SpotifySaves {
        SpotifySaves(
            library: library, clients: SpotifyClientStore(),
            signIn: SpotifySignIn { page in await MainActor.run { NSWorkspace.shared.open(page) } }, defaults: defaults)
    }
}

/// Settings' Spotify tab, its first part: saving there what is saved here, what came of it,
/// and what needs the owner.
struct SpotifySavesSection: View {
    @Environment(AppModel.self) private var model
    /// The episodes looked for on Spotify, the last one first.
    @Query(sort: \SpotifySave.triedAt, order: .reverse) private var records: [SpotifySave]

    var body: some View {
        let saves = model.spotifySaves
        Section {
            Toggle("Save episodes on Spotify too", isOn: isOn)
                .disabled(!saves.isOn && !model.spotify.hasClientID)
            if saves.isSigningIn {
                LabeledContent {
                    Button("Cancel") { saves.cancelSignIn() }
                } label: {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for Spotify in your browser…")
                    }
                }
            } else if let problem = saves.problem ?? (saves.needsSignIn ? SpotifySavesText.lapsed : nil) {
                SettingsMessage(text: problem) {
                    if saves.needsSignIn { Button("Sign In Again…") { saves.turnOn() } }
                }
            }
            if saves.isOn {
                if saves.isSending {
                    LabeledContent("Saved on Spotify", value: "Saving now…")
                } else {
                    LabeledContent("Saved on Spotify", value: PlaylistText.count(records.count { $0.spotifyID != nil }))
                }
                let missing = records.filter { $0.spotifyID == nil }.map(\.ref)
                if !missing.isEmpty {
                    WithEpisodes(missing) { index in
                        LabeledContent("Not found on Spotify") {
                            Text(SpotifySavesText.missing(missing.map { index.summary($0)?.title }))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        } footer: {
            Text(SpotifySavesText.about(hasClientID: model.spotify.hasClientID))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
        }
    }

    /// On from the click, while the owner is still at Spotify's page.
    private var isOn: Binding<Bool> {
        let saves = model.spotifySaves
        return Binding(
            get: { saves.isOn || saves.isSigningIn },
            set: { isOn in
                if isOn { saves.turnOn() } else { Task { await saves.turnOff() } }
            })
    }
}

/// The words about saving on Spotify.
enum SpotifySavesText {
    static let lapsed = "The Spotify sign-in has ended. Sign in again."

    static func about(hasClientID: Bool) -> String {
        let what =
            "What you save in Sonic from now on, on this Mac or a phone it syncs with, also goes to Your Episodes on Spotify. Nothing is removed there."
        return hasClientID ? what : "\(what) It needs the client ID below first."
    }

    /// The titles of episodes Spotify does not have, three of them at most.
    static func missing(_ titles: [String?]) -> String {
        let shown = titles.prefix(3).map { $0 ?? "Untitled episode" }
        let rest = titles.count - shown.count
        return (shown + (rest > 0 ? ["and \(rest) more"] : [])).joined(separator: "\n")
    }

    /// What the Save button of a saved episode says; `record` is nil when Spotify was not asked.
    static func saved(_ record: SpotifySave?) -> String {
        let place =
            switch record {
            case nil: "Saved."
            case let record? where record.spotifyID != nil: "Saved, on Spotify too."
            default: "Saved. Spotify does not seem to have it."
            }
        return "\(place) Click to remove it from Saved."
    }
}

/// The client id, which saving and the import share, and the way to the import.
struct SpotifySettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var isChangingClient = false

    var body: some View {
        Section {
            LabeledContent("Client ID") {
                HStack {
                    Text(model.spotify.hasClientID ? "Saved in your Keychain" : "Not set up")
                    Button(model.spotify.hasClientID ? "Change…" : "Set Up…") { isChangingClient = true }
                }
            }
        } footer: {
            HStack {
                Text("Brings the shows you follow and the episodes you saved on Spotify over to Sonic.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                Spacer()
                Button("Import from Spotify…") { openWindow(id: SpotifyImportModel.window) }
            }
        }
        // A sheet, not more rows: the Settings window is as tall as what it holds.
        .sheet(isPresented: $isChangingClient) {
            Form {
                SpotifyClientSection(onSaved: { isChangingClient = false }, onCancel: { isChangingClient = false })
            }
            .formStyle(.grouped)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
