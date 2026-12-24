import AppKit
import CoreSpotlight
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import SwiftUI

/// The Mac app's entry point: one library window, the menu-bar player, the
/// Spotify import's window, the Settings window, and the menu commands. The screens are built in phase 2
/// (docs/plan.html, "Phase 2: Mac MVP"): the library, following, refreshing,
/// search, the pages, and playback.
@main
struct SonicApp: App {
    /// The library window's id, for `openWindow`.
    static let libraryWindow = "library"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    /// Nil when the library could not be opened; the window then says why.
    @State private var model: AppModel?
    @State private var startupError: String?
    @State private var menuBar: MenuBarSetting

    init() {
        SonicLog.app.info("Sonic \(AppInfo.version, privacy: .public) started")
        do {
            let model = try AppModel.live()
            _model = State(initialValue: model)
            _menuBar = State(initialValue: model.menuBar)
            AppDelegate.model = model
        } catch {
            SonicLog.db.fault("the library could not be opened: \(String(describing: error), privacy: .public)")
            _startupError = State(initialValue: error.localizedDescription)
            _menuBar = State(initialValue: MenuBarSetting())
        }
    }

    var body: some Scene {
        let _ = AppDelegate.openLibrary = { openWindow(id: Self.libraryWindow) }
        // A `Window`, not a `WindowGroup`: one library window, which "Open
        // Sonic" in the menu bar brings back after it was closed.
        Window("Sonic", id: Self.libraryWindow) {
            if let model {
                RootView()
                    .themedWindow(model.appearance)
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
                PlaybackCommands(model: model)
            }
        }

        // Opened from the File menu, Home or Settings, never by itself.
        Window("Import from Spotify", id: SpotifyImportModel.window) {
            if let model {
                SpotifyImportView()
                    .themedWindow(model.appearance)
                    .environment(model)
                    .modelContainer(model.container)
            }
        }
        .defaultSize(width: 920, height: 640)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        // SwiftUI writes this value back on every pass; `MenuBarSetting` ignores
        // the ones that change nothing. The app's tests run with it in place, so
        // a loop here keeps the test runner from connecting.
        MenuBarExtra(isInserted: Binding(get: { menuBar.isShown }, set: { menuBar.setShown($0) })) {
            if let model {
                MiniPlayer()
                    .themedWindow(model.appearance)
                    .environment(model)
                    .modelContainer(model.container)
            } else {
                Text("Sonic could not open its library.")
                    .padding()
            }
        } label: {
            if let model {
                MenuBarIcon(player: model.player)
            } else {
                Image(systemName: "headphones")
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            if let model {
                SettingsView()
                    .themedWindow(model.appearance)
                    .environment(model)
                    .modelContainer(model.container)
            }
        }
    }
}

/// Every action has a menu item and a shortcut (plan, "the keyboard on the Mac").
struct SonicCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let model: AppModel

