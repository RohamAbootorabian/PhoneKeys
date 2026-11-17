import Foundation

/// Keeps the Mac in sync with the phone's text box.
///
/// It remembers what text the Mac has received (since the last `reset`) and
/// where the Mac's caret is, both measured in Characters (grapheme clusters),
/// because that's what one Backspace or one arrow key moves over.
///
/// When the phone's text changes, it computes the smallest edit (common
/// prefix/suffix diff) and returns messages: move the caret to the end of the
/// changed region, delete the old characters, insert the new ones.
public struct TextMirror: Sendable, Equatable {
    /// Text the Mac currently has (as far as we know).
    public private(set) var text: String = ""
    /// Mac caret position, in Characters.
    public private(set) var caret: Int = 0

    public init() {}

    /// Forget the buffer (e.g. the phone's text box was cleared). The Mac keeps its text.
    public mutating func reset() {
        text = ""
        caret = 0
    }

    /// The phone's text became `newText`.
    ///
    /// - Parameter hint: UTF-16 range in the *previous* text that the text view
    ///   reported as replaced. Used only to pick the right spot when the diff is
    ///   ambiguous (e.g. typing "a" inside "aa").
    public mutating func update(to newText: String, hint: NSRange? = nil) -> [Message] {
        guard newText != text else { return [] }
        let old = Array(text)
        let new = Array(newText)

        var prefix = commonPrefixLength(old, new)
        if let hint {
            let hintEnd = Self.characterIndex(utf16Offset: hint.location + hint.length, in: text, roundUp: true)
            prefix = min(prefix, hintEnd)
        }
        var suffix = commonSuffixLength(old, new, limit: min(old.count, new.count) - prefix)
        if let hint {
            let hintStart = Self.characterIndex(utf16Offset: hint.location, in: text, roundUp: false)
            suffix = min(suffix, max(0, old.count - max(hintStart, prefix)))
        }

        let deleteCount = old.count - prefix - suffix
        let insert = String(new[prefix ..< new.count - suffix])
        let editEnd = old.count - suffix

        var messages: [Message] = []
        if editEnd != caret { messages.append(.caret(dx: editEnd - caret)) }
        messages.append(.edit(delete: deleteCount, insert: insert))

        text = newText
        caret = prefix + insert.count
        return messages
    }

    /// The phone's caret moved (no selection). Ignored while `currentText`
    /// differs from what the Mac has, because an edit is still pending.
    public mutating func moveCaret(toUTF16 offset: Int, in currentText: String) -> [Message] {
        guard currentText == text else { return [] }
        let target = Self.characterIndex(utf16Offset: offset, in: text, roundUp: false)
        let dx = target - caret
        guard dx != 0 else { return [] }
        caret = target
        return [.caret(dx: dx)]
    }

    // MARK: - Helpers

    /// Converts a UTF-16 offset to a Character index. Offsets inside a
    /// Character round down (or up when `roundUp`).
    static func characterIndex(utf16Offset: Int, in string: String, roundUp: Bool) -> Int {
        var units = 0
        var index = 0
        for ch in string {
            if units >= utf16Offset { return index }
            let next = units + ch.utf16.count
            if next > utf16Offset { return roundUp ? index + 1 : index }
            units = next
            index += 1
        }
        return index
    }

    private func commonPrefixLength(_ a: [Character], _ b: [Character]) -> Int {
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        return i
    }

    private func commonSuffixLength(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        var i = 0
        while i < limit, a[a.count - 1 - i] == b[b.count - 1 - i] { i += 1 }
        return i
    }
}
