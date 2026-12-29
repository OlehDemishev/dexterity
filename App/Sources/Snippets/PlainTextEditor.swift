import AppKit
import SwiftUI

/// Puts text where the cursor of a `PlainTextEditor` is.
final class TextInsertion {
    fileprivate weak var view: NSTextView?

    func insert(_ text: String) {
        guard let view else { return }
        view.insertText(text, replacementRange: view.selectedRange())
        view.window?.makeFirstResponder(view)
    }
}

/// The text of a snippet as it is typed: no smart quotes or dashes, no replacements, no spelling corrections. Each would
/// change what is inserted later without the user seeing it happen.
struct PlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    let insertion: TextInsertion
    let label: String
    /// Whose text this is: another one starts without the undo of the one before.
    var owner = ""

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        // The edge is drawn by the card that holds it.
        scroll.borderType = .noBorder
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: NSFont.systemFontSize)
        view.backgroundColor = NSColor(Look.field)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.delegate = context.coordinator
        view.string = text
        view.setAccessibilityLabel(label)
        insertion.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        insertion.view = view
        // Byte for byte: an equivalent spelling is another text (`Snippet ==`).
        let changed = !view.string.utf8.elementsEqual(text.utf8)
        if changed { view.string = text }
        if changed || context.coordinator.owner != owner { view.undoManager?.removeAllActions() }
        context.coordinator.owner = owner
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainTextEditor
        var owner: String

        init(_ parent: PlainTextEditor) {
            self.parent = parent
            owner = parent.owner
        }

        func textDidChange(_ note: Notification) {
            if let view = note.object as? NSTextView { parent.text = view.string }
        }
    }
}
