import SwiftUI
import PhoneKeysShared

@main
struct PhoneKeysApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "keyboard")
                .font(.system(size: 48))
            Text("PhoneKeys")
                .font(.title.bold())
            Text("Not connected · protocol v\(phoneKeysProtocolVersion)")
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
