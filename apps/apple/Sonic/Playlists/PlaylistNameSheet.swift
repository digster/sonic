import SonicLibrary
import SwiftUI

/// Asks for a playlist's name (a new one, or another name). The button stays
/// off until the name is one the contract accepts (`PlaylistName`).
struct PlaylistNameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var isFieldFocused: Bool
    private let request: PlaylistNameRequest

    init(request: PlaylistNameRequest) {
        self.request = request
        if case .rename(_, let name) = request {
            _name = State(initialValue: name)
        } else {
            _name = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.semibold))
            if case .create(let episodes) = request, !episodes.isEmpty {
                Text(episodes.count == 1 ? "The episode goes into it." : "The episodes go into it.")
                    .foregroundStyle(.secondary)
            }
            TextField("Name", text: $name, prompt: Text("Playlist name"))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit(confirm)
            if isTooLong {
                Label(
                    "A name has at most \(PlaylistName.maxLength) characters.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(PlaylistName.cleaned(name) == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { isFieldFocused = true }
    }

    private var title: LocalizedStringKey {
        switch request {
        case .create: "New Playlist"
        case .rename: "Rename Playlist"
        }
    }

    private var confirmTitle: LocalizedStringKey {
        switch request {
        case .create: "Create"
        case .rename: "Rename"
        }
    }

    /// Refused for its length rather than for being blank.
    private var isTooLong: Bool {
        PlaylistName.cleaned(name) == nil && name.contains { !$0.isWhitespace }
    }

    private func confirm() {
        guard PlaylistName.cleaned(name) != nil else { return }
        let (name, request) = (name, request)
        Task { await model.confirmName(name, for: request) }
        dismiss()
    }
}
