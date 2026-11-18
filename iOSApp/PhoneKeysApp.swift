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
    @State private var pairing: PairingPayload? = PairingStorage.load()
    @State private var link = MacLink()
    @State private var clearToken = 0
    @State private var resyncToken = 0
    @State private var sendToken = 0
    @State private var newlineToken = 0
    @AppStorage("typingMode") private var mode: TypingMode = .general
    @State private var saveError: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if pairing != nil {
                VStack(spacing: 0) {
                    StatusBar(link: link, onClear: { clearToken += 1 }, onUnpair: unpair)
                    ModePicker(mode: $mode)
                    Divider()
                    if !link.isConnected {
                        Label("Not connected: typing isn't sent to the Mac", systemImage: "wifi.slash")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(.red)
                    }
                    MirrorTextView(
                        onMessages: { link.send($0) },
                        mode: mode,
                        clearToken: clearToken,
                        resyncToken: resyncToken,
                        sendToken: sendToken,
                        newlineToken: newlineToken
                    )
                    ModeActionBar(
                        mode: mode,
                        isConnected: link.isConnected,
                        onSend: { sendToken += 1 },
                        onNewline: { newlineToken += 1 }
                    )
                }
            } else {
                PairingView(onPaired: pair)
            }
        }
        .alert("Couldn't save pairing", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
        .onAppear {
            // After (re)connecting we don't know the Mac's state, so start from an empty buffer.
            link.onConnected = { resyncToken += 1 }
            if let pairing { link.start(pairing: pairing) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: link.enterForeground()
            case .background: link.enterBackground()
            default: break
            }
        }
    }

    private func pair(_ payload: PairingPayload) {
        guard pairing == nil else { return }       // the scanner may report the code repeatedly
        do {
            try PairingStorage.save(payload)
        } catch {
            saveError = String(describing: error)
            return
        }
        pairing = payload
        link.start(pairing: payload)
    }

    private func unpair() {
        link.stop()
        PairingStorage.clear()
        pairing = nil
    }
}

struct StatusBar: View {
    let link: MacLink
    let onClear: () -> Void
    let onUnpair: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)

            Menu {
                Button("Unpair this iPhone", systemImage: "link.badge.plus", role: .destructive, action: onUnpair)
            } label: {
                Text(title)
                    .font(.subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
            }

            Spacer()

            switch link.status {
            case .rejected:
                Button("Pair again", action: onUnpair)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            case .unreachable:
                Button("Pair again", action: onUnpair)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            default:
                EmptyView()
            }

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
        case .idle: "Not connected"
        case let .searching(name): "Looking for \(name)…"
        case let .connecting(name): "Connecting to \(name)…"
        case let .connected(name):
            if let ms = latencyMilliseconds { "🔒 \(name) · \(ms) ms" } else { "🔒 \(name)" }
        case let .lost(name): "Lost connection to \(name). Retrying…"
        case let .rejected(name): "\(name) didn't accept this iPhone. If you paired again on the Mac, tap Pair again."
        case let .unreachable(name): "Can't reach \(name). Is it awake? Retrying…"
        case let .failed(reason): reason
        }
    }

    private var latencyMilliseconds: Int? {
        guard let l = link.latency else { return nil }
        return Int((Double(l.components.attoseconds) / 1e15).rounded()) + Int(l.components.seconds) * 1000
    }

    private var color: Color {
        switch link.status {
        case .connected: (latencyMilliseconds ?? 0) > 100 ? .yellow : .green
        case .connecting, .searching, .lost, .idle, .unreachable: .orange
        case .rejected, .failed: .red
        }
    }
}

/// Chooses how the app behaves for the Mac app you're typing into.
struct ModePicker: View {
    @Binding var mode: TypingMode

    var body: some View {
        Picker("Mode", selection: $mode) {
            ForEach(TypingMode.allCases) { m in
                Text(m.title).tag(m)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .accessibilityHint(mode.hint)
    }
}

/// Mode-specific buttons that sit just above the keyboard.
struct ModeActionBar: View {
    let mode: TypingMode
    let isConnected: Bool
    let onSend: () -> Void
    let onNewline: () -> Void

    var body: some View {
        if mode.hasSendButton || mode.hasNewlineButton {
            HStack {
                if mode.hasNewlineButton {
                    Button("New line", systemImage: "return", action: onNewline)
                        .buttonStyle(.bordered)
                }
                Spacer()
                Text(mode.hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if mode.hasSendButton {
                    Button("Send", systemImage: "paperplane.fill", action: onSend)
                        .buttonStyle(.borderedProminent)
                        .disabled(!isConnected)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}

extension TypingMode {
    var title: String {
        switch self {
        case .general: "General"
        case .messenger: "Messenger"
        case .chatbot: "Chatbot"
        case .search: "Search"
        }
    }

    var hint: String {
        switch self {
        case .general: "Return = new line"
        case .messenger: "Return = send"
        case .chatbot: "Return = new line"
        case .search: "Return = search"
        }
    }
}
