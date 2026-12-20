import SonicLibrary
import SwiftUI

/// The Settings window (⌘,). For now, how often Sonic checks for new episodes.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let refresher = model.refresher
        Form {
            Section {
                Picker(
                    "Check for new episodes",
                    selection: Binding(get: { refresher.interval }, set: { refresher.setInterval($0) })
                ) {
                    ForEach(RefreshInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                LabeledContent("Last checked") {
                    if refresher.isRefreshing {
                        Text("Checking now…")
                    } else if let last = refresher.lastCheck {
                        Text(last, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                if refresher.lastFailures > 0 {
                    LabeledContent("Problems") {
                        Text(
                            refresher.lastFailures == 1
                                ? "1 show could not be checked" : "\(refresher.lastFailures) shows could not be checked"
                        )
                    }
                }
            } footer: {
                HStack {
                    Text("Sonic also checks each time it opens.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") { model.refreshAll() }
                        .disabled(refresher.isRefreshing)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
