import SonicLibrary
import SonicModel
import SwiftUI

/// Saving the followed shows as an OPML list (File, Export OPML).
extension AppModel {
    /// Reads the shows and opens the save panel for them; says so when there are none.
    func exportSubscriptions() async {
        do {
            guard let opml = try await library.exportOPML() else {
                notice = Notice(title: "No shows to export", message: "Follow a show first.")
                return
            }
            subscriptionExport = TextFile(text: opml)
        } catch {
            SonicLog.app.error("could not read the shows to export: \(error)")
            notice = Notice(title: "The shows could not be exported", message: error.localizedDescription)
        }
    }
}

/// The save panel for the subscription list. It says what the file may give
/// away: a private feed's address holds the listener's own key, and Sonic cannot
/// tell which feeds are private.
struct SubscriptionExporter: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .fileExporter(
                isPresented: isShown, document: model.subscriptionExport, contentType: TextFile.opml,
                defaultFilename: "Sonic subscriptions"
            ) { result in
                if case .failure(let error) = result {
                    SonicLog.app.error("could not export the shows: \(error)")
                    model.notice = Notice(title: "The file could not be saved", message: error.localizedDescription)
                }
            }
            .fileDialogMessage(
                "Other podcast apps can import this file. The address of a private feed holds your own key, so keep the file to yourself if you follow one."
            )
    }

    private var isShown: Binding<Bool> {
        Binding {
            model.subscriptionExport != nil
        } set: { shown in
            if !shown { model.subscriptionExport = nil }
        }
    }
}
