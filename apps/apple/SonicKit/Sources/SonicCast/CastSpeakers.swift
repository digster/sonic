import Foundation
import Network
import SonicModel
import SonicPlayback

/// The Google Cast speakers in the house: found with Bonjour, which every one of them
/// answers within two seconds.
///
/// macOS asks the person once whether Sonic may see the local network, at the first
/// look (`NSLocalNetworkUsageDescription`), so nothing here looks before it is asked to.
@MainActor
public final class CastSpeakers: Speakers {
    /// Why no speaker came of it.
    public enum Failure: Error { case notFound }

    public var onFound: (@MainActor ([SpeakerDevice]) -> Void)?
    public var onSearch: (@MainActor (SpeakerSearch) -> Void)?

    private static let service = "_googlecast._tcp"
    /// How long a speaker that is not known yet is waited for.
    private static let findingTakes: Duration = .seconds(6)

    private let owner: String
    private var browser: NWBrowser?
    /// Someone looks at the list, or waits for a speaker.
    private var lookers = 0
    private var endpoints: [String: NWEndpoint] = [:]
    private var devices: [SpeakerDevice] = []

    /// `owner` names this Mac in the note an episode carries on a speaker; the same every time.
    public init(owner: String) {
        self.owner = owner
    }

    // MARK: - Finding

    public func startLooking() {
        lookers += 1
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: parameters)
        // Everything comes on the main queue, which is the main actor's.
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.found(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.changed(to: state) }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    public func stopLooking() {
        lookers = max(0, lookers - 1)
        guard lookers == 0 else { return }
        browser?.cancel()
        browser = nil
        onSearch?(.off)
    }

    private func changed(to state: NWBrowser.State) {
        switch state {
        case .ready: onSearch?(.looking)
        case .waiting(let error), .failed(let error):
            SonicLog.cast.warning("cannot look for speakers: \(error, privacy: .public)")
            if case .dns(let code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) {
                onSearch?(.notAllowed)
            }
        default: break
        }
    }

    private func found(_ results: Set<NWBrowser.Result>) {
        var known: [String: SpeakerDevice] = [:]
        for result in results {
            guard case .bonjour(let record) = result.metadata,
                let device = Self.device(record.dictionary)
            else { continue }
            known[device.id] = device
            endpoints[device.id] = result.endpoint
        }
        devices = known.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        SonicLog.cast.debug("\(self.devices.count) speakers in reach")
        onFound?(devices)
    }

    /// What a speaker says of itself in its record: `id`, `fn` (its name in the house)
    /// and `ca`, a set of bits for what it can do.
    static func device(_ record: [String: String]) -> SpeakerDevice? {
        guard let id = record["id"], !id.isEmpty else { return nil }
        let abilities = record["ca"].flatMap(Int.init) ?? 0
        let kind: SpeakerDevice.Kind =
            abilities & 1 << 5 != 0 ? .group : abilities & 1 != 0 ? .tv : .speaker
        // A name is there in practice; its model is better than nothing.
        return SpeakerDevice(id: id, name: record["fn"] ?? record["md"] ?? "Speaker", kind: kind)
    }

    // MARK: - Connecting

    public func activity(of id: String) async -> SpeakerActivity? {
        guard let endpoint = endpoints[id] else { return nil }
        let speaker = CastSpeaker(owner: owner) { NetworkLink(to: endpoint) }
        defer { speaker.close(stopping: false) }
        try? await speaker.connect()
        return speaker.activity
    }

    public func connect(to id: String) async throws -> any Speaker {
        let endpoint = try await endpoint(of: id)
        // By its name in Bonjour, so it is found again under another address.
        let speaker = CastSpeaker(owner: owner) { NetworkLink(to: endpoint) }
        do {
            try await speaker.connect()
        } catch {
            speaker.close(stopping: false)
            throw error
        }
        return speaker
    }

    private func endpoint(of id: String) async throws -> NWEndpoint {
        if let known = endpoints[id] { return known }
        startLooking()
        defer { stopLooking() }
        let start = ContinuousClock.now
        while start.duration(to: .now) < Self.findingTakes {
            try await Task.sleep(for: .milliseconds(100))
            if let found = endpoints[id] { return found }
        }
        throw Failure.notFound
    }
}
