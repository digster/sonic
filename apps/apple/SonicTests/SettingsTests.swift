import AppKit
import SwiftData
import SwiftUI
import Testing

@testable import Sonic

/// The Settings window is as tall as the tab that is open.
@MainActor
@Suite("Settings")
struct SettingsTests {
    @Test("no tab is taller than a small screen has room for", arguments: SettingsTab.allCases)
    func height(tab: SettingsTab) {
        let model = AppModel.preview()
        let page = NSHostingController(
            rootView: SettingsPage(tab: tab).environment(model).modelContainer(model.container))
        let size = page.view.fittingSize
        #expect(size.width == 500)
        // One grouped row is some 50 points; a tab without any would be less.
        #expect(size.height > 80)
        #expect(size.height < 520)
    }
}
