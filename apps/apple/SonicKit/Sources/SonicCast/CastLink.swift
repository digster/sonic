import Foundation
import Network
import SonicModel

/// The line to a speaker, as `CastClient` uses it: bytes there and back. The tests
/// have one that ends in a speaker of their own.
@MainActor
protocol CastLink: AnyObject {
    var onEvent: (@MainActor (CastLinkEvent) -> Void)? { get set }
    func open()
    func send(_ data: Data)
    /// Nothing is reported after this.
    func close()
}

enum CastLinkEvent {
    case opened
    case received(Data)
    /// Closed by the other side, or out of reach. The last event.
    case closed(String)
}

/// The real one: TLS over TCP, on `Network.framework`.
///
/// A speaker's certificate is its own, signed by nobody a Mac knows, so it is not
/// checked. (Google's kit asks a speaker to prove that it is one, with a key Google
/// signed; Sonic does not.) What a stranger in the house could learn by posing as a
/// speaker is the address of the episode it is given.
@MainActor
final class NetworkLink: CastLink {
    var onEvent: (@MainActor (CastLinkEvent) -> Void)?
    private let connection: NWConnection
    private var isOver = false

    init(to endpoint: NWEndpoint) {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions, { _, _, answer in answer(true) }, .main)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        tcp.noDelay = true  // short commands that someone waits for
        connection = NWConnection(to: endpoint, using: NWParameters(tls: tls, tcp: tcp))
    }

    func open() {
        // Everything comes on the main queue, which is the main actor's.
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.changed(to: state) }
        }
        connection.start(queue: .main)
    }

    private func changed(to state: NWConnection.State) {
        switch state {
        case .ready:
            onEvent?(.opened)
            receive()
        case .failed(let error): end("\(error)")
        // It would try again by itself for ever; `CastSpeaker` decides how long that is worth.
        case .waiting(let error): end("\(error)")
        default: break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isDone, error in
            MainActor.assumeIsolated {
                guard let self, !self.isOver else { return }
                if let data, !data.isEmpty { self.onEvent?(.received(data)) }
                if let error {
                    self.end("\(error)")
                } else if isDone {
                    self.end("closed by the speaker")
                } else if !self.isOver {
                    self.receive()
                }
            }
        }
    }

    func send(_ data: Data) {
        guard !isOver else { return }
        // A failure shows in the connection's state.
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    func close() {
        guard !isOver else { return }
        isOver = true
        onEvent = nil
        // Not `forceCancel`: what was sent last ("stop", "close") still goes out.
        connection.cancel()
    }

    private func end(_ reason: String) {
        guard !isOver else { return }
        let tell = onEvent
        close()
        tell?(.closed(reason))
    }
}
