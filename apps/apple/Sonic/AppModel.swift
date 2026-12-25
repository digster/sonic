import AppKit
import Foundation
import Observation
import SonicCast
import SonicDigest
import SonicDirectory
import SonicDrive
import SonicLibrary
import SonicModel
import SonicPlayback
import SonicSpotify
import SwiftData

/// A place in the sidebar: one of the fixed places, a playlist, or a followed show.
enum SidebarSelection: Hashable {
    case place(SidebarItem)
    case playlist(String)
    case show(String)
}

/// A page pushed onto the detail pane's stack.
enum Route: Hashable {
    case show(String)
    case episode(showID: String, guid: String)
    /// `paragraph` is the one search found, if that is what led there.
    case transcript(showID: String, guid: String, paragraph: Int? = nil)
    /// The shows that a show recommends.
    case recommended(showID: String)
    /// A show that is not followed yet, read from its feed (a search result).
    case preview(ShowPreviewRequest)
}

/// What a show's preview page needs: the feed to read, and what the directory
/// said about the show, which the page shows while the feed loads.
struct ShowPreviewRequest: Hashable {
    let feedURL: String
    let listing: DirectoryShow?
}

/// What the file picker was opened for.
enum FileImport {
    /// A list of shows, from another app or `sonic-tools spotify-import`.
    case opml
    /// Playlists, in the format of playlists.json (schema/README.md).
    case playlist
}

/// Something the window tells the person in an alert: what an import came to,
/// or why an action failed.
struct Notice: Equatable {
    let title: String
    let message: String

    /// What an OPML import came to.
    static func imported(_ result: ImportResult) -> Notice {
        let title =
            switch (result.followed, result.failed.count) {
            case (0, 0): "No new shows to follow"
            case (_, 0): result.followed == 1 ? "Followed 1 show" : "Followed \(result.followed) shows"
            case (0, _): "No shows could be followed"
            default: "Followed \(result.followed) of \(result.followed + result.failed.count) shows"
            }
        var lines: [String] = []
        if result.alreadyFollowed > 0 {
            lines.append(
                result.alreadyFollowed == 1
                    ? "1 show was already followed." : "\(result.alreadyFollowed) shows were already followed.")
        }
        if !result.failed.isEmpty {
            lines.append("These could not be followed:")
            lines.append(contentsOf: result.failed.map { "• \($0.name): \($0.reason)" })
        }
        return Notice(title: title, message: lines.joined(separator: "\n"))
    }
}

/// A show the person asked to unfollow, waiting for them to confirm.
struct PendingUnfollow: Equatable {
    let showID: String
    let title: String
}

