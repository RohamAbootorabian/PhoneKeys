import PhoneKeysShared
import SwiftUI
import UIKit

/// A full-screen UITextView that reports every change as protocol messages.
///
/// Uses the UIKit delegate (not SwiftUI TextEditor) because it tells us the
/// exact replaced range, which keeps autocorrect, predictions, and swipe
/// typing in sync, and lets us track the caret.
struct MirrorTextView: UIViewRepresentable {
    /// Receives messages to send to the Mac.
    let onMessages: ([Message]) -> Void
    /// Increment to clear the phone's text box (the Mac keeps its text).
    let clearToken: Int
    /// Increment when a new connection starts (the Mac's state is unknown).
    let resyncToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(onMessages: onMessages) }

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
        DispatchQueue.main.async { tv.becomeFirstResponder() }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let c = context.coordinator
        c.onMessages = onMessages
        if c.clearToken != clearToken || c.resyncToken != resyncToken {
            c.clearToken = clearToken
            c.resyncToken = resyncToken
            c.clear(tv)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var onMessages: ([Message]) -> Void
        var clearToken = 0
        var resyncToken = 0
        private var mirror = TextMirror()
        private var pendingHint: NSRange?

        init(onMessages: @escaping ([Message]) -> Void) {
            self.onMessages = onMessages
        }

        func clear(_ tv: UITextView) {
            tv.text = ""                      // programmatic: no delegate callbacks
            mirror.reset()
            pendingHint = nil
        }

        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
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
            onMessages(messages)
        }

        func textViewDidChangeSelection(_ tv: UITextView) {
            guard tv.markedTextRange == nil else { return }
            onMessages(caretMessages(tv))
        }

        /// Only a plain caret is mirrored; a selection on the phone is not.
        private func caretMessages(_ tv: UITextView) -> [Message] {
            let sel = tv.selectedRange
            guard sel.length == 0 else { return [] }
            return mirror.moveCaret(toUTF16: sel.location, in: tv.text)
        }
    }
}
