import Foundation
import Network
import OSLog
import PhoneKeysShared
import UIKit

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.ios", category: "link")

/// Finds Macs via Bonjour and keeps a TCP connection to the chosen one.
/// All Network callbacks run on the main queue.
@MainActor
@Observable
final class MacLink {
    enum Status: Equatable {
        case searching
        case connecting(String)
        case connected(String)
        case failed(String)
    }

    private(set) var status: Status = .searching
    private(set) var macs: [String] = []            // Bonjour service names, sorted
    private(set) var selectedMac: String? {
        didSet { UserDefaults.standard.set(selectedMac, forKey: "selectedMac") }
    }

    /// Called whenever a fresh connection becomes ready (the Mac's state is unknown).
    var onConnected: (() -> Void)?

    private var browser: NWBrowser?
    private var endpoints: [String: NWEndpoint] = [:]
    private var connection: NWConnection?
    private var retryTask: Task<Void, Never>?

    init() {
        selectedMac = UserDefaults.standard.string(forKey: "selectedMac")
    }

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    // MARK: - Public

    func start() {
        startBrowsing()
        connectIfPossible()
    }

    func select(_ name: String) {
        guard name != selectedMac || !isConnected else { return }
        selectedMac = name
        disconnect()
        connectIfPossible()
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
        if browser == nil { startBrowsing() }
        if connection == nil { connectIfPossible() }
    }

    // MARK: - Browsing

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        return params
    }

    private func startBrowsing() {
        let browser = NWBrowser(for: .bonjour(type: phoneKeysServiceType, domain: nil), using: Self.parameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.resultsChanged(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case let .failed(error) = state {
                    log.error("browser failed: \(error.localizedDescription, privacy: .public)")
                    self.browser?.cancel()
                    self.browser = nil
                    self.status = .failed("Can't search the network. Allow Local Network for PhoneKeys in Settings.")
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func resultsChanged(_ results: Set<NWBrowser.Result>) {
        endpoints = [:]
        for result in results {
            if case let .service(name, _, _, _) = result.endpoint {
                endpoints[name] = result.endpoint
            }
        }
        macs = endpoints.keys.sorted()

        // Auto-select: keep the saved Mac if it's around; otherwise pick the
        // only Mac found (or the first one if nothing was ever selected).
        let savedIsAvailable = selectedMac.map(macs.contains) ?? false
        if !savedIsAvailable, let first = macs.first, selectedMac == nil || macs.count == 1 {
            selectedMac = first
        }
        connectIfPossible()
    }

    // MARK: - Connection

    private func connectIfPossible() {
        guard connection == nil else { return }
        guard let name = selectedMac, let endpoint = endpoints[name] else {
            if browser != nil { status = .searching }
            return
        }
        retryTask?.cancel()
        status = .connecting(name)
        log.notice("connecting to \(name, privacy: .public)")

        let conn = NWConnection(to: endpoint, using: Self.parameters())
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            MainActor.assumeIsolated {
                guard let self, let conn, conn === self.connection else { return }
                self.connectionStateChanged(state, name: name)
            }
        }
        connection = conn
        conn.start(queue: .main)
        watchForClose(conn)
    }

    private func connectionStateChanged(_ state: NWConnection.State, name: String) {
        switch state {
        case .ready:
            log.notice("connected to \(name, privacy: .public)")
            status = .connected(name)
            send([.hello(version: phoneKeysProtocolVersion, device: UIDevice.current.name)])
            onConnected?()
        case let .waiting(error), let .failed(error):
            log.error("connection problem: \(error.localizedDescription, privacy: .public)")
            disconnect()
            status = .failed("Lost connection to \(name). Retrying…")
            scheduleRetry()
        case .cancelled:
            break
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
                    self.status = .failed("Mac closed the connection. Retrying…")
                    self.scheduleRetry()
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

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.connectIfPossible()
        }
    }
}
