import Foundation
import Testing
@testable import PhoneKeysShared

@Suite struct PairingPayloadTests {
    @Test func generatesRandom256BitKeys() throws {
        let a = try #require(PairingPayload.generate(macName: "Mac"))
        let b = try #require(PairingPayload.generate(macName: "Mac"))
        #expect(a.key.count == 32)
        #expect(a.key != b.key)
    }

    @Test func urlRoundTrip() throws {
        let p = try #require(PairingPayload.generate(macName: "roham’s MacBook Pro"))
        let parsed = try #require(PairingPayload(url: p.url))
        #expect(parsed == p)
        #expect(PairingPayload(string: p.url.absoluteString) == p)
    }

    @Test func urlHasNoPlusSlashOrPadding() throws {
        // Key full of 0xFB/0xFF bytes would produce '+' '/' '=' in plain base64.
        let p = try #require(PairingPayload(key: Data(repeating: 0xFB, count: 32), macName: "M"))
        let k = try #require(URLComponents(url: p.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "k" }?.value)
        #expect(!k.contains("+") && !k.contains("/") && !k.contains("="))
        #expect(PairingPayload(url: p.url) == p)
    }

    @Test(arguments: [
        "https://example.com/pair?v=1&mac=M&k=AAAA",             // wrong scheme
        "phonekeys://other?v=1&mac=M&k=AAAA",                     // wrong host
        "phonekeys://pair?v=2&mac=M&k=AAAA",                      // wrong version
        "phonekeys://pair?v=1&k=AAAA",                            // no Mac name
        "phonekeys://pair?v=1&mac=M&k=AAAA",                      // key too short
        "phonekeys://pair?v=1&mac=M&k=!!!",                       // not base64
    ])
    func rejectsBadPayloads(_ s: String) {
        #expect(PairingPayload(string: s) == nil)
    }

    @Test func rejectsWrongKeyLength() {
        #expect(PairingPayload(key: Data(count: 16), macName: "M") == nil)
    }
}
