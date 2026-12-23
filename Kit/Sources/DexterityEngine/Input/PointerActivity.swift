import CoreGraphics
import Foundation

/// How long ago the mouse or the trackpad's buttons were used (#110, ADR-0055): a modifier held for a ⌘-click or a ⌘-scroll is
/// not pressed alone, and the key tap sees no mouse. Asked once, on the input thread; never blocks.
protocol PointerActivityReading {
    /// Seconds since the last click, other button, drag, scroll or media key (momentum scrolling included: it counts while the page still
    /// moves); 0 while a button is down (a drag that began before the key). nil: not known.
    func secondsSinceActivity() -> TimeInterval?
}

/// Knows nothing, so nothing fires. The default: a test never reads this Mac.
struct NoPointerActivity: PointerActivityReading {
    func secondsSinceActivity() -> TimeInterval? { nil }
}

/// The session's event state (`EngineDependencies.live` only).
struct SystemPointerActivity: PointerActivityReading {
    /// 14 is NX_SYSDEFINED: the volume, brightness and media keys, which are no key events and never reach the key tap (⌥ with a
    /// volume key is not ⌥ alone).
    private static let types: [CGEventType] = [
        .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel
    ] + [CGEventType(rawValue: 14)].compactMap { $0 }
    /// Buttons beyond the two and the wheel too: a thumb button held counts.
    private static let buttons: [CGMouseButton] = (0..<8).compactMap { CGMouseButton(rawValue: $0) }

    func secondsSinceActivity() -> TimeInterval? {
        if Self.buttons.contains(where: { CGEventSource.buttonState(.combinedSessionState, button: $0) }) { return 0 }
        let times = Self.types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
        guard let least = times.min(), least.isFinite, least >= 0 else { return nil }
        return least
    }
}
