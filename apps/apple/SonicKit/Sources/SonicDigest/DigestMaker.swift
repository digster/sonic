import Foundation
import Observation
import SonicLibrary
import SonicModel

/// Listening to episodes, one after another: the audio (fetched, unless it is downloaded), what
/// is said in it, then the ads, the chapters and the summary. What comes of it goes into the
/// library, and from there to the other devices.
///
/// One at a time, as they would share the same models. An episode that somebody asked for
/// goes before those that are listened to by themselves.
@MainActor
@Observable
public final class DigestMaker {
    /// How far an episode is.
    public enum Stage: Sendable, Equatable {
        case waiting
        /// The audio is being fetched, from 0 to 1.
        case fetching(Double)
        /// From 0 to 1.
        case listening(Double)
        case writing(Double)
    }

    /// The episodes in hand and waiting.
    public private(set) var stages: [EpisodeRef: Stage] = [:]
    /// Why an episode asked for came to nothing, until it is asked for again.
    public private(set) var problems: [EpisodeRef: String] = [:]
    /// Whether what is downloaded is listened to without asking.
    public private(set) var isAutomatic: Bool

    /// Runs when an episode's digest is in the library.
    @ObservationIgnored public var onMade: (@MainActor (EpisodeRef) -> Void)?

    private let library: Library
    private let speech: any SpeechRecognition
    private let model: any TextModel
    private let defaults: UserDefaults
    private let session: URLSession
    /// Where audio that is not downloaded is kept while it is listened to.
    private let folder: URL
    @ObservationIgnored private var queue: [(ref: EpisodeRef, isAsked: Bool)] = []
    @ObservationIgnored private var running: (ref: EpisodeRef, task: Task<Void, Never>)?

    private static let automaticKey = "digests.automatic"

    /// `configuration` and `folder` are for tests; the defaults suit the app.
    public init(
        library: Library, speech: any SpeechRecognition, model: any TextModel, defaults: UserDefaults = .standard,
        configuration: URLSessionConfiguration = .ephemeral,
        folder: URL = .cachesDirectory.appending(path: "Listening")
    ) {
        self.library = library
        self.speech = speech
        self.model = model
        self.defaults = defaults
        self.folder = folder
        session = AudioFetcher.session(configuration)
        isAutomatic = defaults.bool(forKey: Self.automaticKey)
    }

    // MARK: - Asking

    /// Listens to an episode, once more if there is a digest of it.
    public func make(_ ref: EpisodeRef) {
        problems[ref] = nil
        if let index = queue.firstIndex(where: { $0.ref == ref }) {
            queue.remove(at: index)
        } else if stages[ref] != nil {
            return  // in hand
        }
        stages[ref] = .waiting
        queue.insert((ref, true), at: queue.firstIndex { !$0.isAsked } ?? queue.endIndex)
        next()
    }

    public func cancel(_ ref: EpisodeRef) {
        queue.removeAll { $0.ref == ref }
        if running?.ref == ref { running?.task.cancel() }
        stages[ref] = nil
    }

    /// Turns listening to downloads on or off. On, it starts with those there are.
    public func setAutomatic(_ value: Bool) async {
        isAutomatic = value
        defaults.set(value, forKey: Self.automaticKey)
        if value {
            await catchUp()
        } else {
            for (ref, isAsked) in queue where !isAsked { cancel(ref) }
        }
    }

    /// An episode has been downloaded.
    public func downloaded(_ ref: EpisodeRef) async {
        guard isAutomatic, stages[ref] == nil, await library.digest(of: ref) == nil else { return }
        enqueue(ref)
    }

    /// The downloads that nobody has listened to yet: as Sonic opens, and as it is turned on.
    public func catchUp() async {
        // What a Sonic that quit halfway left behind.
        if running == nil { try? FileManager.default.removeItem(at: folder) }
        guard isAutomatic else { return }
        for ref in await library.downloadsWithoutDigest() where stages[ref] == nil { enqueue(ref) }
    }

    private func enqueue(_ ref: EpisodeRef) {
        stages[ref] = .waiting
        queue.append((ref, false))
        next()
    }

    /// Waits until nothing is in hand or waiting (tests).
    func idle() async {
        while let running { await running.task.value }
    }

    // MARK: - Listening

    private func next() {
        guard running == nil, !queue.isEmpty else { return }
        let (ref, isAsked) = queue.removeFirst()
        running = (
            ref,
            Task(priority: isAsked ? .userInitiated : .utility) {
                await run(ref, isAsked: isAsked)
                running = nil
                next()
            }
        )
    }

