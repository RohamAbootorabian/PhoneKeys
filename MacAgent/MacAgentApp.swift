import SwiftUI
import PhoneKeysShared

@main
struct MacAgentApp: App {
    @State private var state = AgentState()

    var body: some Scene {
        MenuBarExtra("PhoneKeys", systemImage: state.accessibilityGranted ? "keyboard" : "keyboard.badge.exclamationmark") {
            AgentMenu(state: state)
        }
    }
}

@MainActor
@Observable
final class AgentState {
    var accessibilityGranted = Accessibility.isGranted
    var countdown: Int?
    let injector = TextInjector()

    init() {
        // AXIsProcessTrusted is not observable, so poll it.
        Task { [weak self] in
            while let self {
                self.accessibilityGranted = Accessibility.isGranted
                try? await Task.sleep(for: .seconds(2))
            }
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
}

struct AgentMenu: View {
    let state: AgentState

    var body: some View {
        Text("PhoneKeys — not connected")
        Text("Protocol v\(phoneKeysProtocolVersion)").foregroundStyle(.secondary)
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