    var body: some Commands {
        // One library window: File › New is following a show, not a second window.
        CommandGroup(replacing: .newItem) {
            Button("Follow a Show…") { model.isFollowSheetShown = true }
                .keyboardShortcut("n")
            Button("New Playlist…") { model.askForNewPlaylist() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Folder…") { model.askForNewFolder() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Import OPML…") { model.chooseFile(for: .opml) }
                .keyboardShortcut("o")
            Button("Import Playlists…") { model.chooseFile(for: .playlist) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Import from Spotify…") { openWindow(id: SpotifyImportModel.window) }
                .keyboardShortcut("o", modifiers: [.command, .option])
            Divider()
            Button("Export OPML…") { Task { await model.exportSubscriptions() } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        // Edit › Search: the toolbar's field looks through the library and finds new shows.
        // Search Your Library: the sidebar's narrows it to what is there already.
        CommandGroup(after: .textEditing) {
            Button("Search") { model.focusSearch() }
                .keyboardShortcut("f")
            Button("Search Your Library") { model.focusLibrarySearch() }
                .keyboardShortcut("f", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            Button("Refresh") { model.refreshAll() }
                .keyboardShortcut("r")
                .disabled(model.refresher.isRefreshing)
            Button("Sync with Google Drive") { Task { await model.sync.sync(.manual) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.sync.state.isConnected || model.sync.isBusy)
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
            Button("History") { model.selection = .place(.history) }
                .keyboardShortcut("5")
            Button("Bookmarks") { model.selection = .place(.bookmarks) }
                .keyboardShortcut("6")
            Divider()
            Button("Current Episode") {
                if let ref = model.player.episode?.ref { model.openEpisodePage(ref) }
            }
            .keyboardShortcut("l")
            .disabled(model.player.episode == nil)
            Button("Back") { _ = model.path.popLast() }
                .keyboardShortcut("[")
                .disabled(model.path.isEmpty)
        }
    }
}

/// The Controls menu: the player's actions with their shortcuts. Play and
/// pause is the space bar, handled by `AppDelegate` so that a space typed
/// into a text field stays a space.
struct PlaybackCommands: Commands {
    let model: AppModel

    var body: some Commands {
        let player = model.player
        CommandMenu("Controls") {
            Button(player.isPlaying ? "Pause" : "Play") { player.playOrPause() }
                .disabled(player.episode == nil)
            Divider()
            Button("Skip Back \(player.settings.skipBackSec) Seconds") { player.skipBack() }
                .keyboardShortcut(.leftArrow)
                .disabled(player.episode == nil)
            Button("Skip Forward \(player.settings.skipForwardSec) Seconds") { player.skipForward() }
                .keyboardShortcut(.rightArrow)
                .disabled(player.episode == nil)
            Button("Previous Chapter") { player.previousChapter() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
                .disabled(player.chapters.isEmpty)
            Button("Next Chapter") { player.nextChapter() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                .disabled(player.chapters.isEmpty)
            Divider()
            Button("Bookmark This Moment…") { model.bookmarkThisMoment() }
                .keyboardShortcut("b")
                .disabled(player.episode == nil)
            Divider()
            Button("Faster") { player.setSpeed(player.speed + Speed.step) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(player.speed >= player.rates.upperBound)
            Button("Slower") { player.setSpeed(player.speed - Speed.step) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(player.speed <= player.rates.lowerBound)
            Button("Normal Speed") { player.setSpeed(1) }
                .disabled(player.speed == 1)
            SoundToggles(player: player)
                .disabled(model.outputs.speaker != nil)  // a speaker has neither
            SkipAdsToggle(player: player)
            Button("Skip This Ad") { player.skipAd() }
                .disabled(player.ad == nil)
            Divider()
            Button("Volume Up") { model.outputs.changeVolume(bySteps: 1) }
                .keyboardShortcut(.upArrow)
                .disabled(!model.outputs.isMuted && model.outputs.volume >= 1)
            Button("Volume Down") { model.outputs.changeVolume(bySteps: -1) }
                .keyboardShortcut(.downArrow)
                .disabled(model.outputs.isSilent)
            Button(model.outputs.isSilent ? "Unmute" : "Mute") { model.outputs.toggleMute() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
            Button("Speakers…") { model.isSpeakersListShown = true }
                .keyboardShortcut("k")
            Menu("Sleep Timer") {
                ForEach(SleepSetting.minuteChoices, id: \.self) { minutes in
                    Button("\(minutes) Minutes") { player.setSleep(.minutes(minutes)) }
                }
                Button("End of Episode") { player.setSleep(.endOfEpisode) }
                Button("End of Chapter") { player.setSleep(.endOfChapter) }
                    .disabled(player.chapters.isEmpty)
                Divider()
                Button("Turn Off") { player.setSleep(nil) }
                    .disabled(player.sleepTimer == nil)
            }
            Divider()
            Button("Play Next in Up Next") { Task { await player.playNextInUpNext() } }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Close Player") { player.close() }
                .disabled(player.episode == nil)
        }
    }
}

/// The application's delegate: the space bar, syncing when Sonic comes back to
/// the front, and finishing what must be saved or sent before quitting.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app's model, set as the app starts.
    static var model: AppModel?
    /// Opens the library window, or brings it to the front.
    static var openLibrary: (() -> Void)?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Space plays and pauses anywhere in Sonic except while typing (a menu
        // shortcut for a plain space would take it from text fields too) and in the
        // Spotify import, where it ticks boxes.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 49, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                !(NSApp.keyWindow?.firstResponder is NSText),
                NSApp.keyWindow?.identifier?.rawValue.hasPrefix(SpotifyImportModel.window) != true,
                let player = Self.model?.player,
                player.episode != nil
            else { return event }
            player.playOrPause()
            return nil
        }
    }

    /// A Spotlight result was chosen: its page opens, in the window it may have to bring back.
    func application(
        _ application: NSApplication, continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
            let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
            let item = SpotlightItem(identifier: identifier), let model = Self.model
        else { return false }
        Self.openLibrary?()
        model.openFound(item)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await Self.model?.sync.becameActive() }
    }

    /// Quitting waits for the player to save where the episode is, and a few
    /// seconds at most for the last changes to reach Drive. The windows go at
    /// once, so that wait is not seen.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.needsTimeToQuit else { return .terminateNow }
        sender.hide(nil)
        Task {
            await model.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