/// The app's state shared by its window, menus, the menu-bar player and
/// Settings: the library and its refresher, the player, Drive sync, the Spotify
/// import, where the window is, and the sheets and alerts it shows.
///
/// Work a person starts (following, importing, unfollowing) runs here rather
/// than in a view's task, so closing a sheet or leaving a page does not cancel
/// it halfway.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let library: Library
    let refresher: Refresher
    /// The search field and what it found.
    let search: SearchModel
    /// What is playing, and every control.
    let player: Player
    /// Where it plays: this Mac, or a speaker.
    let outputs: SoundOutputs
    /// Cuts clips out of episodes, to share.
    let clips = ClipMaker()
    /// Episodes kept on this Mac.
    let downloads: Downloader
    /// Listens to episodes for their transcript, summary, chapters and ads.
    let digests: DigestMaker
    /// Drive sync.
    let sync: SyncCoordinator
    /// The Spotify import, in a window of its own.
    let spotify: SpotifyImportModel
    /// Saves and follows on Spotify what is saved and followed here, when turned on.
    let spotifySaves: SpotifySaves
    /// Whether the menu bar shows the player.
    let menuBar: MenuBarSetting
    /// The theme, true black and compact lists.
    let appearance: Appearance
    /// How the sidebar sorts playlists and shows.
    let sidebarOrder: SidebarOrder
    /// The system's media controls; nil while hosting tests.
    private let nowPlaying: NowPlaying?
    /// Keeps Spotlight's index; its results open here. Nil while hosting tests, whose
    /// library would take the place of the owner's in it.
    private let spotlight: SpotlightIndexer?

    var selection: SidebarSelection? = .place(.home) {
        didSet { if selection != oldValue { path = [] } }
    }
    var path: [Route] = []
    /// Home's open show groups. Kept here, not in Home, so they survive leaving Home.
    var openGroups: Set<String> = []
    /// Whether History shows its stats rather than its days.
    var showsStats = false
    /// The Settings window's tab: what opens the window for one subject sets it first.
    var settingsTab = SettingsTab.general

    /// Bumped to put the cursor in the search field (⌘F).
    private(set) var searchFocusRequests = 0

    /// What the sidebar's own search field holds: it narrows the sidebar to the
    /// playlists and shows that match, and finds nothing new.
    var librarySearch = ""
    /// Bumped to put the cursor in that field (⌥⌘F).
    private(set) var librarySearchFocusRequests = 0

    var isFollowSheetShown = false
    /// The list of speakers, by its button or ⌘K.
    var isSpeakersListShown = false
    /// The file picker, and what it is open for: one picker serves every kind of file.
    var isFilePickerShown = false
    private(set) var fileImport = FileImport.opml
    /// The subscription list the save panel is open for, if it is.
    var subscriptionExport: TextFile?
    /// The playlist name sheet, when it is open.
    var playlistNameRequest: PlaylistNameRequest?
    /// The show settings sheet, when it is open.
    var showSettingsRequest: ShowSettingsRequest?
    /// The bookmark sheet, when it is open.
    var bookmarkRequest: BookmarkRequest?
    /// The clip sheet, when it is open.
    var clipRequest: ClipRequest?
    /// The folder sheet, when it is open.
    var folderRequest: FolderRequest?
    /// The chapter whose like is to be skipped, while the words for it are chosen.
    var skipChapterRequest: SkipChapterRequest?
    var skipChapterWords = ""
    var isSkipChapterShown: Bool {
        get { skipChapterRequest != nil }
        set { if !newValue { skipChapterRequest = nil } }
    }
    /// The folder whose removal waits for confirmation, if any.
    var pendingFolderRemoval: String?
    var isFolderRemovalShown: Bool {
        get { pendingFolderRemoval != nil }
        set { if !newValue { pendingFolderRemoval = nil } }
    }
    /// The playlist deletion waiting for confirmation, if any.
    var pendingPlaylistDeletion: PendingPlaylistDeletion?
    var isPlaylistDeletionShown: Bool {
        get { pendingPlaylistDeletion != nil }
        set { if !newValue { pendingPlaylistDeletion = nil } }
    }
    /// An OPML import is running.
    private(set) var isImporting = false
    /// The alert on screen, if any.
    var notice: Notice?
    var isNoticeShown: Bool {
        get { notice != nil }
        set { if !newValue { notice = nil } }
    }
    /// The unfollow waiting for confirmation, if any.
    private(set) var pendingUnfollow: PendingUnfollow?
    var isUnfollowConfirmationShown: Bool {
        get { pendingUnfollow != nil }
        set { if !newValue { pendingUnfollow = nil } }
    }
    /// Shows being checked on their own (a show page's Refresh), by id.
    private(set) var refreshingShows: Set<String> = []

    /// Whether this process is the host of the app's tests, which must not
    /// touch the owner's library or the network.
    private let isTestHost: Bool

    /// The app's own model: the library on disk, the network, `UserDefaults`.
    /// When the app hosts its tests, an empty library in memory instead.
    static func live() throws -> AppModel {
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let container = try ModelContainer.library(testing ? .inMemory : .onDisk)
        // The test host keeps its files and settings to itself, away from the owner's.
        let folder = try testing ? Self.temporaryDownloads() : DownloadFolder.standard()
        let clock = CorrectedClock()
        let library = Library(container: container, clock: clock, downloadFolder: folder)
        let defaults = testing ? (UserDefaults(suiteName: "sonic-test-host") ?? .standard) : .standard
        let player = Player(
            library: library, engine: AVPlayerEngine(), settings: PlaybackSettings(defaults: defaults),
            defaults: defaults)
        let directory = ItunesDirectory()
        let model = AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: testing
                ? .offline()
                : SearchModel(finder: ShowFinder(directory: directory), library: library.search, defaults: defaults),
            player: player,
            // The test host must not ask for the local network.
            outputs: testing
                ? nil
                : SoundOutputs(
                    player: player, speakers: CastSpeakers(owner: SoundOutputs.owner(in: defaults)), defaults: defaults),
            downloads: Downloader(library: library, folder: folder, settings: DownloadSettings(defaults: defaults)),
            digests: testing
                ? nil
                : DigestMaker(library: library, speech: AppleSpeech(), model: AppleModel(), defaults: defaults),
            sync: testing ? .offline(library) : .google(library, clock: clock, defaults: defaults),
            spotify: testing
                ? .offline(library: library) : .live(library: library, directory: directory, defaults: defaults),
            spotifySaves: testing ? .offline(library: library) : .live(library: library, defaults: defaults),
            menuBar: MenuBarSetting(defaults: defaults), appearance: Appearance(defaults: defaults),
            sidebarOrder: SidebarOrder(library: library, defaults: defaults))
        if testing { SonicLog.app.info("hosting tests: the library is in memory and nothing is checked") }
        return model
    }

    /// An empty library in memory, for previews.
    static func preview(transport: any FeedTransport = URLSessionFeedFetcher()) -> AppModel {
        let container = try! ModelContainer.library(.inMemory)
        let library = Library(container: container, transport: transport)
        let defaults = UserDefaults(suiteName: "sonic-preview") ?? .standard
        let player = Player(
            library: library, engine: AVPlayerEngine(), settings: PlaybackSettings(defaults: defaults),
            defaults: defaults)
        let folder = try! temporaryDownloads()
        return AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(library: library.search), player: player,
            downloads: Downloader(library: library, folder: folder, settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), isTestHost: true)
    }

    /// A download folder of its own in the temporary folder (tests, previews).
    static func temporaryDownloads() throws -> DownloadFolder {
        let folder = DownloadFolder(
            url: FileManager.default.temporaryDirectory.appending(path: "sonic-downloads-\(UUID().uuidString)"))
        try folder.create()
        return folder
    }

    init(
        container: ModelContainer, library: Library, refresher: Refresher, search: SearchModel, player: Player,
        outputs: SoundOutputs? = nil, downloads: Downloader, digests: DigestMaker? = nil, sync: SyncCoordinator,
        spotify: SpotifyImportModel? = nil, spotifySaves: SpotifySaves? = nil,
        menuBar: MenuBarSetting? = nil, appearance: Appearance? = nil, sidebarOrder: SidebarOrder? = nil,
        isTestHost: Bool? = nil
    ) {
        self.container = container
        self.library = library
        self.refresher = refresher
        self.search = search
        self.player = player
        self.outputs = outputs ?? SoundOutputs(player: player, speakers: NoSpeakers())
        self.downloads = downloads
        self.digests =
            digests
            ?? DigestMaker(
                library: library, speech: NoSpeech(), model: NoModel(),
                defaults: UserDefaults(suiteName: "sonic-preview") ?? .standard)
        self.sync = sync
        self.spotify = spotify ?? .offline(library: library)
        self.spotifySaves = spotifySaves ?? .offline(library: library)
        let previewDefaults = UserDefaults(suiteName: "sonic-preview") ?? .standard
        self.menuBar = menuBar ?? MenuBarSetting(defaults: previewDefaults)
        self.appearance = appearance ?? Appearance(defaults: previewDefaults)
        self.sidebarOrder = sidebarOrder ?? SidebarOrder(library: library, defaults: previewDefaults)
        let isTestHost =
            isTestHost ?? (ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
        self.isTestHost = isTestHost
        nowPlaying =
            isTestHost
            ? nil
            : NowPlaying(player: player) { address in
                await ArtworkLoader.shared.image(at: address, pixels: 600)
            }
        spotlight = isTestHost ? nil : library.spotlightIndexer()
        // Starting or ending a search shows its own root, not a page pushed before. At once,
        // not when the window sees the change: by then the page to show instead may be there.
        search.onActiveChange = { [weak self] in self?.path = [] }
    }

    /// Connects the system's media controls, puts the episode played last back
    /// in the player, picks up downloads, syncs with Drive, checks for new
    /// episodes when the last check is stale, and starts the periodic check
    /// (none of it while hosting tests). Automatic downloads follow each check;
    /// a played episode's download goes.
    func start() async {
        guard !isTestHost else { return }
        nowPlaying?.start()
        let (downloads, digests, player, sync, spotifySaves) = (downloads, digests, player, sync, spotifySaves)
        refresher.afterCheck = {
            // Beside it: neither waits for the other's servers.
            Task { await spotifySaves.send() }
            await downloads.afterRefresh($0)
        }
        downloads.onDownloaded = { ref in Task { await digests.downloaded(ref) } }
        digests.onMade = { _ in Task { await player.followDigest() } }
        library.fetchMadeTranscripts { try await sync.madeTranscript(of: $0) }
        player.onFinished = { ref in Task { await downloads.episodeFinished(ref) } }
        sync.onSynced = {
            await player.catchUpWithLibrary()
            await player.followShowSettings()
            await player.followDigest()
            // What was saved on the phone.
            Task { await spotifySaves.send() }
        }
        // What was followed on it.
        sync.onShowsRead = { await spotifySaves.send() }
        sync.onSignedIn = { NSApp.activate() }
        spotifySaves.onSignedIn = { NSApp.activate() }
        await player.restore()
        // It may take seconds to find the speaker, or not to.
        Task { [outputs] in await outputs.resume() }
        followSleep()
        await downloads.start()
        await digests.catchUp()
        // Before the check, so that shows followed on another device are in it.
        await sync.sync(.launch)
        await refresher.refreshIfStale()
        // What was left when Sonic quit, if neither a sync nor a check has sent it.
        Task { await spotifySaves.send() }
        // After the first check, whose new episodes it then finds at once.
        if let spotlight { Task(priority: .utility) { await spotlight.run() } }
        // Later checks sync first by themselves.
        refresher.beforeCheck = { await sync.sync(.refresh) }
        refresher.start()
    }

    /// Whether quitting has anything to finish: a place to save, or a change to send.
    var needsTimeToQuit: Bool { player.episode != nil || sync.state.isConnected }

    /// A speaker plays on while the Mac sleeps, and is asked how far it is afterwards.
    private func followSleep() {
        let center = NSWorkspace.shared.notificationCenter
        Task { [outputs] in
            for await _ in center.notifications(named: NSWorkspace.willSleepNotification).map({ _ in () }) {
                outputs.rest()
            }
        }
        Task { [outputs] in
            for await _ in center.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                outputs.wake()
            }
        }
    }

    /// Saves where the episode is, then sends what Drive has not got yet. The
    /// player comes first: its place is the change most worth sending. A speaker
    /// plays on without Sonic.
    func prepareToQuit() async {
        await player.prepareToQuit()
        outputs.leave()
        await sync.prepareToQuit()
    }

    // MARK: - Navigation

    /// Opens a page in the detail pane, above what is open there, or in the place of a search's
    /// results; nothing happens when the page is already in front.
    func open(_ route: Route, leavingSearch: Bool = false) {
        // First: the end of a search closes the pages over its results, and may show the page itself.
        if leavingSearch, !isInFront(route) { search.clear() }
        guard !isInFront(route) else { return }
        path.append(route)
    }

    private func isInFront(_ route: Route) -> Bool {
        if let last = path.last { return last == route }
        // A followed show's page is also a place in the sidebar.
        if case .show(let id) = route { return selection == .show(id) && !search.isActive }
        return false
    }

    /// Opens an episode's page (from the player, or a menu), leaving search.
    func openEpisodePage(_ ref: EpisodeRef) {
        open(.episode(showID: ref.showID, guid: ref.guid), leavingSearch: true)
    }

    /// Opens what a Spotlight result stands for.
    func openFound(_ item: SpotlightItem) {
        switch item {
        case .show(let id):
            search.clear()
            selection = .show(id)
            path = []
        case .episode(let ref): openEpisodePage(ref)
        }
    }

    /// Opens an episode's transcript, from its page or the player.
    func openTranscript(_ ref: EpisodeRef) {
        open(.transcript(showID: ref.showID, guid: ref.guid), leavingSearch: true)
    }

    /// Puts the cursor in the search field.
    func focusSearch() {
        searchFocusRequests += 1
    }

    /// Puts the cursor in the sidebar's search field.
    func focusLibrarySearch() {
        librarySearchFocusRequests += 1
    }

    /// Looks for new shows with the words the library had no use for.
    func findNewShows() {
        let words = librarySearch
        librarySearch = ""
        search.text = words
        search.submit()
    }

    // MARK: - Library actions

    /// Follows a show search found, staying where the window is: the result's
    /// button turns to Following. A failure is shown in an alert.
    func followFound(_ feedURL: String) async {
        guard search.beginFollowing(feedURL) else { return }
        let result = await library.follow(feedURL)
        search.endFollowing(feedURL, result)
        if case .failed(let reason) = result {
            notice = Notice(title: "The show could not be followed", message: reason)
        }
        tellSpotify()
    }

    /// Follows `address`, then opens the show. Returns the reason when it failed.
    func follow(_ address: String) async -> String? {
        switch await library.follow(address) {
        case .followed(let showID, _), .alreadyFollowed(let showID):
            selection = .show(showID)
            tellSpotify()
            return nil
        case .failed(let reason):
            return reason
        }
    }

    /// Has Spotify told of what was just followed, if the owner wants that; nobody waits for it.
    func tellSpotify() {
        Task { [spotifySaves] in await spotifySaves.send() }
    }

    /// Opens the file picker for one kind of file.
    func chooseFile(for kind: FileImport) {
        fileImport = kind
        isFilePickerShown = true
    }

    /// Imports the file the picker was opened for.
    func importFile(from url: URL) async {
        switch fileImport {
        case .opml: await importOPML(from: url)
        case .playlist: await importPlaylists(from: url)
        }
    }

    /// Reads a file the person picked. The picker hands out a security-scoped
    /// URL: the sandbox lets Sonic read it only within this scope.
    func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    /// Imports an OPML file the person picked, then reports what happened.
    func importOPML(from url: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            notice = .imported(try await library.importOPML(try read(url)))
            tellSpotify()
        } catch let error as OPMLError {
            notice = Notice(title: "The file could not be imported", message: error.message)
        } catch {
            SonicLog.app.error("could not read \(url.lastPathComponent, privacy: .public): \(error)")
            notice = Notice(title: "The file could not be imported", message: error.localizedDescription)
        }
    }

    /// Opens the sheet with a show's own settings.
    func askForSettings(of show: Show) {
        showSettingsRequest = ShowSettingsRequest(show)
    }

    /// Gives a show its own settings, which the episode playing takes up too.
    func saveSettings(of showID: String, _ settings: ShowSettings) {
        let player = player
        listen("could not save the settings of \(showID)") {
            try await $0.setSettings(of: showID, settings)
            await player.followShowSettings()
        }
    }

    /// Asks the person to confirm unfollowing `show`.
    func askToUnfollow(_ show: Show) {
        pendingUnfollow = PendingUnfollow(showID: show.showID, title: show.title ?? show.feedURL)
    }

    /// Unfollows a show, and leaves its page if it is open.
    func unfollow(_ showID: String) async {
        pendingUnfollow = nil
        do {
            try await library.unfollow(showID)
        } catch {
            SonicLog.app.error("could not unfollow \(showID, privacy: .public): \(error)")
            notice = Notice(title: "The show could not be unfollowed", message: error.localizedDescription)
            return
        }
        openGroups.remove(showID)
        if selection == .show(showID) {
            selection = .place(.home)
        } else {
            path.removeAll { route in
                switch route {
                case .show(let id), .episode(let id, _), .transcript(let id, _, _), .recommended(let id): id == showID
                case .preview: false
                }
            }
        }
    }

    /// Checks one show's feed now.
    func refresh(_ showID: String) async {
        guard refreshingShows.insert(showID).inserted else { return }
        defer { refreshingShows.remove(showID) }
        _ = await library.refresh(showID)
    }

    /// Checks every show (the Refresh command).
    func refreshAll() {
        Task { await refresher.refreshAll() }
    }

    // MARK: - Drive sync

    /// Connects Drive with the Google client file the person picked.
    func connectDrive(clientFile url: URL) async {
        do {
            await sync.connect(clientFile: Array(try read(url)))
        } catch {
            SonicLog.sync.error("could not read the client file: \(error)")
            notice = Notice(title: "The file could not be read", message: error.localizedDescription)
        }
    }

    // MARK: - Listening

    /// Plays an episode, from `seconds` when given (a timestamp in its notes).
    func play(_ ref: EpisodeRef, from seconds: Double? = nil) {
        Task { await player.play(ref, startAt: seconds) }
    }

    /// Plays the episode, or pauses it when it is the one playing.
    func playOrPause(_ ref: EpisodeRef) {
        if player.episode?.ref == ref {
            player.playOrPause()
        } else {
            play(ref)
        }
    }

    /// Whether `ref` is the episode in the player and playing.
    func isPlaying(_ ref: EpisodeRef) -> Bool {
        player.isPlaying && player.episode?.ref == ref
    }

    func playNext(_ ref: EpisodeRef) {
        listen("could not queue \(ref)") { try await $0.playNext(ref) }
    }

    func playLast(_ ref: EpisodeRef) {
        listen("could not queue \(ref)") { try await $0.playLast(ref) }
    }

    func removeFromUpNext(_ ref: EpisodeRef) {
        listen("could not take \(ref) out of Up Next") { try await $0.removeFromUpNext(ref) }
    }

    func moveInUpNext(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        listen("could not reorder Up Next") { try await $0.moveInUpNext(fromOffsets: offsets, toOffset: destination) }
    }

    func clearUpNext() {
        listen("could not clear Up Next") { try await $0.clearUpNext() }
    }

    func download(_ ref: EpisodeRef) {
        Task { await downloads.download(ref) }
    }

    /// Stops a download under way, or removes a finished one.
    func removeDownload(_ ref: EpisodeRef) {
        Task { await downloads.remove(ref) }
    }

    /// Listens to an episode: its transcript, a summary, chapters and the ads.
    func summarize(_ ref: EpisodeRef) {
        digests.make(ref)
    }

    /// Removes what was made of an episode, on every device.
    func removeDigest(_ ref: EpisodeRef) {
        let player = player
        listen("could not remove the summary of \(ref)") {
            try await $0.removeDigest(of: ref)
            await player.followDigest()
        }
    }

    /// Saves an episode, or takes it out of Saved.
    func setSaved(_ ref: EpisodeRef, _ saved: Bool) {
        setSaved([ref], saved)
    }

    /// Saves episodes together, the first of them on top, or takes them out of Saved.
    func setSaved(_ refs: [EpisodeRef], _ saved: Bool) {
        let spotifySaves = spotifySaves
        listen("could not \(saved ? "save" : "unsave") \(refs.count) episodes") {
            try await $0.setSaved(refs, saved)
            await spotifySaves.send()
        }
    }

    /// Marks an episode played or unplayed.
    func setPlayed(_ ref: EpisodeRef, _ played: Bool) {
        listen("could not mark \(ref)") { try await $0.setPlayed(ref, played) }
    }

    /// Runs a library change; a failure is logged and shown.
    func listen(_ failure: String, _ change: @escaping @Sendable (Library) async throws -> Void) {
        let library = library
        Task {
            do {
                try await change(library)
            } catch {
                SonicLog.app.error("\(failure, privacy: .public): \(String(describing: error), privacy: .public)")
                notice = Notice(title: "That did not work", message: error.localizedDescription)
            }
        }
    }
}
