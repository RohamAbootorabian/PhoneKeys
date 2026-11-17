import Foundation
import Network
import OSLog
import PhoneKeysShared

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.mac", category: "server")

/// TLS-PSK server: advertises itself via Bonjour, accepts one paired phone at a
/// time, decodes NDJSON messages, and hands them to the injector.
///
/// Only devices holding the pairing key complete the TLS handshake. A new
/// connection replaces the current one only after its handshake succeeds AND
/// it sends `hello`, so an unpaired device can't kick the phone off, and the
/// phone's parallel IPv4/IPv6 attempts (only one of which it keeps) don't
/// replace each other.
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
    /// Authenticated (TLS ok) but no `hello` yet. Each has its own decoder.
    private var candidates: [ObjectIdentifier: (conn: NWConnection, decoder: LineDecoder)] = [:]
    private var decoder = LineDecoder()
    private var lastReceived = ContinuousClock.now
    private var watchdog: Task<Void, Never>?

    /// The phone pings every 2 s. If nothing arrives for this long, the
    /// connection is dead (phone asleep, out of range, Wi-Fi changed).
    private static let idleLimit: Duration = .seconds(8)

    /// True while the user wants the server running (paired and not stopped).
    /// A failed listener is retried for as long as this is true.
    private var wantsListening = false
    private var restartTask: Task<Void, Never>?

    /// Starts (or restarts) listening with this pairing key.
    func start(psk: Data) {
        stop()
        self.psk = psk
        wantsListening = true
        openListener()
    }

    private func openListener() {
        guard wantsListening, listener == nil, let psk else { return }
        restartTask?.cancel()

        let params = SecureTransport.parameters(psk: psk)
        // A just-closed listener can hold the port for a moment; allow re-binding.
        params.allowLocalEndpointReuse = true

        let listener: NWListener
        do {
            listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: phoneKeysPort)!)
        } catch {
            status = .failed("Can't listen on port \(phoneKeysPort): \(error.localizedDescription)")
            log.error("listener init failed: \(error.localizedDescription, privacy: .public); retrying")
            scheduleListenerRestart()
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

    /// Re-opens the listener only if it is gone (e.g. failed during sleep).
    /// A healthy listener survives sleep, so it is left alone.
    func ensureListening() {
        if wantsListening, listener == nil { openListener() }
    }

    func stop() {
        wantsListening = false
        restartTask?.cancel()
        restartTask = nil
        pending.values.forEach { $0.cancel() }
        pending = [:]
        candidates.values.forEach { $0.conn.cancel() }
        candidates = [:]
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
            log.error("listener failed: \(error.localizedDescription, privacy: .public); retrying")
            status = .failed(error.localizedDescription)
            listener?.cancel()
            listener = nil
            scheduleListenerRestart()
        default:
            break
        }
    }

    private func scheduleListenerRestart() {
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.openListener()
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
            // Handshake succeeded: this device has the key. It becomes the
            // active phone once it says hello.
            pending[id] = nil
            log.notice("authenticated connection from \(String(describing: conn.endpoint), privacy: .public)")
            candidates[id] = (conn, LineDecoder())
            receiveHello(on: conn)
            Task { [weak self, weak conn] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, let conn, self.candidates.removeValue(forKey: ObjectIdentifier(conn)) != nil else { return }
                conn.cancel()    // never said hello (e.g. the phone kept another attempt)
            }

        case let .failed(error), let .waiting(error):
            if candidates.removeValue(forKey: id) != nil {
                conn.cancel()
            } else if pending.removeValue(forKey: id) != nil {
                log.notice("connection attempt failed (wrong key, not TLS, or abandoned by the phone): \(error.localizedDescription, privacy: .public)")
                conn.cancel()
            } else if conn === connection {
                log.notice("connection lost: \(error.localizedDescription, privacy: .public)")
                closeActive()
            }

        case .cancelled:
            pending[id] = nil
            candidates[id] = nil
            if conn === connection { closeActive() }

        default:
            break
        }
    }

    private func closeActive() {
        watchdog?.cancel()
        watchdog = nil
        connection?.cancel()
        connection = nil
        if listener != nil { status = .listening }
    }

    private func send(_ message: Message) {
        guard let connection, let data = try? LineFraming.encode(message) else { return }
        connection.send(content: data, completion: .idempotent)
    }

    private func startWatchdog(for conn: NWConnection) {
        watchdog?.cancel()
        watchdog = Task { [weak self, weak conn] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let conn, conn === self.connection else { return }
                if ContinuousClock.now - self.lastReceived > Self.idleLimit {
                    log.notice("no data for \(Self.idleLimit, privacy: .public); closing dead connection")
                    self.closeActive()
                    return
                }
            }
        }
    }

    /// Reads from an authenticated candidate until its `hello` arrives, then promotes it.
    private func receiveHello(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak conn] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let conn, var candidate = self.candidates[ObjectIdentifier(conn)] else { return }
                let outputs = data.map { candidate.decoder.append($0) } ?? []
                self.candidates[ObjectIdentifier(conn)] = candidate

                if let i = outputs.firstIndex(where: { if case .message(.hello) = $0 { true } else { false } }) {
                    self.candidates[ObjectIdentifier(conn)] = nil
                    self.promote(conn, decoder: candidate.decoder)
                    self.handle(Array(outputs[i...]))       // the hello itself + anything after it
                    if isComplete || error != nil { self.closeActive() } else { self.receive(on: conn) }
                } else if isComplete || error != nil {
                    self.candidates[ObjectIdentifier(conn)] = nil
                    conn.cancel()
                } else {
                    self.receiveHello(on: conn)
                }
            }
        }
    }

    private func promote(_ conn: NWConnection, decoder: LineDecoder) {
        connection?.cancel()
        connection = conn
        self.decoder = decoder
        status = .connected(device: "iPhone")
        lastReceived = .now
        startWatchdog(for: conn)
    }

    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak conn] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                if let data, !data.isEmpty {
                    self.lastReceived = .now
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
            send(.pong)
        case .pong:
            break
        default:
            // Typed text is never logged.
            onMessage?(message)
        }
    }
}
