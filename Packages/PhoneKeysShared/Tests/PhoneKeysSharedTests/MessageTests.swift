import Foundation
import Testing
@testable import PhoneKeysShared

@Suite struct MessageTests {
    private func roundTrip(_ m: Message) throws -> Message {
        try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(m))
    }

    @Test(arguments: [
        Message.hello(version: 1, device: "iPhone"),
        .edit(delete: 3, insert: "سلام"),
        .edit(delete: 0, insert: "hello نیم‌فاصله 👋"),   // contains ZWNJ (U+200C)
        .key(.enter, mods: []),
        .key("c", mods: [.cmd]),
        .caret(dx: -2),
        .ping,
        .pong,
    ])
    func roundTrips(_ m: Message) throws {
        #expect(try roundTrip(m) == m)
    }

    @Test func decodesRoadmapWireFormat() throws {
        let json = #"{"type":"edit","delete":3,"insert":"سلام"}"#
        let m = try JSONDecoder().decode(Message.self, from: Data(json.utf8))
        #expect(m == .edit(delete: 3, insert: "سلام"))
    }

    @Test func preservesZeroWidthNonJoiner() throws {
        let text = "می\u{200C}خواهم"
        guard case let .edit(_, insert) = try roundTrip(.edit(delete: 0, insert: text)) else {
            Issue.record("wrong case"); return
        }
        #expect(insert.unicodeScalars.contains("\u{200C}"))
    }

    @Test func rejectsUnknownType() {
        let json = #"{"type":"nope"}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Message.self, from: Data(json.utf8))
        }
    }
}
