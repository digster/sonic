import SonicModel
import SwiftUI

/// The Mac app's entry point. Phase 0 scaffolds the window and its sidebar;
/// phase 2 fills the screens in (docs/plan.html, "Phase 2: Mac MVP").
@main
struct SonicApp: App {
    init() {
        SonicLog.app.info("Sonic \(AppInfo.version, privacy: .public) started")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .defaultSize(width: 1100, height: 720)
    }
}
