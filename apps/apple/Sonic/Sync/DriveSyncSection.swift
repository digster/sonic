import SonicLibrary
import SwiftUI
import UniformTypeIdentifiers

/// Settings' Google Drive tab: connecting (with the owner's client file the
/// first time, then Google's page in the browser), the account and the last
/// sync, and anything that needs the owner, each with its own action.
struct DriveSyncSection: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosingClient = false
    @State private var isDisconnectShown = false

    var body: some View {
        let sync = model.sync
        let state = sync.state
        Section {
            if state.isConnected {
                LabeledContent("Account", value: state.account ?? "Signed in to Google")
                LabeledContent("Last synced") { lastSynced }
            } else {
                connecting
            }
            if let error = sync.connectError {
                SyncMessage(text: error)
            }
            if sync.isSigningIn && state.isConnected {
                waitingForGoogle
            } else if let problem = state.problem {
                SyncMessage(
                    text: SyncText.problem(problem, detail: state.problemDetail), isError: problem != .offline
                ) {
                    switch problem {
                    case .signIn: Button("Sign In Again…") { connect() }
                    case .clientRefused: Button("Choose Client File…") { isChoosingClient = true }
                    default: EmptyView()
                    }
                }
            }
            ForEach(state.issues, id: \.self) { issue in
                SyncMessage(text: SyncText.issue(issue)) { answers(to: issue) }
            }
        } footer: {
            footer
        }
        .fileImporter(isPresented: $isChoosingClient, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.connectDrive(clientFile: url) }
        }
        .fileDialogMessage("Choose the JSON file of your Desktop app client, from the Google Cloud console.")
        .fileDialogConfirmationLabel("Connect")
        .confirmationDialog("Disconnect Google Drive?", isPresented: $isDisconnectShown) {
            Button("Disconnect", role: .destructive) { Task { await sync.disconnect() } }
        } message: {
            Text(
                "Sonic stops keeping this Mac in step with your other devices. Your library stays here and in Drive, and your other devices stay connected."
            )
        }
        .alert(
            "Merge with your Drive?", isPresented: .constant(sync.firstMerge != nil), presenting: sync.firstMerge
        ) { _ in
            Button("Merge") { Task { await sync.confirmFirstMerge() } }
            Button("Cancel", role: .cancel) { Task { await sync.cancelFirstMerge() } }
        } message: { report in
            Text(SyncText.firstMerge(report))
        }
    }

    // MARK: - Not connected

    @ViewBuilder private var connecting: some View {
        let sync = model.sync
        if sync.isSigningIn {
            waitingForGoogle
        } else if sync.isBusy || sync.firstMerge != nil {
            LabeledContent("Drive sync") {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting…")
                }
            }
        } else {
            LabeledContent("Drive sync") {
                Button(sync.isUnfinished ? "Finish Connecting" : "Connect…") { connect() }
            }
        }
    }

    private var waitingForGoogle: some View {
        LabeledContent {
            Button("Cancel") { model.sync.cancelSignIn() }
        } label: {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for Google in your browser…")
            }
        }
    }

    /// Without a client the file picker opens first; the choice then connects.
    private func connect() {
        Task { if await !model.sync.connect() { isChoosingClient = true } }
    }

    // MARK: - Connected

    @ViewBuilder private var lastSynced: some View {
        if model.sync.isBusy {
            Text("Syncing now…")
        } else if let last = model.sync.state.lastSyncAt {
            Text(last, format: .relative(presentation: .named))
        } else {
            Text("Never")
        }
    }

    @ViewBuilder
    private func answers(to issue: SyncIssue) -> some View {
        let sync = model.sync
        switch issue {
        case .unreadable:
            Button("Replace with This Mac’s Copy") { Task { await sync.resolve(issue, accept: true) } }
                .disabled(sync.isBusy)
        case .emptyLibrary:
            HStack {
                Button("Keep Them") { Task { await sync.resolve(issue, accept: false) } }
                Button("Unfollow Them", role: .destructive) { Task { await sync.resolve(issue, accept: true) } }
            }
            .disabled(sync.isBusy)
        case .newer, .cannotWrite:
            EmptyView()  // An update of Sonic settles these.
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                model.sync.state.isConnected
                    ? "Subscriptions, saved episodes, bookmarks, progress, history and playlists sync. Up Next, downloads and settings stay on this Mac."
                    : "Keeps your subscriptions, saved episodes, bookmarks, progress, history and playlists in step with your phone, through a Sonic folder in your Google Drive. Sonic sees only the files it creates there."
            )
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            if model.sync.state.isConnected {
                HStack {
                    Spacer()
                    Button("Disconnect…") { isDisconnectShown = true }
                    Button("Sync Now") { Task { await model.sync.sync(.manual) } }
                        .disabled(model.sync.isBusy || model.sync.isSigningIn)
                }
            }
        }
    }
}

/// Something sync says, with what can be done about it underneath.
private struct SyncMessage<Actions: View>: View {
    let text: String
    let isError: Bool
    let actions: Actions

    init(text: String, isError: Bool = true, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.text = text
        self.isError = isError
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle" : "wifi.slash")
                .foregroundStyle(isError ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).textSelection(.enabled)
                actions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Home's notice that sync waits for the owner: what it is about, and the way to Settings.
struct SyncNotice: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.icloud")
                .font(.title2)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Drive sync needs you").font(.headline)
                Text(message).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Open Settings…") {
                model.settingsTab = .drive
                openSettings()
            }
        }
        .padding(.vertical, 6)
    }
}
