import AppKit
import ApplicationServices

/// The Accessibility permission lets the app post keyboard events to other apps.
enum Accessibility {
    static var isGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt (only the first time) and opens the settings pane.
    static func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
