import ApplicationServices
import Foundation

/// Accessibility helpers shared by the window actions (WindowMinimizer, WindowManager).
///
/// Called on the actions queue, never on main (ADR-0006). Every element handed out by `copyElement` should
/// get `setTimeout`: a messaging timeout set on one element does not carry over to others.
enum AXHelpers {
    /// Seconds an AX call may wait for the front app before it fails with `cannotComplete`.
    static let messagingTimeout: Float = 1.0

    static func setTimeout(_ element: AXUIElement) {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
    }

    /// The element in `attribute`, or the AX error. A value that is not an element counts as `noValue`.
    static func copyElement(_ parent: AXUIElement, _ attribute: String) -> (AXUIElement?, AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(parent, attribute as CFString, &value)
        guard error == .success else { return (nil, error) }
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return (nil, .noValue) }
        return ((value as! AXUIElement), .success)
    }

    /// The app did not answer in time, the window is gone or the permission is missing: every further call
    /// would fail too, or act on a guess. Other errors are about one attribute only.
    static func isFatal(_ error: AXError) -> Bool {
        switch error {
        case .cannotComplete, .invalidUIElement, .apiDisabled: return true
        default: return false
        }
    }

    static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let number = value as? Bool
        else { return nil }
        return number
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    /// The window's frame in AX coordinates (origin top-left of the primary screen), or the AX error.
    static func frame(of window: AXUIElement) -> (CGRect?, AXError) {
        var position: CFTypeRef?
        var size: CFTypeRef?
        let positionError = AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position)
        guard positionError == .success else { return (nil, positionError) }
        let sizeError = AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size)
        guard sizeError == .success else { return (nil, sizeError) }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard let position, CFGetTypeID(position) == AXValueGetTypeID(),
              let size, CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return (nil, .noValue) }
        return (CGRect(origin: origin, size: extent), .success)
    }

    /// Sets position, then size, then position again: some apps clamp the size against the old position.
    /// Returns the first error, if any (`.success` otherwise). Stops at a fatal one, so a hung app costs one
    /// timeout and not three.
    @discardableResult
    static func setFrame(_ rect: CGRect, of window: AXUIElement) -> AXError {
        var origin = rect.origin
        var size = rect.size
        var firstError = AXError.success
        func record(_ error: AXError) { if firstError == .success, error != .success { firstError = error } }
        if let position = AXValueCreate(.cgPoint, &origin) {
            record(AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position))
        }
        if isFatal(firstError) { return firstError }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            record(AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue))
        }
        if isFatal(firstError) { return firstError }
        if let position = AXValueCreate(.cgPoint, &origin) {
            record(AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position))
        }
        return firstError
    }
}
