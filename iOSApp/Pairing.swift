import Foundation
import PhoneKeysShared
import SwiftUI
import VisionKit

/// Persists the pairing: the key in the Keychain, the Mac name in UserDefaults.
@MainActor
enum PairingStorage {
    private static let keyStore = PairingKeyStore()
    private static let macNameKey = "pairedMacName"

    static func load() -> PairingPayload? {
        if let test = debugTestPairing() { return test }
        guard let key = keyStore.load(),
              let name = UserDefaults.standard.string(forKey: macNameKey) else { return nil }
        return PairingPayload(key: key, macName: name)
    }

    static func save(_ pairing: PairingPayload) throws {
        try keyStore.save(pairing.key)
        UserDefaults.standard.set(pairing.macName, forKey: macNameKey)
    }

    static func clear() {
        keyStore.delete()
        UserDefaults.standard.removeObject(forKey: macNameKey)
    }

    /// DEBUG only: `--test-psk <base64url> --test-mac <name>` for automated Simulator tests.
    private static func debugTestPairing() -> PairingPayload? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--test-psk"), i + 1 < args.count,
              let j = args.firstIndex(of: "--test-mac"), j + 1 < args.count,
              let key = PairingPayload.data(base64URL: args[i + 1]) else { return nil }
        return PairingPayload(key: key, macName: args[j + 1])
        #else
        return nil
        #endif
    }
}

/// First-run screen: scan the QR code shown on the Mac.
struct PairingView: View {
    let onPaired: (PairingPayload) -> Void
    @State private var error: String?

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 44))
                Text("Pair with your Mac")
                    .font(.title2.bold())
                Text("On your Mac, click the PhoneKeys menu bar icon → **Pair iPhone…**, then scan the code.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            if DataScannerViewController.isSupported {
                QRScanner { string in
                    guard let payload = PairingPayload(string: string) else {
                        error = "That's not a PhoneKeys pairing code."
                        return
                    }
                    onPaired(payload)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal)
                .frame(maxHeight: 420)

                if !DataScannerViewController.isAvailable {
                    Text("Camera access is off. Enable it in Settings → PhoneKeys → Camera.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            } else {
                Text("This device can't scan QR codes.")
                    .foregroundStyle(.red)
            }

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Spacer()
        }
        .padding(.top, 40)
    }
}

/// Camera QR scanner (VisionKit). Calls `onCode` for each QR code it sees.
struct QRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case let .barcode(code) = item, let value = code.payloadStringValue {
                    onCode(value)
                }
            }
        }
    }
}
