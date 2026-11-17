import Foundation
import Network
import OSLog
import PhoneKeysShared
import UIKit

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.ios", category: "link")

/// Finds the paired Mac via Bonjour and keeps an encrypted (TLS-PSK) connection to it.
///
/// Reliability:
/// - Heartbeat: `ping` every 2 s; no `pong` for 5 s → connection is dead, reconnect.
/// - Backoff: retries after 0.3, 0.6, 1.2, 2, 3, 3… seconds; reset on success.
/// - Background: disconnects cleanly when the app leaves the screen, reconnects on return.
/// - Network changes: a non-viable connection or a new network path triggers a reconnect.
///
/// All Network callbacks run on the main queue.
@MainActor
@Observable
final class MacLink {
    enum Status: Equatable {
        case idle
        case searching(String)
        case connecting(String)
        case connected(String)
        case lost(String)
        /// TLS handshake failed: the Mac has a different key (re-paired or forgotten).
        case rejected(String)
        /// The Mac is visible on Bonjour but the secure connection doesn't
        /// complete: it's asleep/busy, or (less likely) has a different key.
        case unreachable(String)
        case failed(String)
    }

    private(set) var status: Status = .idle
    /// Round-trip time of the last ping, if connected.
    private(set) var latency: Duration?

    /// Called whenever a fresh connection becomes ready (the Mac's state is unknown).
    var onConnected: (() -> Void)?

    private var pairing: PairingPayload?
    private var browser: NWBrowser?
    private var endpoint: NWEndpoint?
    private var connection: NWConnection?
    private var decoder = LineDecoder()
    private var pathMonitor: NWPathMonitor?
    private var lastPath: NWPath?

    private var retryTask: Task<Void, Never>?
    private var retryAttempt = 0
    private var handshakeTimeout: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var pingSentAt: ContinuousClock.Instant?
    private var lastPong = ContinuousClock.now

    /// If the Mac is visible but the TLS handshake doesn't finish in this time,
    /// the Mac almost certainly has a different key. (On a key mismatch Network
    /// quietly retries other addresses instead of failing, so we can't rely on
    /// a `.tls` error alone.)
    private static let handshakeLimit: Duration = .seconds(5)
    private static let pingInterval: Duration = .seconds(2)
    private static let pongLimit: Duration = .seconds(5)
    private static let backoff: [Duration] = [.milliseconds(300), .milliseconds(600), .milliseconds(1200), .seconds(2), .seconds(3)]

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    // MARK: - Public

    func start(pairing: PairingPayload) {
        stop()
        self.pairing = pairing
        status = .searching(pairing.macName)
        startBrowsing()
        startPathMonitor()
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        disconnect()
        browser?.cancel()
        browser = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        endpoint = nil
        pairing = nil
        status = .idle
    }

    func send(_ messages: [Message]) {
        guard let connection, isConnected, !messages.isEmpty else { return }
        var data = Data()
        for m in messages {
            guard let line = try? LineFraming.encode(m) else { continue }
            data.append(line)
        }
        connection.send(content: data, completion: .contentProcessed { error in
            if let error { log.error("send failed: \(error.localizedDescription, privacy: .public)") }
        })
    }

    /// The app left the screen. iOS would freeze the socket soon anyway, so
    /// close it cleanly; the Mac sees the close immediately.
    func enterBackground() {
        guard pairing != nil else { return }
        log.notice("background: disconnecting")
        retryTask?.cancel()
        disconnect()
        browser?.cancel()
        browser = nil
    }

    /// The app is back on screen: reconnect right away.
    func enterForeground() {
        guard let pairing else { return }
        if browser == nil { startBrowsing() }
        if connection == nil {
            retryAttempt = 0
            if endpoint != nil { connectIfPossible() } else { status = .searching(pairing.macName) }
        } else if isConnected {
            sendPing()      // verify it's still alive; the heartbeat will reconnect if not
        }
    }

    // MARK: - Browsing

    private func startBrowsing() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: phoneKeysServiceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.resultsChanged(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, case let .failed(error) = state else { return }
                log.error("browser failed: \(error.localizedDescription, privacy: .public)")
                self.browser?.cancel()
                self.browser = nil
                self.status = .failed("Can't search the network. Allow Local Network for PhoneKeys in Settings.")
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func resultsChanged(_ results: Set<NWBrowser.Result>) {
        guard let macName = pairing?.macName else { return }
        endpoint = results.first { result in
            if case let .service(name, _, _, _) = result.endpoint { return name == macName }
            return false
        }?.endpoint
        if endpoint != nil, connection == nil {
            retryAttempt = 0          // the Mac (re)appeared: try now, not after a long backoff
            connectIfPossible()
        }
    }

    /// Wi-Fi changed, VPN toggled, etc.: an existing connection may be stuck on
    /// the old interface. Reconnect immediately instead of waiting for the heartbeat.
    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                guard let self else { return }
                defer { self.lastPath = path }
                guard let old = self.lastPath, path.status == .satisfied else { return }
                let oldIfaces = old.availableInterfaces.map(\.name)
                let newIfaces = path.availableInterfaces.map(\.name)
                if oldIfaces != newIfaces, self.connection != nil {
                    log.notice("network path changed (\(oldIfaces, privacy: .public) → \(newIfaces, privacy: .public)); reconnecting")
                    self.reconnectNow()
                }
            }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    // MARK: - Connection

