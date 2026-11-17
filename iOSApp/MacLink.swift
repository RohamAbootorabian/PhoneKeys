import Foundation
import Network
import OSLog
import PhoneKeysShared
import UIKit

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.ios", category: "link")

/// Finds the paired Mac via Bonjour and keeps an encrypted (TLS-PSK) connection to it.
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
        case failed(String)
    }

    private(set) var status: Status = .idle

    /// Called whenever a fresh connection becomes ready (the Mac's state is unknown).
    var onConnected: (() -> Void)?

    private var pairing: PairingPayload?
    private var browser: NWBrowser?
    private var endpoint: NWEndpoint?
    private var connection: NWConnection?
    private var retryTask: Task<Void, Never>?
    private var handshakeTimeout: Task<Void, Never>?

    /// If the Mac is visible but the TLS handshake doesn't finish in this time,
    /// the Mac almost certainly has a different key. (On a key mismatch Network
    /// quietly retries other addresses instead of failing, so we can't rely on
    /// a `.tls` error alone.)
    private static let handshakeLimit: Duration = .seconds(5)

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
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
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

    /// Call when the app comes back to the foreground.
    func ensureConnected() {
        guard pairing != nil else { return }
        if browser == nil { startBrowsing() }
        if connection == nil { connectIfPossible() }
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
        connectIfPossible()
    }

    // MARK: - Connection

    private func connectIfPossible() {
        guard connection == nil, let pairing else { return }
        guard let endpoint else {
            if case .rejected = status {} else { status = .searching(pairing.macName) }
            return
        }
        retryTask?.cancel()
        if case .rejected = status {} else { status = .connecting(pairing.macName) }
        log.notice("connecting to \(pairing.macName, privacy: .public)")

        let conn = NWConnection(to: endpoint, using: SecureTransport.parameters(psk: pairing.key))
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                self.connectionStateChanged(state, macName: pairing.macName)
            }
        }
        connection = conn
        conn.start(queue: .main)
        watchForClose(conn)

        handshakeTimeout?.cancel()
        handshakeTimeout = Task { [weak self, weak conn] in
            try? await Task.sleep(for: Self.handshakeLimit)
            guard !Task.isCancelled, let self, let conn, conn === self.connection, !self.isConnected else { return }
            log.error("handshake timed out (key mismatch?)")
            self.disconnect()
            self.status = .rejected(pairing.macName)
            self.scheduleRetry(after: .seconds(5))
        }
    }

    private func connectionStateChanged(_ state: NWConnection.State, macName: String) {
        switch state {
        case .ready:
            handshakeTimeout?.cancel()
            log.notice("connected (TLS-PSK) to \(macName, privacy: .public)")
            status = .connected(macName)
            send([.hello(version: phoneKeysProtocolVersion, device: UIDevice.current.name)])
            onConnected?()
        case let .waiting(error), let .failed(error):
            log.error("connection problem: \(error.localizedDescription, privacy: .public)")
            disconnect()
            if case .tls = error {
                status = .rejected(macName)
                scheduleRetry(after: .seconds(5))   // maybe the Mac is mid re-pair; don't spam
            } else {
                status = .lost(macName)
                scheduleRetry(after: .seconds(1))
            }
        default:
            break
        }
    }

    /// The Mac closes the connection by ending the stream; detect that.
    private func watchForClose(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self, weak conn] _, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                if isComplete || error != nil {
                    self.disconnect()
                    if let name = self.pairing?.macName { self.status = .lost(name) }
                    self.scheduleRetry(after: .seconds(1))
                } else {
                    self.watchForClose(conn)
                }
            }
        }
    }

    private func disconnect() {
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
