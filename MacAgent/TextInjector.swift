import Carbon.HIToolbox
import CoreGraphics
import PhoneKeysShared

/// Posts keyboard events to the system as if typed on the Mac's own keyboard.
/// Requires the Accessibility permission.
@MainActor
final class TextInjector {
    var planner = KeystrokePlanner()
    private let source = CGEventSource(stateID: .hidSystemState)

    func apply(_ message: Message) {
        for stroke in planner.plan(message) { post(stroke) }
    }

    func type(_ text: String) {
        for stroke in planner.plan(text: text) { post(stroke) }
    }

    func post(_ stroke: Keystroke) {
        switch stroke {
        case let .text(s):
            postUnicode(s)
        case let .key(key, mods):
            guard let code = Self.keyCodes[key] else { return }
            postKey(code, flags: Self.flags(for: mods))
        }
    }

    // MARK: - Low level

    /// Unicode text is attached to a key event for virtual key 0. The text is used
    /// as-is, so it works for Persian/emoji no matter which input source is active.
    private func postUnicode(_ s: String) {
        let units = Array(s.utf16)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown) else { continue }
            event.flags = []   // don't let held modifiers turn text into shortcuts
            units.withUnsafeBufferPointer { buf in
                event.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
            }
            event.post(tap: .cghidEventTap)
        }
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags) {
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: keyDown) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    private static func flags(for mods: [Modifier]) -> CGEventFlags {
        var f: CGEventFlags = []
        for m in mods {
            switch m {
            case .cmd: f.insert(.maskCommand)
            case .shift: f.insert(.maskShift)
            case .option: f.insert(.maskAlternate)
            case .control: f.insert(.maskControl)
            }
        }
        return f
    }

    /// Virtual key codes (US ANSI positions). Shortcuts like ⌘C use these codes,
    /// which macOS maps correctly even when a Persian input source is active.
    private static let keyCodes: [Key: CGKeyCode] = {
        var map: [Key: CGKeyCode] = [
            .enter: CGKeyCode(kVK_Return),
            .tab: CGKeyCode(kVK_Tab),
            .escape: CGKeyCode(kVK_Escape),
            .backspace: CGKeyCode(kVK_Delete),
            .left: CGKeyCode(kVK_LeftArrow),
            .right: CGKeyCode(kVK_RightArrow),
            .up: CGKeyCode(kVK_UpArrow),
            .down: CGKeyCode(kVK_DownArrow),
        ]
        let letters: [(String, Int)] = [
            ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D),
            ("e", kVK_ANSI_E), ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H),
            ("i", kVK_ANSI_I), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K), ("l", kVK_ANSI_L),
            ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P),
            ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T),
            ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X),
            ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z),
        ]
        for (name, code) in letters { map[Key(rawValue: name)] = CGKeyCode(code) }
        return map
    }()
}
