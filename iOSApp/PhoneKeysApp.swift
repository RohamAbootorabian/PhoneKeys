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
    @State private var link = MacLink()
    @State private var clearToken = 0
    @State private var resyncToken = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            StatusBar(link: link) { clearToken += 1 }
            Divider()
            MirrorTextView(
                onMessages: { link.send($0) },
                clearToken: clearToken,
                resyncToken: resyncToken
            )
        }
        .onAppear {
            // After (re)connecting we don't know the Mac's state, so start from an empty buffer.
            link.onConnected = { resyncToken += 1 }
            link.start()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { link.ensureConnected() }
        }
    }
}

struct StatusBar: View {
    let link: MacLink
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)

            Menu {
                if link.macs.isEmpty {
                    Text("No Macs found")
                }
                ForEach(link.macs, id: \.self) { name in
                    Button {
                        link.select(name)
                    } label: {
                        if name == link.selectedMac {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(name)
                        }
                    }
                }
            } label: {
                Text(title)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
            }

            Spacer()

            Button(action: onClear) {
                Label("Clear", systemImage: "eraser")
                    .labelStyle(.iconOnly)
            }
            .accessibilityHint("Clears the text on the phone only. The Mac keeps its text.")
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var title: String {
        switch link.status {
        case .searching: "Searching for your Mac…"
        case let .connecting(name): "Connecting to \(name)…"
        case let .connected(name): name
        case let .failed(reason): reason
        }
    }

    private var color: Color {
        switch link.status {
        case .connected: .green
        case .connecting, .searching: .orange
        case .failed: .red
        }
    }
}
