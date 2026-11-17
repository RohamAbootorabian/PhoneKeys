import PhoneKeysShared
import SwiftUI
import UIKit

/// A full-screen UITextView that reports every change as protocol messages.
///
/// Uses the UIKit delegate (not SwiftUI TextEditor) because it tells us the
/// exact replaced range, which keeps autocorrect, predictions, and swipe
/// typing in sync, and lets us track the caret.
///
/// The typing mode decides what the return key does and how newlines are typed
/// on the Mac (see `TypingMode`).
struct MirrorTextView: UIViewRepresentable {
    /// Receives messages to send to the Mac.
    let onMessages: ([Message]) -> Void
    let mode: TypingMode
    /// Increment to clear the phone's text box (the Mac keeps its text).
    let clearToken: Int
    /// Increment when a new connection starts (the Mac's state is unknown).
    let resyncToken: Int
    /// Increment to send (Enter on the Mac), e.g. from the chatbot Send button.
    let sendToken: Int
    /// Increment to insert a line break, e.g. from the messenger New line button.
    let newlineToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(onMessages: onMessages, mode: mode) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.font = .preferredFont(forTextStyle: .title3)
        tv.adjustsFontForContentSizeCategory = true
        tv.textAlignment = .natural          // follows RTL/LTR of the text
        tv.backgroundColor = .clear
        tv.keyboardDismissMode = .none
        tv.alwaysBounceVertical = true
        tv.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        Self.configureKeyboard(tv, for: mode)
        DispatchQueue.main.async { tv.becomeFirstResponder() }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let c = context.coordinator
        c.onMessages = onMessages

        if c.mode != mode {
            c.mode = mode
            Self.configureKeyboard(tv, for: mode)
            if tv.isFirstResponder { tv.reloadInputViews() }   // apply the new return key now
        }
        if c.clearToken != clearToken || c.resyncToken != resyncToken {
            c.clearToken = clearToken
            c.resyncToken = resyncToken
            c.clear(tv)
        }
        if c.sendToken != sendToken {
            c.sendToken = sendToken
            c.send(tv)
        }
        if c.newlineToken != newlineToken {
            c.newlineToken = newlineToken
            c.insertNewline(tv)
        }
    }

    private static func configureKeyboard(_ tv: UITextView, for mode: TypingMode) {
        tv.returnKeyType = switch mode {
        case .general, .chatbot: .default
        case .messenger: .send
        case .search: .search
        }
        tv.autocapitalizationType = mode.autocapitalizes ? .sentences : .none
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var onMessages: ([Message]) -> Void
        var mode: TypingMode
        var clearToken = 0
        var resyncToken = 0
        var sendToken = 0
        var newlineToken = 0
        private var mirror = TextMirror()
        private var pendingHint: NSRange?

        init(onMessages: @escaping ([Message]) -> Void, mode: TypingMode) {
            self.onMessages = onMessages
            self.mode = mode
        }

        func clear(_ tv: UITextView) {
            tv.text = ""                      // programmatic: no delegate callbacks
            mirror.reset()
            pendingHint = nil
        }

        /// Press Enter on the Mac, then (except in general mode) start a fresh message.
        func send(_ tv: UITextView) {
            if tv.markedTextRange != nil { tv.unmarkText() }   // commit dictation etc. first
            textViewDidChange(tv)                             // make sure the Mac has everything
            emit(mode.sendMessages)
            if mode.clearsAfterSend { clear(tv) }
        }

        /// Inserts a line break at the caret without triggering "send".
        func insertNewline(_ tv: UITextView) {
            let range = tv.selectedRange
            let ns = tv.text as NSString
            tv.text = ns.replacingCharacters(in: range, with: "\n")
            tv.selectedRange = NSRange(location: range.location + 1, length: 0)
            pendingHint = range
            textViewDidChange(tv)
        }

        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n", mode.returnAction == .send {
                send(tv)
                return false
            }
            // Remember where the change happens; used to resolve ambiguous diffs.
            pendingHint = range
            return true
        }

        func textViewDidChange(_ tv: UITextView) {
            // While composing (marked text, e.g. dictation), wait for the final text.
            guard tv.markedTextRange == nil else { return }
            var messages = mirror.update(to: tv.text, hint: pendingHint)
            pendingHint = nil
            messages += caretMessages(tv)
            emit(messages)
        }

        func textViewDidChangeSelection(_ tv: UITextView) {
            guard tv.markedTextRange == nil else { return }
            emit(caretMessages(tv))
        }

        private func emit(_ messages: [Message]) {
            guard !messages.isEmpty else { return }
            onMessages(mode.adapt(messages))
        }

        /// Only a plain caret is mirrored; a selection on the phone is not.
        private func caretMessages(_ tv: UITextView) -> [Message] {
            let sel = tv.selectedRange
            guard sel.length == 0 else { return [] }
            return mirror.moveCaret(toUTF16: sel.location, in: tv.text)
        }
    }
}
