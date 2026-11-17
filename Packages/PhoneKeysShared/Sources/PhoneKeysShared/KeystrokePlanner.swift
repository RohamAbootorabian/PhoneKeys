/// One low-level action the Mac agent performs.
public enum Keystroke: Equatable, Sendable {
    /// Type this text as a single Unicode keyboard event. Never contains newlines or tabs.
    case text(String)
    /// Press (and release) a key, optionally with modifiers.
    case key(Key, mods: [Modifier])
}

/// Turns protocol messages into keystrokes. Pure logic, no platform APIs.
public struct KeystrokePlanner: Sendable {
    /// Max UTF-16 code units per `.text` keystroke.
    /// `CGEventKeyboardSetUnicodeString` accepts about 20; use 1 to send one
    /// character per event (most compatible, slightly more events).
    public var maxChunkUTF16: Int

    public init(maxChunkUTF16: Int = 20) {
        self.maxChunkUTF16 = max(1, maxChunkUTF16)
    }

    public func plan(_ message: Message) -> [Keystroke] {
        switch message {
        case let .edit(delete, insert):
            return Array(repeating: .key(.backspace, mods: []), count: max(0, delete))
                + plan(text: insert)
        case let .key(key, mods):
            return [.key(key, mods: mods)]
        case let .caret(dx):
            return Array(repeating: .key(dx < 0 ? .left : .right, mods: []), count: abs(dx))
        case .hello, .ping, .pong:
            return []
        }
    }

    /// Splits text into chunks. Newlines become Enter and tabs become Tab, because
    /// many apps ignore them when they arrive as Unicode text.
    /// Chunks never split a Character (grapheme cluster), so emoji and
    /// Persian letters with diacritics stay intact.
    public func plan(text: String) -> [Keystroke] {
        var out: [Keystroke] = []
        var chunk = ""
        var chunkUnits = 0

        func flush() {
            if !chunk.isEmpty { out.append(.text(chunk)) }
            chunk = ""
            chunkUnits = 0
        }

        for ch in text {
            if ch.isNewline {
                flush()
                out.append(.key(.enter, mods: []))
            } else if ch == "\t" {
                flush()
                out.append(.key(.tab, mods: []))
            } else {
                let units = ch.utf16.count
                if chunkUnits > 0 && chunkUnits + units > maxChunkUTF16 { flush() }
                chunk.append(ch)
                chunkUnits += units
            }
        }
        flush()
        return out
    }
}
