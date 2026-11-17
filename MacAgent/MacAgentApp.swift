import OSLog
import SwiftUI
import PhoneKeysShared

private let log = Logger(subsystem: "com.rohamabootorabian.phonekeys.mac", category: "pairing")

@main
struct MacAgentApp: App {
    @State private var state = AgentState()

    var body: some Scene {
        MenuBarExtra("PhoneKeys", systemImage: state.menuBarSymbol) {
            AgentMenu(state: state)
        }
        Window("Pair iPhone", id: "pair") {
            PairingWindow(state: state)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

@MainActor
@Observable
final class AgentState {
    var accessibilityGranted = Accessibility.isGranted
    var countdown: Int?
    /// QR code shown while pairing; holds the secret, cleared after pairing.
    private(set) var pairingQR: NSImage?
    private(set) var isPaired = false

    let injector = TextInjector()
    let server = AgentServer()
    private let keyStore = PairingKeyStore()

    init() {
        server.onMessage = { [injector] message in injector.apply(message) }

        if let key = Self.debugTestKey() {
            // DEBUG only: in-memory key for automated tests; the Keychain is untouched.
            log.notice("using test key from launch arguments (DEBUG)")
            isPaired = true
            server.start(psk: key)
        } else if let key = keyStore.load(), key.count == PairingPayload.keyLength {
            isPaired = true
            server.start(psk: key)
        }

        // After sleep: the listener normally survives, so only re-open it if it
        // died. (Restarting a healthy one raced the old socket for the port.)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPaired else { return }
                log.notice("woke from sleep; checking server")
                self.server.ensureListening()
            }
        }

        // AXIsProcessTrusted is not observable, so poll it.
        Task { [weak self] in
            while let self {
                self.accessibilityGranted = Accessibility.isGranted
                if self.pairingQR != nil, case .connected = self.server.status {
                    self.pairingQR = nil      // phone connected with the new key: hide the secret
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    // MARK: - Pairing

    /// Creates a new key (unpairing any previous phone), starts the server with
    /// it, and shows the QR code.
    func startPairing() {
        let macName = Host.current().localizedName ?? "Mac"
        guard let payload = PairingPayload.generate(macName: macName) else {
            log.error("could not generate a key")
            return
        }
        do {
            try keyStore.save(payload.key)
        } catch {
            log.error("keychain save failed: \(String(describing: error), privacy: .public)")
            return
        }
        isPaired = true
        pairingQR = PairingWindow.qrImage(for: payload.url.absoluteString)
        server.start(psk: payload.key)
    }

    func pairingWindowClosed() {
        pairingQR = nil
    }

    func forgetPhone() {
        keyStore.delete()
        isPaired = false
        pairingQR = nil
        server.unpair()
    }

    // MARK: - UI helpers

    var menuBarSymbol: String {
        if !accessibilityGranted || !isPaired { return "exclamationmark.triangle" }
        if case .connected = server.status { return "keyboard.fill" }
        return "keyboard"
    }

    var statusText: String {
        switch server.status {
        case .unpaired: "No iPhone paired"
        case .stopped: "Server stopped"
        case .listening: "Waiting for iPhone… (encrypted)"
        case let .connected(device): "Connected: \(device) 🔒"
        case let .failed(reason): "Error: \(reason)"
        }
    }

    /// Waits 3 s so you can click into a text field, then runs the test.
    func runTest(_ test: InjectionTest) {
        Task {
            for n in stride(from: 3, through: 1, by: -1) {
                countdown = n
                try? await Task.sleep(for: .seconds(1))
            }
            countdown = nil
            await test.run(on: injector)
        }
    }

    private static func debugTestKey() -> Data? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--test-psk"), i + 1 < args.count,
           let key = PairingPayload.data(base64URL: args[i + 1]), key.count == PairingPayload.keyLength {
            return key
        }
        #endif
        return nil
    }
}

struct AgentMenu: View {
    let state: AgentState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(state.statusText)
        Text("Protocol v\(phoneKeysProtocolVersion)").foregroundStyle(.secondary)
        Divider()

        Button(state.isPaired ? "Pair a New iPhone…" : "Pair iPhone…") {
            state.startPairing()
            openWindow(id: "pair")
            NSApp.activate()
        }
        if state.isPaired {
            switch state.server.status {
            case .stopped, .failed:
                Button("Start Server") { state.server.resume() }
            case .listening, .connected:
                Button("Stop Server") { state.server.stop() }
            case .unpaired:
                EmptyView()
            }
            Button("Forget iPhone") { state.forgetPhone() }
        }
        Divider()

        if state.accessibilityGranted {
            Text("✓ Accessibility granted")
        } else {
            Button("Grant Accessibility…") { Accessibility.requestAccess() }
        }

        Divider()
        Menu("Typing tests (3 s delay)") {
            ForEach(InjectionTest.allCases) { test in
                Button(test.title) { state.runTest(test) }
            }
        }
        .disabled(!state.accessibilityGranted)
        if let n = state.countdown {
            Text("Typing in \(n)…")
        }

        Divider()
        Button("Quit PhoneKeys") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
