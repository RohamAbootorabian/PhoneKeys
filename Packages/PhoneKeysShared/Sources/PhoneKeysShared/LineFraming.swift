import Foundation

/// Fixed TCP port the Mac agent listens on (also advertised via Bonjour).
public let phoneKeysPort: UInt16 = 47_800

/// Wire framing: one JSON-encoded `Message` per line (NDJSON).
/// JSON escapes newlines inside strings, so a raw `\n` always ends a message.
public enum LineFraming {
    public static func encode(_ message: Message) throws -> Data {
        var data = try JSONEncoder().encode(message)
        data.append(0x0A)
        return data
    }
}

/// Collects bytes from a stream and yields complete messages.
public struct LineDecoder: Sendable {
    /// Lines longer than this are dropped, so a bad client can't exhaust memory.
    public let maxLineBytes: Int
    private var buffer = Data()
    private var discardingOversizedLine = false

    public init(maxLineBytes: Int = 1 << 20) {
        self.maxLineBytes = maxLineBytes
    }

    public enum Output: Sendable {
        case message(Message)
        case invalid(String)
    }

    public mutating func append(_ data: Data) -> [Output] {
        buffer.append(data)
        var out: [Output] = []

        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)

            if discardingOversizedLine {
                discardingOversizedLine = false
                continue
            }
            if line.allSatisfy({ $0 == 0x0D || $0 == 0x20 }) { continue }   // blank / CR-only

            do {
                out.append(.message(try JSONDecoder().decode(Message.self, from: Data(line))))
            } catch {
                out.append(.invalid(String(describing: error)))
            }
        }

        if buffer.count > maxLineBytes {
            buffer.removeAll()
            discardingOversizedLine = true
            out.append(.invalid("line exceeds \(maxLineBytes) bytes"))
        }
        return out
    }
}
