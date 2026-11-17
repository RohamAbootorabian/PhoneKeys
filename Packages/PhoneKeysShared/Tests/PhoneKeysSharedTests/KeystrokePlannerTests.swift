import Testing
@testable import PhoneKeysShared

@Suite struct KeystrokePlannerTests {
    let planner = KeystrokePlanner()

    @Test func editDeletesThenInserts() {
        #expect(planner.plan(.edit(delete: 2, insert: "ok")) == [
            .key(.backspace, mods: []), .key(.backspace, mods: []), .text("ok"),
        ])
    }

    @Test func emptyEditDoesNothing() {
        #expect(planner.plan(.edit(delete: 0, insert: "")).isEmpty)
    }

    @Test func caretBecomesArrows() {
        #expect(planner.plan(.caret(dx: -2)) == [.key(.left, mods: []), .key(.left, mods: [])])
        #expect(planner.plan(.caret(dx: 1)) == [.key(.right, mods: [])])
        #expect(planner.plan(.caret(dx: 0)).isEmpty)
    }

    @Test func shortcutPassesThrough() {
        #expect(planner.plan(.key("c", mods: [.cmd])) == [.key("c", mods: [.cmd])])
    }

    @Test func helloAndPingProduceNothing() {
        #expect(planner.plan(.hello(version: 1, device: "x")).isEmpty)
        #expect(planner.plan(.ping).isEmpty)
    }

    @Test func newlinesAndTabsBecomeKeys() {
        #expect(planner.plan(text: "a\nb\tc\r\nd") == [
            .text("a"), .key(.enter, mods: []),
            .text("b"), .key(.tab, mods: []),
            .text("c"), .key(.enter, mods: []),
            .text("d"),
        ])
    }

    @Test func persianTextStaysInOneChunkWhenShort() {
        #expect(planner.plan(text: "سلام دنیا") == [.text("سلام دنیا")])
    }

    @Test func zwnjIsKept() {
        let text = "می\u{200C}خواهم"
        #expect(planner.plan(text: text) == [.text(text)])
    }

    @Test func longTextIsChunkedWithinLimit() {
        let text = String(repeating: "ب", count: 45)
        let out = planner.plan(text: text)
        #expect(out.count == 3)
        for case let .text(s) in out { #expect(s.utf16.count <= 20) }
        #expect(out.compactMap { if case let .text(s) = $0 { s } else { nil } }.joined() == text)
    }

    @Test func chunksNeverSplitEmoji() {
        // Family emoji: one Character, 11 UTF-16 units.
        let family = "👨‍👩‍👧‍👦"
        let text = String(repeating: "x", count: 15) + family
        let out = planner.plan(text: text)
        #expect(out == [.text(String(repeating: "x", count: 15)), .text(family)])
    }

    @Test func perCharacterMode() {
        let p = KeystrokePlanner(maxChunkUTF16: 1)
        #expect(p.plan(text: "سل👋") == [.text("س"), .text("ل"), .text("👋")])
    }
}
