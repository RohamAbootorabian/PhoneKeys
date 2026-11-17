import Foundation
import Security

/// What the Mac's pairing QR code contains:
/// `phonekeys://pair?v=1&mac=<Mac name>&k=<base64url 32-byte key>`
///
/// The key travels only through the camera, never over the network.
public struct PairingPayload: Equatable, Sendable {
    public static let keyLength = 32          // 256-bit pre-shared key
    public static let version = 1

    public let key: Data
    public let macName: String

    public init?(key: Data, macName: String) {
        guard key.count == Self.keyLength, !macName.isEmpty else { return nil }
        self.key = key
        self.macName = macName
    }

    /// Creates a payload with a fresh random key.
    public static func generate(macName: String) -> PairingPayload? {
        var bytes = [UInt8](repeating: 0, count: keyLength)
        guard SecRandomCopyBytes(kSecRandomDefault, keyLength, &bytes) == errSecSuccess else { return nil }
        return PairingPayload(key: Data(bytes), macName: macName)
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = "phonekeys"
        c.host = "pair"
        c.queryItems = [
            URLQueryItem(name: "v", value: String(Self.version)),
            URLQueryItem(name: "mac", value: macName),
            URLQueryItem(name: "k", value: Self.base64URL(key)),
        ]
        return c.url!
    }

    public init?(url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "phonekeys", c.host == "pair",
              let items = c.queryItems,
              items.first(where: { $0.name == "v" })?.value == String(Self.version),
              let mac = items.first(where: { $0.name == "mac" })?.value,
              let k = items.first(where: { $0.name == "k" })?.value,
              let key = Self.data(base64URL: k)
        else { return nil }
        self.init(key: key, macName: mac)
    }

    public init?(string: String) {
        guard let url = URL(string: string) else { return nil }
        self.init(url: url)
    }

    // MARK: - base64url (no padding)

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func data(base64URL s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}
