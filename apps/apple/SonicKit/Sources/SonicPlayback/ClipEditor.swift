import AVFoundation
import Foundation
import Observation
import SonicModel

/// Lets a clip be heard before it is shared, beside the player and without its history.
@MainActor
public protocol ClipListening: AnyObject {
    /// Called when the clip has played to its end.
    var onEnd: () -> Void { get set }
    func play(_ file: URL)
    func stop()
}

/// What the clip sheet does: moves the clip's ends, cuts it, and lets it be heard (the
/// phone's `ClipEditor`). It is cut when it is first needed, and what is heard is the very
/// file that is shared; moving an end makes it another clip.
@MainActor
@Observable
public final class ClipEditor {
    public private(set) var clip: Clip
    public private(set) var isMaking = false
    /// How much of the episode has been fetched, while that is what it waits for.
    public private(set) var fetched: Double?
    public private(set) var hasFailed = false
    public private(set) var isListening = false

    /// The part of the episode to choose from: a clip of any length fits on either side of the moment.
    public let reach: ClosedRange<Int64>
    private static let near: Int64 = 150

    @ObservationIgnored private let durationSec: Int64?
    @ObservationIgnored private let make: (Clip, @escaping @Sendable (Double) -> Void) async throws -> URL
    @ObservationIgnored private let sound: any ClipListening
    @ObservationIgnored private var made: (clip: Clip, file: URL)?
    @ObservationIgnored private var making: Task<Void, Never>?

    public init(
        momentSec: Int64, durationSec: Int64?, sound: any ClipListening = ClipSound(),
        make: @escaping (Clip, @escaping @Sendable (Double) -> Void) async throws -> URL
    ) {
        let proposed = Clip(before: momentSec, durationSec: durationSec)
        clip = proposed
        reach =
            max(0, momentSec - Self.near)...max(min(momentSec + Self.near, durationSec ?? .max), proposed.endSec)
        self.durationSec = durationSec
        self.sound = sound
        self.make = make
        sound.onEnd = { [weak self] in self?.isListening = false }
    }

    public func start(at sec: Int64) {
        change(to: clip.starting(at: min(max(sec, reach.lowerBound), reach.upperBound), durationSec: durationSec))
    }

    public func end(at sec: Int64) {
        change(to: clip.ending(at: min(max(sec, reach.lowerBound), reach.upperBound), durationSec: durationSec))
    }

    private func change(to other: Clip) {
        guard other != clip else { return }
        stop()
        clip = other
    }

    /// Plays the clip, or stops it.
    public func listen() {
        if isListening { return quiet() }
        withFile { [weak self] file in
            self?.isListening = true
            self?.sound.play(file)
        }
    }

    /// Hands over the clip's file once it is there, for sharing or saving.
    public func use(_ then: @escaping (URL) -> Void) {
        withFile { [weak self] file in
            self?.quiet()
            then(file)
        }
    }

    /// Nothing goes on after this: the sheet closes, or the clip is another one now.
    public func stop() {
        quiet()
        making?.cancel()
        making = nil
        isMaking = false
        fetched = nil
        hasFailed = false
    }

    private func quiet() {
        sound.stop()
        isListening = false
    }

    private func withFile(_ then: @escaping (URL) -> Void) {
        let wanted = clip
        if let made, made.clip == wanted, FileManager.default.fileExists(atPath: made.file.path) {
            return then(made.file)
        }
        making?.cancel()
        isMaking = true
        hasFailed = false
        making = Task { [weak self, make] in
            let result: Result<URL, any Error>
            do {
                result = .success(
                    try await make(wanted) { fraction in
                        Task { @MainActor in
                            // A late word about a clip that was moved on from says nothing.
                            if let self, self.isMaking, self.clip == wanted { self.fetched = fraction }
                        }
                    })
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            self.isMaking = false
            self.fetched = nil
            switch result {
            case .success(let file):
                self.made = (wanted, file)
                then(file)
            case .failure: self.hasFailed = true  // the log says why
            }
        }
    }
}

/// Plays a clip's file.
@MainActor
public final class ClipSound: ClipListening {
    public var onEnd: () -> Void = {}
    private var player: AVPlayer?
    private var ending: Task<Void, Never>?

    public init() {}

    public func play(_ file: URL) {
        stop()
        let item = AVPlayerItem(url: file)
        let player = AVPlayer(playerItem: item)
        self.player = player
        ending = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification)
                .compactMap({ $0.object as? AVPlayerItem === item ? true : nil })
            {
                self?.stop()
                self?.onEnd()
                return
            }
        }
        player.play()
    }

    public func stop() {
        ending?.cancel()
        ending = nil
        player?.pause()
        player = nil
    }
}
