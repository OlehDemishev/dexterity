import CoreGraphics
import Foundation

/// What this thread can know, at the up of a modifier, about the time since it went down (#110, ADR-0055): the key tap sees no
/// mouse, another app's event tap may have swallowed a letter, and a held key may have stopped repeating. Asked at most once per
/// press, on the input thread; never blocks.
protocol PointerActivityReading {
    /// Seconds since the last click, other button, drag, scroll or media key (momentum scrolling included: it counts while the
    /// page still moves), or since the last key-down from a keyboard; 0 while a button is down (a drag that began before the
    /// key). nil: not known.
    func secondsSinceActivity() -> TimeInterval?
    /// Whether the keyboard says this key is down now.
    func isKeyDown(_ code: UInt16) -> Bool
}

/// Knows nothing, so nothing fires. The default: a test never reads this Mac.
struct NoPointerActivity: PointerActivityReading {
    func secondsSinceActivity() -> TimeInterval? { nil }
    func isKeyDown(_ code: UInt16) -> Bool { true }
}

/// The system's event state (`EngineDependencies.live` only). The closures are the reads themselves; tests replace them.
struct SystemPointerActivity: PointerActivityReading {
    /// The mouse in the session's state and in the hardware's (a click another app's tap swallowed is only there), the
    /// keyboard in the hardware's: a key another app's tap swallowed (the C of a
    /// ⌘C it took) is still there, a key an app posted is not meant to count. A key Dexterity posts is made with the HID source
    /// and may show up here; then the press does not count, which is the safe side.
    /// 14 is NX_SYSDEFINED: the volume, brightness and media keys, which are no key events and never reach the key tap (⌥ with a
    /// volume key is not ⌥ alone).
    static let counted: [(CGEventSourceStateID, CGEventType)] = ([
        .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel
    ] + [CGEventType(rawValue: 14)].compactMap { $0 }).flatMap { type in
        [(CGEventSourceStateID.combinedSessionState, type), (.hidSystemState, type)]
    } + [(.hidSystemState, .keyDown)]
    /// Buttons beyond the two and the wheel too: a thumb button held counts.
    private static let buttons: [CGMouseButton] = (0..<8).compactMap { CGMouseButton(rawValue: $0) }

    var secondsSince: (CGEventSourceStateID, CGEventType) -> TimeInterval = {
        CGEventSource.secondsSinceLastEventType($0, eventType: $1)
    }
    var buttonState: (CGEventSourceStateID, CGMouseButton) -> Bool = { CGEventSource.buttonState($0, button: $1) }
    var keyState: (CGEventSourceStateID, CGKeyCode) -> Bool = { CGEventSource.keyState($0, key: $1) }

    func secondsSinceActivity() -> TimeInterval? {
        if Self.buttons.contains(where: { buttonState(.combinedSessionState, $0) || buttonState(.hidSystemState, $0) }) { return 0 }
        let times = Self.counted.map { secondsSince($0.0, $0.1) }
        guard let least = times.min(), least.isFinite, least >= 0 else { return nil }
        return least
    }

    func isKeyDown(_ code: UInt16) -> Bool {
        // Either state saying so is enough: a key swallowed before the session is only in the hardware's.
        keyState(.hidSystemState, CGKeyCode(code)) || keyState(.combinedSessionState, CGKeyCode(code))
    }
}
