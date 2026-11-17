import Foundation
import Network
import OSLog
import PhoneKeysShared

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.mac", category: "server")

/// TCP server: advertises itself via Bonjour, accepts one phone at a time,
/// decodes NDJSON messages, and hands them to the injector.
///
/// All Network callbacks run on the main queue, so state is main-actor isolated.
@MainActor
@Observable
final class AgentServer {
    enum Status: Equatable {
        case stopped
        case listening
        case connected(device: String)
        case failed(String)
    }

    private(set) var status: Status = .stopped
    /// Called for every message that should become keystrokes.
    var onMessage: ((Message) -> Void)?

    private var listener: NWListener?
    private var connection: NWConnection?
    private var decoder = LineDecoder()

    func start() {
        guard listener == nil else { return }

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                       // send each keystroke immediately
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true          // allow AWDL (no shared router needed)

        let listener: NWListener
        do {
            listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: phoneKeysPort)!)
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
            MainActor.assumeIsolated { self?.accept(conn) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        status = .stopped
    }

    // MARK: - Listener

    private func listenerStateChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            log.notice("listening on port \(phoneKeysPort, privacy: .public)")
            if connection == nil { status = .listening }
        case let .failed(error):
            log.error("listener failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
            listener?.cancel()
            listener = nil
        case .cancelled:
            break
        default:
            break
        }
    }

    // MARK: - Connection

    /// Newest connection wins: a reconnecting phone replaces its stale connection.
    private func accept(_ conn: NWConnection) {
        log.notice("new connection from \(String(describing: conn.endpoint), privacy: .public)")
        connection?.cancel()
        connection = conn
        decoder = LineDecoder()

        conn.stateUpdateHandler = { [weak self, weak conn] state in
            MainActor.assumeIsolated {
                guard let self, let conn else { return }
                self.connectionStateChanged(state, conn)
            }
        }
        conn.start(queue: .main)
        receive(on: conn)
    }

    private func connectionStateChanged(_ state: NWConnection.State, _ conn: NWConnection) {
        guard conn === connection else { return }
        switch state {
        case .ready:
            status = .connected(device: "unknown device")
        case .failed, .cancelled:
            log.notice("connection closed")
            connection = nil
            status = listener == nil ? .stopped : .listening
        default:
            break
        }
    }

    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak conn] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                if let data, !data.isEmpty {
                    self.handle(self.decoder.append(data))
                }
                if isComplete || error != nil {
                    conn.cancel()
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
                connection?.cancel()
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
