import AppKit
import DexterityCore

/// What playing a macro needs from the Mac (#114, ADR-0061 part 2). The default (`NoMacroSystem`) posts nothing and reads
/// nothing, so a test or a probe never presses a key, clicks or looks at a window; only `SystemMacroSystem`
/// (`EngineDependencies.live`) is real. Any thread: the player calls it from its own queue.
protocol MacroSystem: AnyObject {
    /// One key combination, down and up, or nothing. False: nothing was posted.
    func press(_ combo: KeyCombo) -> Bool
    /// The pointer goes to `point` and stays; there the button goes down and up `count` times (2 is a double click).
    /// Returns how many times it went down; 0: nothing was posted.
    func click(_ button: MouseKeyButton, at point: CGPoint, count: Int) -> Int
    func pointer() -> CGPoint?
    /// The displays, in global points with the origin at the top left of the main one.
    func screens() -> [CGRect]
    /// The top left corner of the focused window of this app; nil: there is none or it did not answer. Bounded in time. Only
    /// the frame is read, never a title.
    func windowOrigin(bundleID: String) -> CGPoint?
    /// Button-downs of any button so far, Dexterity's own too.
    func clickCount() -> Int
    func secondsSinceClick() -> TimeInterval
}

final class NoMacroSystem: MacroSystem {
    func press(_ combo: KeyCombo) -> Bool { false }
    func click(_ button: MouseKeyButton, at point: CGPoint, count: Int) -> Int { 0 }
    func pointer() -> CGPoint? { nil }
    func screens() -> [CGRect] { [] }
    func windowOrigin(bundleID: String) -> CGPoint? { nil }
    func clickCount() -> Int { 0 }
    func secondsSinceClick() -> TimeInterval { .infinity }
}

/// Keys through `KeySender`, clicks as `SystemMouseKeys` makes them: marked as Dexterity's own, explicit flags (no modifier
/// the user happens to hold), every event made before the first is posted, so a down never goes without its up.
final class SystemMacroSystem: MacroSystem {
    /// Tests replace the poster and the reads; then nothing reaches the Mac.
    var post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var pointerRead: () -> CGPoint? = { CGEvent(source: nil)?.location }
    var screensRead: () -> [CGRect] = SystemMacroSystem.displays
    var windowRead: (String) -> CGPoint? = SystemMacroSystem.focusedWindowOrigin
    var countRead: (CGEventType) -> Int = {
        Int(CGEventSource.counterForEventType(.combinedSessionState, eventType: $0))
    }
    var secondsRead: (CGEventType) -> TimeInterval = {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
    }

    private static let downs: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

    func press(_ combo: KeyCombo) -> Bool {
        guard let code = KeyCodes.code(for: combo.key),
              let events = KeySender.events(keyCode: code, flags: combo.cgFlags) else { return false }
        events.forEach(post)
        return true
    }

    func click(_ button: MouseKeyButton, at point: CGPoint, count: Int) -> Int {
        guard count > 0, let move = SystemMouseKeys.moveEvent(to: point, dx: 0, dy: 0, dragging: nil, clickCount: 0, flags: [])
        else { return 0 }
        var events = [move]
        for number in 1...count {
            guard let down = SystemMouseKeys.buttonEvent(button, down: true, at: point, clickCount: number, flags: []),
                  let up = SystemMouseKeys.buttonEvent(button, down: false, at: point, clickCount: number, flags: [])
            else { return 0 }
            events += [down, up]
        }
        events.forEach(post)
        return count
    }

    func pointer() -> CGPoint? { pointerRead() }
    func screens() -> [CGRect] { screensRead() }
    func windowOrigin(bundleID: String) -> CGPoint? { windowRead(bundleID) }
    func clickCount() -> Int { Self.downs.reduce(0) { $0 + countRead($1) } }
    func secondsSinceClick() -> TimeInterval { Self.downs.map(secondsRead).min() ?? .infinity }

    private static func displays() -> [CGRect] {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    /// Accessibility, off main, with a timeout per question. Never of Dexterity's own process.
    private static func focusedWindowOrigin(bundleID: String) -> CGPoint? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard let app = running.first(where: \.isActive) ?? running.first,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXHelpers.setTimeout(element)
        guard let window = AXHelpers.copyElement(element, kAXFocusedWindowAttribute).0 else { return nil }
        AXHelpers.setTimeout(window)
        return AXHelpers.frame(of: window).0?.origin
    }
}
