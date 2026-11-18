import Testing
@testable import PhoneKeysShared

@Suite struct TypingModeTests {
    let shiftEnter = Message.key(.enter, mods: [.shift])

    @Test func behaviorTable() {
        #expect(TypingMode.general.returnAction == .newline)
        #expect(TypingMode.messenger.returnAction == .send)
        #expect(TypingMode.chatbot.returnAction == .newline)
        #expect(TypingMode.search.returnAction == .send)

        #expect(TypingMode.allCases.filter(\.hasSendButton) == [.chatbot])
        #expect(TypingMode.allCases.filter(\.hasNewlineButton) == [.messenger])
        #expect(TypingMode.allCases.filter(\.clearsAfterSend) == [.messenger, .chatbot, .search])
        #expect(TypingMode.allCases.filter { !$0.autocapitalizes } == [.search])
    }

    @Test func generalLeavesNewlinesAlone() {
        let m: [Message] = [.edit(delete: 0, insert: "a\nb")]
        #expect(TypingMode.general.adapt(m) == m)
    }

    @Test(arguments: [TypingMode.messenger, .chatbot])
    func chatModesUseShiftEnter(_ mode: TypingMode) {
        #expect(mode.adapt([.edit(delete: 0, insert: "سلام\nخوبی؟")]) == [
            .edit(delete: 0, insert: "سلام"), shiftEnter, .edit(delete: 0, insert: "خوبی؟"),
        ])
    }

    @Test func newlineAloneBecomesOnlyShiftEnter() {
        #expect(TypingMode.chatbot.adapt([.edit(delete: 0, insert: "\n")]) == [shiftEnter])
    }

    @Test func deleteIsKeptBeforeTheFirstNewline() {
        #expect(TypingMode.chatbot.adapt([.edit(delete: 2, insert: "\nx")]) == [
            .edit(delete: 2, insert: ""), shiftEnter, .edit(delete: 0, insert: "x"),
        ])
    }

    @Test func pastedMultilineText() {
        #expect(TypingMode.messenger.adapt([.edit(delete: 0, insert: "a\n\nb\r\n")]) == [
            .edit(delete: 0, insert: "a"), shiftEnter, shiftEnter,
            .edit(delete: 0, insert: "b"), shiftEnter,
        ])
    }

    @Test func otherMessagesPassThrough() {
        let m: [Message] = [.caret(dx: -1), .edit(delete: 1, insert: "x"), .key(.tab, mods: [])]
        #expect(TypingMode.chatbot.adapt(m) == m)
    }

    @Test func searchTurnsNewlinesIntoSpacesKeepingLength() {
        let out = TypingMode.search.adapt([.edit(delete: 1, insert: "a\nb")])
        #expect(out == [.edit(delete: 1, insert: "a b")])
    }

    @Test func sendIsPlainEnter() {
        for mode in TypingMode.allCases {
            #expect(mode.sendMessages == [.key(.enter, mods: [])])
        }
    }
}
