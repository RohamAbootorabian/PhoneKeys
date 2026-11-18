/// How the app behaves for the kind of Mac app you're typing into.
///
/// | Mode      | Phone return key | Newline on the Mac      | After sending      | Extra button |
/// |-----------|------------------|-------------------------|--------------------|--------------|
/// | general   | new line         | Enter                   | (never sends)      | —            |
/// | messenger | send (Enter)     | Shift+Enter             | phone box cleared  | New line     |
/// | chatbot   | new line         | Shift+Enter             | phone box cleared  | Send         |
/// | search    | search (Enter)   | none (becomes a space)  | phone box cleared  | —            |
///
/// Chat apps (Telegram, WhatsApp, ChatGPT, Claude) send on Enter and insert a
/// line break on Shift+Enter, so newlines inside a message must be Shift+Enter.
public enum TypingMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case general
    case messenger
    case chatbot
    case search

    public var id: String { rawValue }

    public enum ReturnAction: Sendable, Equatable {
        case newline
        case send
    }

    /// What the iPhone keyboard's return key does.
    public var returnAction: ReturnAction {
        switch self {
        case .messenger, .search: .send
        case .general, .chatbot: .newline
        }
    }

    /// Show a big "Send" button (return key makes new lines).
    public var hasSendButton: Bool { self == .chatbot }

    /// Show a "New line" button (return key sends).
    public var hasNewlineButton: Bool { self == .messenger }

    /// Clear the phone's text box after sending.
    public var clearsAfterSend: Bool { self != .general }

    /// Capitalize the first letter of sentences on the iPhone keyboard.
    public var autocapitalizes: Bool { self != .search }

    /// Messages that "send" on the Mac.
    public var sendMessages: [Message] { [.key(.enter, mods: [])] }

    /// Rewrites outgoing messages for this mode: newlines inside edits become
    /// Shift+Enter (messenger, chatbot) or a space (search). General mode is
    /// unchanged (the Mac turns newlines into Enter).
    public func adapt(_ messages: [Message]) -> [Message] {
        guard self != .general else { return messages }
        var out: [Message] = []
        for message in messages {
            guard case let .edit(delete, insert) = message, insert.contains(where: \.isNewline) else {
                out.append(message)
                continue
            }
            if self == .search {
                // Same character count, so the phone's mirror stays in sync with the Mac.
                out.append(.edit(delete: delete, insert: String(insert.map { $0.isNewline ? " " : $0 })))
                continue
            }
            var pendingDelete = delete
            var segment = ""
            func flush() {
                if !segment.isEmpty || pendingDelete > 0 {
                    out.append(.edit(delete: pendingDelete, insert: segment))
                }
                pendingDelete = 0
                segment = ""
            }
            for ch in insert {
                if ch.isNewline {
                    flush()
                    out.append(.key(.enter, mods: [.shift]))
                } else {
                    segment.append(ch)
                }
            }
            flush()
        }
        return out
    }
}
