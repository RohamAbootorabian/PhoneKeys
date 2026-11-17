import Foundation
import Testing
@testable import PhoneKeysShared

@Suite struct LineFramingTests {
    private func messages(_ outputs: [LineDecoder.Output]) -> [Message] {
        outputs.compactMap { if case let .message(m) = $0 { m } else { nil } }
    }

    @Test func encodedMessageIsOneLine() throws {
        let data = try LineFraming.encode(.edit(delete: 0, insert: "a\nb"))
        #expect(data.last == 0x0A)
        #expect(data.dropLast().contains(0x0A) == false)   // inner newline is escaped
    }

    @Test func decodesSeveralMessagesInOneChunk() throws {
        var d = LineDecoder()
        let data = try LineFraming.encode(.ping) + LineFraming.encode(.edit(delete: 1, insert: "سلام"))
        #expect(messages(d.append(data)) == [.ping, .edit(delete: 1, insert: "سلام")])
    }

    @Test func decodesMessageSplitAcrossChunks() throws {
        var d = LineDecoder()
        let data = try LineFraming.encode(.edit(delete: 0, insert: "نیم‌فاصله 👋"))
        // Split in the middle of a multi-byte UTF-8 sequence.
        let mid = data.count / 2 + 1
        #expect(d.append(data.prefix(mid)).isEmpty)
        #expect(messages(d.append(data.dropFirst(mid))) == [.edit(delete: 0, insert: "نیم‌فاصله 👋")])
    }

    @Test func acceptsCRLFAndBlankLines() {
        var d = LineDecoder()
        let raw = "\r\n\n{\"type\":\"ping\"}\r\n"
        #expect(messages(d.append(Data(raw.utf8))) == [.ping])
    }

    @Test func invalidLineIsReportedAndDecodingContinues() {
        var d = LineDecoder()
        let out = d.append(Data("garbage\n{\"type\":\"ping\"}\n".utf8))
        #expect(out.count == 2)
        if case .invalid = out[0] {} else { Issue.record("expected invalid") }
        #expect(messages(out) == [.ping])
    }

    @Test func oversizedLineIsDropped() {
        var d = LineDecoder(maxLineBytes: 10)
        let out1 = d.append(Data(String(repeating: "x", count: 20).utf8))
        #expect(out1.count == 1)                      // reported as invalid
        let out2 = d.append(Data("tail\n{\"type\":\"ping\"}\n".utf8))
        #expect(messages(out2) == [.ping])            // rest of the long line is skipped
    }
}
