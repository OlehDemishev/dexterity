import AppKit
import DexterityCore

/// The "Minimize window" action (#19): the front window of the front app goes to the Dock.
///
/// Through Accessibility (AXMinimized), not Cmd-M, which apps can remap.
///
/// Threads (ADR-0006): `minimizeFrontWindow` is called on the actions queue. Only the front app's pid is
/// read on main. Every AX call to another app runs here, off main, with a short messaging timeout, so a
/// hung front app delays only the actions queue, by at most a few timeouts, and never freezes the UI.
/// If Dexterity itself is in front, AX would make it query its own main thread; its window is minimized
/// with AppKit on main instead.
///
/// `onMain` is `DispatchQueue.main.sync`: safe here because main never waits on the actions queue.
///
/// Logs never contain window titles or app names (ADR-0015), only AX error codes.
enum WindowMinimizer {
    /// Seconds an AX call may wait for the front app. Set on each element: the header says a timeout set
    /// on one element does not carry over to others (only the system-wide element sets it globally).
    static let messagingTimeout: Float = 1.0

    static func minimizeFrontWindow() {
        var frontPID: pid_t?
        onMain { frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier }
        guard let pid = frontPID else {
            NSLog("Dexterity: minimize window: no front app")
            return
        }
        if pid == ProcessInfo.processInfo.processIdentifier {
            onMain { minimizeOwnWindow() }
            return
        }
        guard AXIsProcessTrusted() else {
            NSLog("Dexterity: minimize window: Accessibility permission is missing")
            return
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)

        var candidates: [AXUIElement] = []
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            let (window, error) = copyElement(app, attribute)
            if let window {
                AXUIElementSetMessagingTimeout(window, messagingTimeout)
                candidates.append(window)
            } else if error != .noValue {
                // noValue: the app has no such window. Anything else (cannotComplete: a hung app,
                // apiDisabled…) is logged with its code only.
                let which = attribute == kAXFocusedWindowAttribute ? "focused" : "main"
                NSLog("Dexterity: minimize window: reading the \(which) window failed: AX error \(error.rawValue)")
            }
        }
        let chosen = pickWindow(
            from: candidates,
            same: { CFEqual($0, $1) },
            isFullScreen: { boolAttribute($0, "AXFullScreen") == true },
            canMinimize: { isSettable($0, kAXMinimizedAttribute) }
        )
        guard let window = chosen else {
            NSLog(candidates.isEmpty
                ? "Dexterity: minimize window: the front app has no window"
                : "Dexterity: minimize window: the front window cannot be minimized (full screen, sheet or panel)")
            return
        }
        let result = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        if result != .success {
            NSLog("Dexterity: minimize window failed: AX error \(result.rawValue)")
        }
    }

    /// Which window to minimize: the first candidate (focused, then main) that is not full screen and can
    /// be minimized. The focused window may be a sheet or a panel; the main window is tried next.
    /// Generic so tests can check the choice without Accessibility.
    static func pickWindow<W>(
        from candidates: [W],
        same: (W, W) -> Bool,
        isFullScreen: (W) -> Bool,
        canMinimize: (W) -> Bool
    ) -> W? {
        var tried: [W] = []
        for window in candidates {
            if tried.contains(where: { same($0, window) }) { continue }
            tried.append(window)
            if isFullScreen(window) { continue }
            if canMinimize(window) { return window }
        }
        return nil
    }

    // MARK: - Dexterity's own window (main thread)

    private static func minimizeOwnWindow() {
        let candidates = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }
        let window = pickWindow(
            from: candidates,
            same: { $0 === $1 },
            isFullScreen: { $0.styleMask.contains(.fullScreen) },
            canMinimize: { $0.styleMask.contains(.miniaturizable) && !$0.isMiniaturized && $0.isVisible }
        )
        guard let window else {
            NSLog("Dexterity: minimize window: no Dexterity window can be minimized")
            return
        }
        window.miniaturize(nil)
    }

    // MARK: - Accessibility helpers (actions queue)

    private static func copyElement(_ parent: AXUIElement, _ attribute: String) -> (AXUIElement?, AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(parent, attribute as CFString, &value)
        guard error == .success else { return (nil, error) }
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return (nil, .noValue) }
        return ((value as! AXUIElement), .success)
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let number = value as? Bool
        else { return nil }
        return number
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }
}
