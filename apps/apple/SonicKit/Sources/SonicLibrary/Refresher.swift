import Foundation
import Observation
import SonicModel

/// How often the Mac checks for new episodes on its own: the phone's choices
/// (Settings, "Check for new episodes"), every 5 hours by default.
public enum RefreshInterval: Int, CaseIterable, Identifiable, Sendable {
    case manual = 0
    case minutes15 = 15
    case minutes30 = 30
    case hour1 = 60
    case hours2 = 120
    case hours5 = 300
    case hours12 = 720
    case day1 = 1440

    public static let standard = RefreshInterval.hours5

    public var id: Int { rawValue }

    /// The interval in seconds; nil for manual only.
    public var seconds: TimeInterval? { self == .manual ? nil : TimeInterval(rawValue * 60) }

    /// What Settings calls it.
    public var title: String {
        switch self {
        case .manual: "Manually only"
        case .minutes15: "Every 15 minutes"
        case .minutes30: "Every 30 minutes"
        case .hour1: "Every hour"
        case .hours2: "Every 2 hours"
        case .hours5: "Every 5 hours"
        case .hours12: "Every 12 hours"
        case .day1: "Once a day"
        }
    }
}

/// Runs every check for new episodes, whatever starts it: the Refresh command
/// (⌘R), opening the app when the last check is stale, and the periodic check
/// at the interval set in Settings.
///
/// One check runs at a time; asking while one runs does nothing, and screens
/// show `isRefreshing`. The interval and the time of the last check live in
/// `UserDefaults`: they are this Mac's own, never synced.
@MainActor
@Observable
public final class Refresher {
    /// A check is running.
    public private(set) var isRefreshing = false
    /// When the last check finished, if ever.
    public private(set) var lastCheck: Date?
    /// How many shows the last check could not read.
    public private(set) var lastFailures = 0
    /// How often to check on its own.
    public private(set) var interval: RefreshInterval
    /// Runs before every check (Drive sync, so shows followed on another device
    /// are checked too).
    @ObservationIgnored public var beforeCheck: (@MainActor () async -> Void)?
    /// Runs after every check with what it found (automatic downloads).
    @ObservationIgnored public var afterCheck: (@MainActor ([RefreshResult]) async -> Void)?

    /// Raised when the library starts to keep something more of a feed (2: which
    /// transcript an episode has; 3: its credits). A server that says "not modified" gives nothing
    /// to read it from, so the first check after that reads every feed whole.
    static let feedVersion = 3

    /// Opening the app checks again when the last check is older than this.
    public static let staleAfter: TimeInterval = 30 * 60

    private let library: Library
    private let defaults: UserDefaults
    private let now: @Sendable () -> Date
    #if os(macOS)
        @ObservationIgnored private var scheduler: NSBackgroundActivityScheduler?
    #endif

    private enum Key {
        static let interval = "refresh.intervalMinutes"
        static let lastCheck = "refresh.lastCheck"
        static let feedVersion = "refresh.feedVersion"
    }

    public init(library: Library, defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = Date.init) {
        self.library = library
        self.defaults = defaults
        self.now = now
        interval = RefreshInterval(rawValue: defaults.object(forKey: Key.interval) as? Int ?? -1) ?? .standard
        lastCheck = defaults.object(forKey: Key.lastCheck) as? Date
    }

    /// Checks every followed show, unless a check is already running (then nil).
    @discardableResult
    public func refreshAll() async -> [RefreshResult]? {
        guard !isRefreshing else {
            SonicLog.feed.debug("a check is already running; this one is dropped")
            return nil
        }
        isRefreshing = true
        defer { isRefreshing = false }
        await beforeCheck?()
        if defaults.integer(forKey: Key.feedVersion) < Self.feedVersion, await library.readFeedsWhole() {
            defaults.set(Self.feedVersion, forKey: Key.feedVersion)
        }
        let results = await library.refreshAll()
        lastFailures = results.count { $0.error != nil }
        lastCheck = now()
        defaults.set(lastCheck, forKey: Key.lastCheck)
        await afterCheck?(results)
        return results
    }

    /// Checks when the last check is older than `staleAfter`, or there was none.
    /// Returns whether it did.
    @discardableResult
    public func refreshIfStale() async -> Bool {
        if let lastCheck, now().timeIntervalSince(lastCheck) < Self.staleAfter { return false }
        return await refreshAll() != nil
    }

    /// Changes how often the Mac checks on its own, and schedules accordingly.
    public func setInterval(_ newValue: RefreshInterval) {
        guard newValue != interval else { return }
        interval = newValue
        defaults.set(newValue.rawValue, forKey: Key.interval)
        #if os(macOS)
            if scheduler != nil { schedule() }
        #endif
    }

    #if os(macOS)
        /// Starts the periodic check (when not manual only). Call once, at launch.
        public func start() {
            schedule()
        }

        /// The periodic check, through `NSBackgroundActivityScheduler`: the system
        /// picks a moment within a tolerance of the interval, when the Mac is awake
        /// and not busy, which costs less energy than a timer. It runs while Sonic
        /// is open; a Mac app that is quit checks when it next opens.
        private func schedule() {
            scheduler?.invalidate()
            scheduler = nil
            guard let seconds = interval.seconds else {
                SonicLog.feed.info("periodic checks are off (manual only)")
                return
            }
            let activity = NSBackgroundActivityScheduler(identifier: "io.github.digster.sonic.refresh")
            activity.repeats = true
            activity.interval = seconds
            activity.tolerance = seconds / 10
            activity.qualityOfService = .utility
            activity.schedule { [weak self] completion in
                let done = CompletionBox(completion)
                Task { @MainActor in
                    await self?.refreshAll()
                    done.call(.finished)
                }
            }
            scheduler = activity
            SonicLog.feed.info("checking for new episodes \(self.interval.title.lowercased(), privacy: .public)")
        }
    #endif
}

#if os(macOS)
    /// Carries the scheduler's completion handler into the task that finishes the
    /// activity. The scheduler calls it from any thread, once; it is not marked
    /// `Sendable` in the SDK, hence the box.
    private final class CompletionBox: @unchecked Sendable {
        private let completion: NSBackgroundActivityScheduler.CompletionHandler

        init(_ completion: @escaping NSBackgroundActivityScheduler.CompletionHandler) {
            self.completion = completion
        }

        func call(_ result: NSBackgroundActivityScheduler.Result) {
            completion(result)
        }
    }
#endif
