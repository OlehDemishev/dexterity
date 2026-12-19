import AppKit
import DexterityCore

/// Marks events Dexterity posts itself so the tap does not catch them again.
let syntheticEventMarker: Int64 = 0x4445_5854 // "DEXT"

/// Global key-down tap (ADR-0008). Lives on the input thread's run loop (ADR-0006).
/// Needs Accessibility; without it tapCreate returns nil.
///
/// Known limit: while Secure Input is on (password fields, Terminal "Secure Keyboard Entry") macOS
/// hides keys from every event tap. Simple remaps therefore go through hidutil, which still works.
/// What `KeyboardModule` needs from a key tap. Tests pass a fake.
protocol KeyTapping: AnyObject {
    var onKey: ((KeyCombo) -> Bool)? { get set }
    /// Asked first of all for every key the user types, auto-repeats too, before anything else looks at it (#90): true
    /// swallows the key. It is how a key typed while Dexterity holds Command for the app switcher is stopped, so a key
    /// already held down when the gesture began cannot become Command-Q either. Called on the input thread; be fast.
    var swallowsKey: (() -> Bool)? { get set }
    var isRunning: Bool { get }
    /// Call on the thread that owns `runLoop`.
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
}

final class KeyEventTap: KeyTapping {
    /// Return true if the combo was handled and must be swallowed. Called on the input thread; be fast.
    var onKey: ((KeyCombo) -> Bool)?
    var swallowsKey: (() -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var swallowedCombo: KeyCombo?

    var isRunning: Bool { tap != nil }

    /// Call on the thread that owns `runLoop`.
    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyTapCallback,
            userInfo: userInfo
        ) else {
            dexLog("Dexterity: could not create the key tap (Accessibility not granted?)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(runLoop, source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        self.runLoop = runLoop
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source, let runLoop {
            CFRunLoopRemoveSource(runLoop, source, .defaultMode)
        }
        tap = nil
        source = nil
        runLoop = nil
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS disables a tap whose callback is too slow; switch it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        // Nothing about the key is looked at: only whether it is to be swallowed (ADR-0015).
        if swallowsKey?() == true {
            swallowedCombo = nil
            return nil
        }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let combo = KeyCombo(keyCode: code, flags: event.flags)

        // Auto-repeat of a handled combo: swallow, but do not run the rule again.
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return combo == swallowedCombo ? nil : Unmanaged.passUnretained(event)
        }
        if onKey?(combo) == true {
            swallowedCombo = combo
            return nil
        }
        swallowedCombo = nil
        return Unmanaged.passUnretained(event)
    }
}

private func keyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<KeyEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}

extension KeyCombo {
    init(keyCode: UInt16, flags: CGEventFlags) {
        var modifiers: [KeyModifier] = []
        if flags.contains(.maskControl) { modifiers.append(.ctrl) }
        if flags.contains(.maskAlternate) { modifiers.append(.opt) }
        if flags.contains(.maskShift) { modifiers.append(.shift) }
        if flags.contains(.maskCommand) { modifiers.append(.cmd) }
        self.init(key: KeyCodes.name(for: keyCode), modifiers: modifiers)
    }

    var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .ctrl: flags.insert(.maskControl)
            case .opt: flags.insert(.maskAlternate)
            case .shift: flags.insert(.maskShift)
            case .cmd: flags.insert(.maskCommand)
            }
        }
        return flags
    }
}