    private func connectIfPossible() {
        guard connection == nil, let pairing else { return }
        guard let endpoint else {
            if !isRejectedOrUnreachable { status = .searching(pairing.macName) }
            return
        }
        retryTask?.cancel()
        if !isRejectedOrUnreachable && !isLostOrConnecting { status = .connecting(pairing.macName) }
        log.notice("connecting to \(pairing.macName, privacy: .public) (attempt \(self.retryAttempt + 1))")

        let conn = NWConnection(to: endpoint, using: SecureTransport.parameters(psk: pairing.key))
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                self.connectionStateChanged(state, macName: pairing.macName)
            }
        }
        conn.viabilityUpdateHandler = { [weak self, weak conn] viable in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection, !viable, self.isConnected else { return }
                log.notice("connection no longer viable; reconnecting")
                self.reconnectNow()
            }
        }
        connection = conn
        decoder = LineDecoder()
        conn.start(queue: .main)
        receive(on: conn)

        handshakeTimeout?.cancel()
        handshakeTimeout = Task { [weak self, weak conn] in
            try? await Task.sleep(for: Self.handshakeLimit)
            guard !Task.isCancelled, let self, let conn, conn === self.connection, !self.isConnected else { return }
            log.error("handshake timed out (Mac asleep, or key mismatch)")
            self.disconnect()
            self.status = .unreachable(pairing.macName)
            self.scheduleRetry(after: .seconds(3))
        }
    }

    private var isRejectedOrUnreachable: Bool {
        switch status {
        case .rejected, .unreachable: true
        default: false
        }
    }

    private var isLostOrConnecting: Bool {
        switch status {
        case .lost, .connecting: true
        default: false
        }
    }

    private func connectionStateChanged(_ state: NWConnection.State, macName: String) {
        switch state {
        case .ready:
            handshakeTimeout?.cancel()
            log.notice("connected (TLS-PSK) to \(macName, privacy: .public)")
            status = .connected(macName)
            retryAttempt = 0
            send([.hello(version: phoneKeysProtocolVersion, device: UIDevice.current.name)])
            startHeartbeat()
            onConnected?()
        case let .waiting(error), let .failed(error):
            log.error("connection problem: \(error.localizedDescription, privacy: .public)")
            disconnect()
            if case .tls = error {
                status = .rejected(macName)
                scheduleRetry(after: .seconds(5))   // maybe the Mac is mid re-pair; don't spam
            } else {
                connectionLost()
            }
        default:
            break
        }
    }

    /// Reads messages from the Mac (pongs) and detects when it closes the stream.
    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak conn] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                if let data, !data.isEmpty {
                    for case let .message(m) in self.decoder.append(data) where m == .pong {
                        self.pongReceived()
                    }
                }
                if isComplete || error != nil {
                    log.notice("Mac closed the connection")
                    self.disconnect()
                    self.connectionLost()
                } else {
                    self.receive(on: conn)
                }
            }
        }
    }

    // MARK: - Heartbeat

    private func startHeartbeat() {
        lastPong = .now
        pingSentAt = nil
        latency = nil
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected else { return }
                if ContinuousClock.now - self.lastPong > Self.pongLimit {
                    log.notice("no pong for \(Self.pongLimit, privacy: .public); connection is dead")
                    self.reconnectNow()
                    return
                }
                self.sendPing()
                try? await Task.sleep(for: Self.pingInterval)
            }
        }
    }

    private func sendPing() {
        if pingSentAt == nil { pingSentAt = .now }   // measure from the oldest unanswered ping
        send([.ping])
    }

    private func pongReceived() {
        lastPong = .now
        if let sent = pingSentAt { latency = .now - sent }
        pingSentAt = nil
    }

    // MARK: - Reconnect

    private func connectionLost() {
        if let name = pairing?.macName { status = .lost(name) }
        let delay = Self.backoff[min(retryAttempt, Self.backoff.count - 1)]
        retryAttempt += 1
        scheduleRetry(after: delay)
    }

    private func reconnectNow() {
        disconnect()
        if let name = pairing?.macName { status = .lost(name) }
        retryAttempt = 0
        connectIfPossible()
    }

    private func disconnect() {
        handshakeTimeout?.cancel()
        heartbeat?.cancel()
        latency = nil
        connection?.cancel()
        connection = nil
    }

    private func scheduleRetry(after delay: Duration) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.connectIfPossible()
        }
    }
}