    private func run(_ ref: EpisodeRef, isAsked: Bool) async {
        let began = ContinuousClock.now
        do {
            try await listen(to: ref)
            SonicLog.digest.info(
                "listened to \(ref.description, privacy: .public) in \(ContinuousClock.now - began, privacy: .public)")
            stages[ref] = nil
            onMade?(ref)
        } catch {
            stages[ref] = nil
            if Task.isCancelled { return }
            SonicLog.digest.warning(
                "could not listen to \(ref.description, privacy: .public): \(String(describing: error), privacy: .public)"
            )
            // Nobody waits for the others; they are tried again when Sonic opens.
            if isAsked { problems[ref] = Self.words(for: error) }
        }
    }

    private func listen(to ref: EpisodeRef) async throws {
        guard let episode = await library.playable(ref) else {
            throw DigestProblem("This episode has no audio to listen to.")
        }
        let about = await library.about(ref)
        let language = Locale.Language(identifier: about.language ?? Locale.current.identifier(.bcp47))
        if let problem = model.problem(language: language) {
            // The transcript alone is worth having.
            SonicLog.digest.info("transcript only: \(problem, privacy: .public)")
        }

        var fetched: URL?
        defer { if let fetched { try? FileManager.default.removeItem(at: fetched) } }
        if !episode.audioURL.isFileURL {
            fetched = try await AudioFetcher(session: session).fetch(episode.audioURL, into: folder) {
                [weak self] part in
                Task { @MainActor in self?.moved(ref, to: .fetching(part)) }
            }
        }
        moved(ref, to: .listening(0))
        let heard = try await speech.listen(to: fetched ?? episode.audioURL, language: language) { [weak self] part in
            Task { @MainActor in self?.moved(ref, to: .listening(part)) }
        }
        try Task.checkCancellation()
        guard !heard.lines.isEmpty else { throw DigestProblem("Nobody speaks in this episode.") }

        var digest = EpisodeDigest(audioMs: heard.audioMs)
        if model.problem(language: language) == nil {
            moved(ref, to: .writing(0))
            digest = try await write(heard, about, language) { [weak self] part in
                await self?.moved(ref, to: .writing(part))
            }
        }
        try Task.checkCancellation()
        try await library.saveDigest(digest, transcript: heard.lines.paragraphs, of: ref)
    }

    /// Off the main actor: there is much to count in an hour of words.
    @concurrent
    private nonisolated func write(
        _ heard: Heard, _ about: EpisodeAbout, _ language: Locale.Language,
        onProgress: @escaping @Sendable (Double) async -> Void
    ) async throws -> EpisodeDigest {
        var digest = EpisodeDigest(audioMs: heard.audioMs)
        digest.ads = try await AdFinder(model: model, lines: heard.lines, about: about, audioMs: heard.audioMs).ads()
        await onProgress(0.25)
        let parts = Subjects.parts(of: heard.lines, without: digest.ads)
        let isEnglish = language.languageCode == .english
        let writer = DigestWriter(
            model: model, lines: heard.lines, about: about,
            language: isEnglish
                ? nil
                : language.languageCode.flatMap {
                    Locale(identifier: "en").localizedString(forLanguageCode: $0.identifier)
                })
        let written = try await writer.write(parts) { await onProgress(0.25 + 0.75 * $0) }
        digest.chapters = written.chapters
        digest.summary = written.summary
        digest.points = written.points
        return digest
    }

    /// Late news of a stage that is over, or of an episode that was given up, is dropped.
    private func moved(_ ref: EpisodeRef, to stage: Stage) {
        guard running?.ref == ref, let now = stages[ref], Self.order(stage) >= Self.order(now) else { return }
        if stage != now { stages[ref] = stage }
    }

    private static func order(_ stage: Stage) -> Double {
        switch stage {
        case .waiting: 0
        case .fetching(let part): 1 + part / 2
        case .listening(let part): 2 + part / 2
        case .writing(let part): 3 + part / 2
        }
    }

    private static func words(for error: any Error) -> String {
        switch error {
        case let problem as DigestProblem: problem.message
        case is AudioFetcher.NoAudio: "The episode’s audio could not be fetched."
        case let error as URLError where error.code == .notConnectedToInternet: "No internet connection."
        default: "Something went wrong while listening. Try again."
        }
    }
}

extension Library {
    /// What the model is told of an episode.
    func about(_ ref: EpisodeRef) async -> EpisodeAbout {
        let known = await digestSubject(of: ref)
        return EpisodeAbout(
            title: known.title, show: known.show,
            notes: known.notes.map { String(ShowNotes.attributed($0).characters) }, language: known.language)
    }
}
