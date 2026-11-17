import Foundation
import Testing
@testable import PhoneKeysShared

/// Simulates a Mac text field: applies messages exactly like the agent would.
private struct FakeMacField {
    var chars: [Character] = []
    var caret = 0

    mutating func apply(_ messages: [Message]) {
        for m in messages {
            switch m {
            case let .caret(dx):
                caret = max(0, min(chars.count, caret + dx))
            case let .edit(delete, insert):
                for _ in 0..<delete where caret > 0 {
                    chars.remove(at: caret - 1)
                    caret -= 1
                }
                chars.insert(contentsOf: Array(insert), at: caret)
                caret += insert.count
            default:
                break
            }
        }
    }

    var text: String { String(chars) }
}

@Suite struct TextMirrorTests {
    @Test func typingAppendsCharacters() {
        var m = TextMirror()
        #expect(m.update(to: "h") == [.edit(delete: 0, insert: "h")])
        #expect(m.update(to: "hi") == [.edit(delete: 0, insert: "i")])
        #expect(m.caret == 2)
    }

    @Test func backspaceDeletesOne() {
        var m = TextMirror()
        _ = m.update(to: "سلام")
        #expect(m.update(to: "سلا") == [.edit(delete: 1, insert: "")])
    }

    @Test func autocorrectSendsMinimalEdit() {
        var m = TextMirror()
        _ = m.update(to: "helo")
        // "helo" → "hello ": insert "l" before the final "o", then add a space.
        var mac = FakeMacField()
        mac.apply([.edit(delete: 0, insert: "helo")])
        mac.apply(m.update(to: "hello ", hint: NSRange(location: 0, length: 4)))
        #expect(mac.text == "hello ")
        #expect(mac.caret == m.caret)
    }

    @Test func emojiDeletedAsOneCharacter() {
        var m = TextMirror()
        _ = m.update(to: "hi 👋")
        // UITextView reports a 2-unit UTF-16 range for the emoji.
        #expect(m.update(to: "hi ", hint: NSRange(location: 3, length: 2)) == [.edit(delete: 1, insert: "")])
    }

    @Test func ambiguousInsertUsesHint() {
        var m = TextMirror()
        _ = m.update(to: "aa")
        _ = m.moveCaret(toUTF16: 1, in: "aa")
        // Typing "a" between the two a's: without the hint the diff would put it at the end.
        #expect(m.update(to: "aaa", hint: NSRange(location: 1, length: 0)) == [.edit(delete: 0, insert: "a")])
        #expect(m.caret == 2)
    }

    @Test func caretMoveSendsArrows() {
        var m = TextMirror()
        _ = m.update(to: "hello")
        #expect(m.moveCaret(toUTF16: 2, in: "hello") == [.caret(dx: -3)])
        #expect(m.moveCaret(toUTF16: 2, in: "hello").isEmpty)
        #expect(m.moveCaret(toUTF16: 5, in: "hello") == [.caret(dx: 3)])
    }

    @Test func caretMoveIgnoredWhileEditPending() {
        var m = TextMirror()
        _ = m.update(to: "hello")
        #expect(m.moveCaret(toUTF16: 6, in: "hello!").isEmpty)
    }

    @Test func editInTheMiddleMovesCaretFirst() {
        var m = TextMirror()
        var mac = FakeMacField()
        mac.apply(m.update(to: "hello world"))
        mac.apply(m.moveCaret(toUTF16: 5, in: "hello world"))
        mac.apply(m.update(to: "hello, world", hint: NSRange(location: 5, length: 0)))
        #expect(mac.text == "hello, world")
        #expect(mac.caret == 6)
    }

    @Test func replacingSelection() {
        var m = TextMirror()
        var mac = FakeMacField()
        mac.apply(m.update(to: "hello world"))
        // User selects "world" (caret stays at end on the Mac) and types "there".
        mac.apply(m.update(to: "hello there", hint: NSRange(location: 6, length: 5)))
        #expect(mac.text == "hello there")
    }

    @Test func zwnjEdits() {
        var m = TextMirror()
        var mac = FakeMacField()
        mac.apply(m.update(to: "می"))
        mac.apply(m.update(to: "می\u{200C}"))
        mac.apply(m.update(to: "می\u{200C}خواهم"))
        #expect(mac.text == "می\u{200C}خواهم")
    }

    @Test func resetForgetsBuffer() {
        var m = TextMirror()
        _ = m.update(to: "abc")
        m.reset()
        #expect(m.update(to: "x") == [.edit(delete: 0, insert: "x")])
    }

    @Test func characterIndexRounding() {
        let s = "a👋b"        // UTF-16: a(1) 👋(2) b(1)
        #expect(TextMirror.characterIndex(utf16Offset: 0, in: s, roundUp: false) == 0)
        #expect(TextMirror.characterIndex(utf16Offset: 1, in: s, roundUp: false) == 1)
        #expect(TextMirror.characterIndex(utf16Offset: 2, in: s, roundUp: false) == 1)
        #expect(TextMirror.characterIndex(utf16Offset: 2, in: s, roundUp: true) == 2)
        #expect(TextMirror.characterIndex(utf16Offset: 3, in: s, roundUp: false) == 2)
        #expect(TextMirror.characterIndex(utf16Offset: 4, in: s, roundUp: false) == 3)
    }

    /// Random edits: the fake Mac field must always end up equal to the phone text.
    @Test func randomEditsStayInSync() {
        var rng = SystemRandomNumberGenerator()
        let alphabet: [Character] = ["a", "b", "س", "ل", "ا", "م", " ", "👋", "\u{200C}", "\n"]
        for _ in 0..<200 {
            var m = TextMirror()
            var mac = FakeMacField()
            var phone: [Character] = []
            for _ in 0..<30 {
                let start = Int.random(in: 0...phone.count, using: &rng)
                let len = Int.random(in: 0...min(3, phone.count - start), using: &rng)
                let insert = (0..<Int.random(in: 0...3, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! }
                let oldText = String(phone)
                let hintLoc = String(phone[..<start]).utf16.count
                let hintLen = String(phone[start..<start + len]).utf16.count
                phone.replaceSubrange(start..<start + len, with: insert)
                mac.apply(m.update(to: String(phone), hint: NSRange(location: hintLoc, length: hintLen)))
                #expect(mac.text == String(phone), "old: \(oldText.debugDescription)")
                #expect(mac.caret == m.caret)
            }
        }
    }
}
