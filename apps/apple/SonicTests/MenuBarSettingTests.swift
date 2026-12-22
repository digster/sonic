import Foundation
import Observation
import Synchronization
import Testing

@testable import Sonic

/// The app froze as it opened: `MenuBarExtra` writes its setting back whenever
/// the scenes are drawn, and each write used to redraw them. The menu-bar player
/// is also really there while these tests run, so the loop itself would keep the
/// test runner from ever connecting.
@MainActor
@Suite("The menu-bar player's setting")
struct MenuBarSettingTests {
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "sonic-app-tests-\(UUID().uuidString)"))
    }

    /// Whether `change` announces a change to whatever reads the setting.
    private func isAnnounced(_ setting: MenuBarSetting, _ change: () -> Void) -> Bool {
        let announced = Mutex(false)
        withObservationTracking {
            _ = setting.isShown
        } onChange: {
            announced.withLock { $0 = true }
        }
        change()
        return announced.withLock { $0 }
    }

    @Test("writing the value it already has announces and stores nothing")
    func sameValue() {
        let setting = MenuBarSetting(defaults: defaults)
        #expect(setting.isShown)  // on unless turned off
        #expect(!isAnnounced(setting) { setting.setShown(true) })
        #expect(defaults.object(forKey: MenuBarSetting.key) == nil)
    }

    @Test("turning it off is announced, and remembered")
    func change() {
        let setting = MenuBarSetting(defaults: defaults)
        #expect(isAnnounced(setting) { setting.setShown(false) })
        #expect(!MenuBarSetting(defaults: defaults).isShown)
    }
}
