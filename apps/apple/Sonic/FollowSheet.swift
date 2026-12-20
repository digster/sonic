import SwiftUI

/// Following a show by its feed address (⌘N). On success the sheet closes and
/// the show's page opens; on failure it says why and keeps the address.
struct FollowSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var following = false
    @State private var failure: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Follow a Show")
                .font(.title2.weight(.semibold))
            Text("Paste the show's feed address. Podcast links such as feed:// and itpc:// work too.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Feed address", text: $address, prompt: Text(verbatim: "https://example.com/feed.xml"))
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .disabled(following)
                .onSubmit(follow)
                .onChange(of: address) { failure = nil }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Import OPML…") {
                    dismiss()
                    model.isOPMLPickerShown = true
                }
                .disabled(following)
                Spacer()
                if following {
                    ProgressView().controlSize(.small)
                }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Follow", action: follow)
                    .keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || following)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { fieldFocused = true }
    }

    private func follow() {
        guard !following, !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        following = true
        failure = nil
        Task {
            let reason = await model.follow(address)
            following = false
            if let reason {
                failure = reason
            } else {
                dismiss()
            }
        }
    }
}
