import AppKit
import SonicSpotify
import SwiftUI

/// The import window: one page after another, from what to bring over to what came.
struct SpotifyImportView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        content
            .frame(minWidth: 760, minHeight: 520)
            .onDisappear { model.spotify.windowClosed() }
    }

    @ViewBuilder private var content: some View {
        switch model.spotify.stage {
        case .start:
            SpotifyStartPage()
        case .signingIn:
            WaitingPage(
                title: "Waiting for Spotify in your browser…",
                detail:
                    "If Spotify’s page shows an error, check the client ID here and the redirect address in your Spotify app’s settings."
            )
        case .session(let session):
            SessionPages(session: session)
        }
    }
}

/// The pages of an import that has signed in.
private struct SessionPages: View {
    @Environment(AppModel.self) private var model
    let session: SpotifyImport

    var body: some View {
        switch session.phase {
        case .reading(let shows, let episodes):
            WaitingPage(
                title: "Reading your Spotify library…",
                detail: "\(SpotifyText.shows(shows)), \(SpotifyText.episodes(episodes)) so far")
        case .failed(let error):
            ContentUnavailableView {
                Label("Spotify Didn’t Give Your Library", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                if error.kind == .signIn {
                    Button("Sign In Again…") { model.spotify.begin() }
                } else {
                    Button("Try Again") { session.start() }
                }
                Button("Go Back") { model.spotify.startOver() }
            }
        case .review:
            if session.shows.isEmpty {
                ContentUnavailableView {
                    Label("Nothing to Import", systemImage: "tray")
                } description: {
                    Text("Your Spotify library has no followed shows and no saved episodes of the kinds you asked for.")
                } actions: {
                    Button("Go Back") { model.spotify.startOver() }
                }
            } else {
                SpotifyReviewPage(session: session)
            }
        case .importing(let done, let total):
            VStack(spacing: 14) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .frame(width: 320)
                Text("Adding to your library: \(done) of \(total)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .finished(let summary):
            SpotifyResultPage(session: session, summary: summary)
        }
    }
}

/// Something that takes a while elsewhere, with a way out.
private struct WaitingPage: View {
    @Environment(AppModel.self) private var model
    let title: LocalizedStringKey
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(title)
                .font(.title3.weight(.semibold))
            Text(detail)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Cancel", role: .cancel) { model.spotify.startOver() }
                .keyboardShortcut(.cancelAction)
                .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The first page: what to bring over, and the owner's Spotify app the first time.
private struct SpotifyStartPage: View {
    @Environment(AppModel.self) private var model
    @State private var isChangingClient = false

    var body: some View {
        @Bindable var spotify = model.spotify
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Import from Spotify")
                        .font(.title2.weight(.semibold))
                    Text(
                        "Sonic reads your Spotify library, finds each show’s public feed, and lets you check every match before anything is added. It changes nothing on Spotify."
                    )
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
            Section("Bring over") {
                Toggle("Shows you follow", isOn: $spotify.options.shows)
                Toggle("Episodes you saved, as a playlist", isOn: $spotify.options.episodes)
            }
            if spotify.hasClientID && !isChangingClient {
                Section("Your Spotify app") {
                    LabeledContent("Client ID") {
                        HStack {
                            Text("Saved in your Keychain")
                            Button("Change…") { isChangingClient = true }
                        }
                    }
                }
            } else {
                SpotifyClientSection(
                    onSaved: { isChangingClient = false },
                    onCancel: spotify.hasClientID ? { isChangingClient = false } : nil)
            }
            if let problem = spotify.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ImportFooter {
                Spacer()
                Button("Sign In to Spotify…") { spotify.begin() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        !spotify.hasClientID || isChangingClient || !(spotify.options.shows || spotify.options.episodes)
                    )
            }
        }
    }
}

/// How to make the Spotify app the import signs in with, and the field for its
/// client id. The import's first page and Settings both show it.
struct SpotifyClientSection: View {
    @Environment(AppModel.self) private var model
    @State private var clientID = ""
    @State private var problem: String?
    var onSaved: () -> Void = {}
    /// Nil when there is nothing to go back to.
    var onCancel: (() -> Void)?

    var body: some View {
        Section {
            step(1) {
                VStack(alignment: .leading, spacing: 2) {
                    Link(
                        "Create an app in Spotify’s dashboard",
                        destination: URL(string: "https://developer.spotify.com/dashboard")!)
                    Text("Any name will do. Choose Web API. Its owner needs Spotify Premium.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            step(2) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Give it this redirect address")
                    HStack {
                        Text(verbatim: SpotifySignIn.registeredRedirectURI)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        Button("Copy", systemImage: "doc.on.doc") {
                            Pasteboard.copy(SpotifySignIn.registeredRedirectURI)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Copy the address")
                    }
                }
            }
            step(3) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Paste its client ID")
                    HStack {
                        TextField("Client ID", text: $clientID, prompt: Text("32 letters and digits"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                            .onSubmit(save)
                            .onChange(of: clientID) { problem = nil }
                        if let onCancel { Button("Cancel", action: onCancel) }
                        Button("Save", action: save)
                            .disabled(clientID.allSatisfy(\.isWhitespace))
                    }
                    if let problem {
                        Text(problem)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } header: {
            Text("Your Spotify app")
        } footer: {
            Text(
                "Spotify asks everyone who reads their own library this way for an app of their own. You do this once."
            )
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
        }
    }

    private func step(_ number: Int, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 14)
            content()
            Spacer(minLength: 0)
        }
    }

    private func save() {
        Task {
            problem = await model.spotify.saveClientID(clientID)
            if problem == nil { onSaved() }
        }
    }
}

/// The bar along the bottom of the window's pages.
struct ImportFooter<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Settings' Spotify section: the client id, and the way to the import.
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
        } header: {
            Text("Spotify")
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
