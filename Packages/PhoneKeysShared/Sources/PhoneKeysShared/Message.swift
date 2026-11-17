import Foundation

/// Bonjour service type advertised by the Mac agent and browsed by the iPhone app.
public let phoneKeysServiceType = "_phonekeys._tcp"

/// Wire protocol version. Bump when the message format changes incompatibly.
public let phoneKeysProtocolVersion = 2   // v2: pong (Mac → iPhone)

/// A message on the wire. All are sent iPhone → Mac, except `pong` (Mac → iPhone).
///
/// Encoded as JSON with a `type` discriminator, e.g.
/// `{"type":"edit","delete":3,"insert":"سلام"}`.
public enum Message: Equatable, Sendable {
    /// First message after connecting.
    case hello(version: Int, device: String)
    /// Press Backspace `delete` times, then type `insert`.
    case edit(delete: Int, insert: String)
    /// A special key or shortcut, e.g. Enter or ⌘C.
    case key(Key, mods: [Modifier])
    /// The caret moved on the phone by `dx` characters (negative = left).
    case caret(dx: Int)
    /// Keep-alive / latency probe (iPhone → Mac).
    case ping
    /// Reply to `ping` (Mac → iPhone).
    case pong
}

/// A key that is sent as a key press rather than as text.
public struct Key: RawRepresentable, Codable, Hashable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public static let enter: Key = "enter"
    public static let tab: Key = "tab"
    public static let escape: Key = "escape"
    public static let backspace: Key = "backspace"
    public static let left: Key = "left"
    public static let right: Key = "right"
    public static let up: Key = "up"
    public static let down: Key = "down"
    // Letter keys for shortcuts use their lowercase letter, e.g. Key("c") for ⌘C.
}

public enum Modifier: String, Codable, Hashable, Sendable {
    case cmd, shift, option, control
}

// MARK: - Codable

extension Message: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, version, device, delete, insert, key, mods, dx
    }

    private enum Kind: String, Codable {
        case hello, edit, key, caret, ping, pong
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .hello:
            self = .hello(version: try c.decode(Int.self, forKey: .version),
                          device: try c.decode(String.self, forKey: .device))
        case .edit:
            self = .edit(delete: try c.decodeIfPresent(Int.self, forKey: .delete) ?? 0,
                         insert: try c.decodeIfPresent(String.self, forKey: .insert) ?? "")
        case .key:
            self = .key(try c.decode(Key.self, forKey: .key),
                        mods: try c.decodeIfPresent([Modifier].self, forKey: .mods) ?? [])
        case .caret:
            self = .caret(dx: try c.decode(Int.self, forKey: .dx))
        case .ping:
            self = .ping
        case .pong:
            self = .pong
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .hello(version, device):
            try c.encode(Kind.hello, forKey: .type)
            try c.encode(version, forKey: .version)
            try c.encode(device, forKey: .device)
        case let .edit(delete, insert):
            try c.encode(Kind.edit, forKey: .type)
            try c.encode(delete, forKey: .delete)
            try c.encode(insert, forKey: .insert)
        case let .key(key, mods):
            try c.encode(Kind.key, forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(mods, forKey: .mods)
        case let .caret(dx):
            try c.encode(Kind.caret, forKey: .type)
            try c.encode(dx, forKey: .dx)
        case .ping:
            try c.encode(Kind.ping, forKey: .type)
        case .pong:
            try c.encode(Kind.pong, forKey: .type)
        }
    }
}
