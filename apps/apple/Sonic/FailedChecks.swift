import SonicLibrary
import SwiftData
import SwiftUI

/// The shows whose last check failed, from Settings: each with the reason, another try, and
/// the way to its page. A show leaves the list as soon as a check of it works.
struct FailedChecksSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query(Show.withFailedCheck()) private var failed: [Show]

    /// More shows than this scroll: offline, every show fails.
    private static let shownWhole = 4

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach(Show.byTitle(failed), id: \.showID) { show in
                        FailedCheckRow(show: show, onOpen: { dismiss() })
                    }
                    if failed.isEmpty {
                        Label("Every show could be checked.", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(failed.isEmpty ? "No problems" : FailedChecksText.count(failed.count))
                } footer: {
                    Text(
                        "Sonic tries again at every check. The episodes you have stay, and nothing is lost: new ones appear once the feed can be read."
                    )
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                }
            }
            .formStyle(.grouped)
            .frame(height: failed.count > Self.shownWhole ? 420 : nil)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One of them.
private struct FailedCheckRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let show: Show
    let onOpen: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Artwork(address: show.imageURL, title: show.title, size: ArtworkSize.sheetRow)
            VStack(alignment: .leading, spacing: 4) {
                Text(show.title ?? show.feedURL)
                    .font(.headline)
                    .lineLimit(2)
                Text(FailedChecksText.sentence(show.refreshError ?? ""))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    if model.refreshingShows.contains(show.showID) {
                        ProgressView().controlSize(.small)
                        Text("Checking now…").foregroundStyle(.secondary)
                    } else {
                        Button("Try Again") {
                            let id = show.showID
                            Task { await model.refresh(id) }
                        }
                        Button("Open Show") {
                            onOpen()
                            model.openFound(.show(show.showID))
                            openWindow(id: SonicApp.libraryWindow)
                        }
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

/// The words about failed checks.
enum FailedChecksText {
    static func count(_ shows: Int) -> String {
        shows == 1 ? "1 show could not be checked" : "\(shows) shows could not be checked"
    }

    /// A reason as the library keeps it ("the server answered 500"), as a sentence.
    static func sentence(_ reason: String) -> String {
        guard let first = reason.first else { return "The reason is not known." }
        let sentence = first.uppercased() + reason.dropFirst()
        return ".!?".contains(sentence.last ?? ".") ? sentence : sentence + "."
    }
}
