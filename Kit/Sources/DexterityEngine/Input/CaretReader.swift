import AppKit
import ApplicationServices
import DexterityCore

/// Where the text cursor of the app in front is (#110, ADR-0055 point 6), in Accessibility coordinates. Only positions: the text is
/// never read. Nothing here is stored or logged (point 9).
struct CaretAnswer: Equatable {
    var caret: CGRect?
    /// The frame of the text field that has the cursor.
    var field: CGRect?
}

protocol CaretReading: AnyObject {
    /// Main thread. `done` is called on main, once, for the newest question only; a question that was replaced or cancelled is never
    /// answered.
    func read(_ done: @escaping (CaretAnswer) -> Void)
    func cancel()
}

/// Asks nothing. The default: a test never asks Accessibility.
final class NoCaretReader: CaretReading {
    func read(_ done: @escaping (CaretAnswer) -> Void) { done(CaretAnswer()) }
    func cancel() {}
}

/// The real one. Its own queue: never main, never the input thread. At most one question is under way; of those asked meanwhile
/// only the newest is asked next.
final class AXCaretReader: CaretReading {
    /// Seconds an AX call may wait for the app, as for the window list.
    static let timeout: Float = 0.3

    private let queue = DispatchQueue(label: "app.dexterity.caret", qos: .userInteractive)
    /// Main thread: whose text cursor to ask for. A test replaces it and `ask`.
    var target: () -> pid_t? = {
        guard let app = NSWorkspace.shared.frontmostApplication,
              // Accessibility calls to the own process run on the calling thread, and AppKit is not for this one.
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return app.processIdentifier
    }
    /// On the queue.
    var ask: (pid_t) -> CaretAnswer = { AXCaretReader.askApp($0) }

    // Main thread.
    private var number = 0
    private var busy = false
    private var next: (number: Int, done: (CaretAnswer) -> Void)?

    func read(_ done: @escaping (CaretAnswer) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        number += 1
        next = (number, done)
        startNext()
    }

    func cancel() {
        number += 1
        next = nil
    }

    private func startNext() {
        guard !busy, let question = next else { return }
        next = nil
        // The app in front now, when it is asked.
        guard let pid = target() else { return question.done(CaretAnswer()) }
        busy = true
        let ask = self.ask
        queue.async { [weak self] in
            let answer = ask(pid)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if question.number == self.number { question.done(answer) }
                self.startNext()
            }
        }
    }

    /// Where the selection ends; nil for a range no text has. The numbers are another app's: adding them unchecked could trap.
    static func caretLocation(of range: CFRange) -> CFIndex? {
        guard range.location >= 0, range.length >= 0 else { return nil }
        let (end, overflow) = range.location.addingReportingOverflow(range.length)
        return overflow ? nil : end
    }

    /// Stops at the first call that did not answer, so a hung app costs one timeout.
    private static func askApp(_ pid: pid_t) -> CaretAnswer {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let (focused, _) = AXHelpers.copyElement(app, kAXFocusedUIElementAttribute)
        guard let focused else { return CaretAnswer() }
        AXUIElementSetMessagingTimeout(focused, timeout)
        // Only what has a selection is a text field; anything else has no place for the label.
        var rangeValue: CFTypeRef?
        let rangeError = AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeValue)
        var range = CFRange()
        guard rangeError == .success, let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID(),
              AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else { return CaretAnswer() }
        var answer = CaretAnswer()
        // A password field is not asked where its cursor is.
        var subrole: CFTypeRef?
        let subroleError = AXUIElementCopyAttributeValue(focused, kAXSubroleAttribute as CFString, &subrole)
        if AXHelpers.isFatal(subroleError) { return answer }
        if (subrole as? String) != (kAXSecureTextFieldSubrole as String), let location = caretLocation(of: range) {
            var end = CFRange(location: location, length: 0)
            if let asked = AXValueCreate(.cfRange, &end) {
                var bounds: CFTypeRef?
                let error = AXUIElementCopyParameterizedAttributeValue(
                    focused, kAXBoundsForRangeParameterizedAttribute as CFString, asked, &bounds)
                if AXHelpers.isFatal(error) { return answer }
                var rect = CGRect.zero
                if error == .success, let bounds, CFGetTypeID(bounds) == AXValueGetTypeID(),
                   AXValueGetValue(bounds as! AXValue, .cgRect, &rect) {
                    answer.caret = rect
                }
            }
        }
        answer.field = AXHelpers.frame(of: focused).0
        return answer
    }
}
