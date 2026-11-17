import SwiftUI
import PhoneKeysShared

@main
struct MacAgentApp: App {
    var body: some Scene {
        MenuBarExtra("PhoneKeys", systemImage: "keyboard") {
            Text("PhoneKeys — not connected")
            Text("Protocol v\(phoneKeysProtocolVersion)")
                .foregroundStyle(.secondary)
            Divider()
            Button("Quit PhoneKeys") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
