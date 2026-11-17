import Foundation
import Network
import OSLog
import PhoneKeysShared

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.mac", category: "server")

/// TLS-PSK server: advertises itself via Bonjour, accepts one paired phone at a
/// time, decodes NDJSON messages, and hands them to the injector.
///
/// Only devices holding the pairing key complete the TLS handshake. A new
/// connection replaces the current one only after its handshake succeeds, so
/// an unpaired device can't kick the phone off.
///
/// All Network callbacks run on the main queue, so state is main-actor isolated.
@MainActor
@Observable
final class AgentServer {
    enum Status: Equatable {
        case unpaired
        case stopped
        case listening
        case connected(device: String)
        case failed(String)
    }

    private(set) var status: Status = .unpaired
    /// Called for every message that should become keystrokes.
    var onMessage: ((Message) -> Void)?

    private var psk: Data?
    private var listener: NWListener?
    private var connection: NWConnection?             // the active, authenticated phone
    private var pending: [ObjectIdentifier: NWConnection] = [:]   // handshakes in progress
    private var decoder = LineDecoder()

    /// Starts (or restarts) listening with this pairing key.
    func start(psk: Data) {
        stop()
        self.psk = psk

        let listener: NWListener
        do {
            listener = try NWListener(using: SecureTransport.parameters(psk: psk),
                                      on: NWEndpoint.Port(rawValue: phoneKeysPort)!)
        } catch {
            status = .failed("Can't listen on port \(phoneKeysPort): \(error.localizedDescription)")
            log.error("listener init failed: \(error.localizedDescription, privacy: .public)")
            return
        }

        let name = Host.current().localizedName ?? "Mac"
        listener.service = NWListener.Service(name: name, type: phoneKeysServiceType)

        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.listenerStateChanged(state) }
        }
        listener.newConnectionHandler = { [weak self] conn in
            MainActor.assumeIsolated { self?.handshake(conn) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// Restarts with the last key (e.g. after "Stop Server").
    func resume() {
        if let psk { start(psk: psk) } else { status = .unpaired }
    }

    func stop() {
        pending.values.forEach { $0.cancel() }
        pending = [:]
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        status = psk == nil ? .unpaired : .stopped
    }

    /// Forget the key entirely: no listening until paired again.
    func unpair() {
        psk = nil
        stop()
    }

    // MARK: - Listener

    private func listenerStateChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            log.notice("listening (TLS-PSK) on port \(phoneKeysPort, privacy: .public)")
            if connection == nil { status = .listening }
        case let .failed(error):
            log.error("listener failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
            listener?.cancel()
            listener = nil
        default:
            break
        }
    }

    // MARK: - Connections

    /// Waits for the TLS handshake before the connection can affect anything.
    private func handshake(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        pending[id] = conn
        log.notice("handshake from \(String(describing: conn.endpoint), privacy: .public)")

        conn.stateUpdateHandler = { [weak self, weak conn] state in
            MainActor.assumeIsolated {
                guard let self, let conn else { return }
                self.connectionStateChanged(state, conn)
            }
        }
        conn.start(queue: .main)
    }

    private func connectionStateChanged(_ state: NWConnection.State, _ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        switch state {
        case .ready where pending[id] != nil:
            // Handshake succeeded: this device has the key. It becomes the active phone.
            pending[id] = nil
            log.notice("authenticated connection from \(String(describing: conn.endpoint), privacy: .public)")
            connection?.cancel()
            connection = conn
            decoder = LineDecoder()
            status = .connected(device: "iPhone")
            receive(on: conn)

        case let .failed(error), let .waiting(error):
            if pending.removeValue(forKey: id) != nil {
                log.notice("rejected connection: \(error.localizedDescription, privacy: .public)")
                conn.cancel()
            } else if conn === connection {
                log.notice("connection lost: \(error.localizedDescription, privacy: .public)")
                closeActive()
            }

        case .cancelled:
            pending[id] = nil
            if conn === connection { closeActive() }

        default:
            break
        }
    }

    private func closeActive() {
        connection?.cancel()
        connection = nil
        if listener != nil { status = .listening }
    }

    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak conn] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                if let data, !data.isEmpty {
                    self.handle(self.decoder.append(data))
                }
                if isComplete || error != nil {
                    log.notice("connection closed")
                    self.closeActive()
                } else {
                    self.receive(on: conn)
                }
            }
        }
    }

    private func handle(_ outputs: [LineDecoder.Output]) {
        for output in outputs {
            switch output {
            case let .invalid(reason):
                log.error("invalid message: \(reason, privacy: .public)")
            case let .message(message):
                handle(message)
            }
        }
    }

    private func handle(_ message: Message) {
        switch message {
        case let .hello(version, device):
            guard version == phoneKeysProtocolVersion else {
                log.error("protocol mismatch: phone v\(version), Mac v\(phoneKeysProtocolVersion)")
                status = .failed("Protocol mismatch (phone v\(version), Mac v\(phoneKeysProtocolVersion))")
                closeActive()
                return
            }
            log.notice("hello from \(device, privacy: .public)")
            status = .connected(device: device)
        case .ping:
            log.debug("ping")
        default:
            // Typed text is never logged.
            onMessage?(message)
        }
    }
}
