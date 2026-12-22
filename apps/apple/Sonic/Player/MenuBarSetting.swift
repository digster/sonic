import Foundation
import Observation

/// Whether the menu bar shows Sonic's player (Settings, Playback).
///
/// `MenuBarExtra(isInserted:)` writes its value back every time the scenes are
/// drawn, changed or not. Bound to `@AppStorage`, each of those writes announced
/// a change, which drew the scenes again, without end: the app froze as it
/// opened. Here a write of the value it already has does nothing.
@MainActor
@Observable
final class MenuBarSetting {
    static let key = "app.menuBarPlayer"

    private(set) var isShown: Bool
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isShown = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        defaults.set(shown, forKey: Self.key)
    }
}
