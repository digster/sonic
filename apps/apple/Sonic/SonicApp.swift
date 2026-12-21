import SonicModel
import SwiftData
import SwiftUI

/// The Mac app's entry point: one library window, the Settings window, and the
/// menu commands. The screens are built in phase 2 (docs/plan.html, "Phase 2:
/// Mac MVP"); this one has the library, following, refreshing, search and the pages.
@main
struct SonicApp: App {
    /// Nil when the library could not be opened; the window then says why.
    @State private var model: AppModel?
    @State private var startupError: String?

    init() {
        SonicLog.app.info("Sonic \(AppInfo.version, privacy: .public) started")
        do {
            _model = State(initialValue: try AppModel.live())
        } catch {
            SonicLog.db.fault("the library could not be opened: \(String(describing: error), privacy: .public)")
            _startupError = State(initialValue: error.localizedDescription)
        }
    }

    var body: some Scene {
        WindowGroup {
            if let model {
                RootView()
                    .environment(model)
                    .modelContainer(model.container)
            } else {
                ContentUnavailableView(
                    "Sonic could not open its library", systemImage: "exclamationmark.triangle",
                    description: Text(startupError ?? ""))
            }
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            if let model {
                SonicCommands(model: model)
            }
        }

        Settings {
            if let model {
                SettingsView()
                    .environment(model)
            }
        }
    }
}

/// Every action has a menu item and a shortcut (plan, "the keyboard on the Mac").
struct SonicCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // One library window: File › New is following a show, not a second window.
        CommandGroup(replacing: .newItem) {
            Button("Follow a Show…") { model.isFollowSheetShown = true }
                .keyboardShortcut("n")
            Button("Import OPML…") { model.isOPMLPickerShown = true }
                .keyboardShortcut("o")
        }
        // Edit › Search Shows: the toolbar's field finds shows by name, feed or link.
        CommandGroup(after: .textEditing) {
            Button("Search Shows") { model.focusSearch() }
                .keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            Button("Refresh") { model.refreshAll() }
                .keyboardShortcut("r")
                .disabled(model.refresher.isRefreshing)
            Divider()
        }
        CommandMenu("Go") {
            Button("Home") { model.selection = .place(.home) }
                .keyboardShortcut("1")
            Button("Up Next") { model.selection = .place(.upNext) }
                .keyboardShortcut("2")
            Button("Saved") { model.selection = .place(.saved) }
                .keyboardShortcut("3")
            Button("Downloads") { model.selection = .place(.downloads) }
                .keyboardShortcut("4")
            Divider()
            Button("Back") { _ = model.path.popLast() }
                .keyboardShortcut("[")
                .disabled(model.path.isEmpty)
        }
    }
}
