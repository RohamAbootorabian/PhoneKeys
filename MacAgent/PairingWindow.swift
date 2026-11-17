import AppKit
import CoreImage.CIFilterBuiltins
import PhoneKeysShared
import SwiftUI

/// Shows the pairing QR code. The code contains the secret key, so the window
/// clears it as soon as the phone connects or the window closes.
struct PairingWindow: View {
    let state: AgentState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            if case let .connected(device) = state.server.status, state.pairingQR == nil {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.green)
                Text("Paired with \(device)")
                    .font(.title2.bold())
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            } else if let qr = state.pairingQR {
                Text("Pair your iPhone")
                    .font(.title2.bold())
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 260, height: 260)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                Text("Open PhoneKeys on your iPhone and scan this code.")
                    .foregroundStyle(.secondary)
                Text("This code is a secret key. Don't share or screenshot it.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                Button("Cancel") { dismiss() }
            } else {
                Text("No pairing in progress.")
                Button("Close") { dismiss() }
            }
        }
        .padding(28)
        .frame(width: 380)
        .onDisappear { state.pairingWindowClosed() }
    }

    static func qrImage(for string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
