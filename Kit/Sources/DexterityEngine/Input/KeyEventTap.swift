import AppKit
import DexterityCore

/// Marks events Dexterity posts itself so the tap does not catch them again.
let syntheticEventMarker: Int64 = 0x4445_5854 // "DEXT"

/// Global key-down tap (ADR-0008). Lives on the input thread's run loop (ADR-0006).
/// Needs Accessibility; without it tapCreate returns nil.
///
/// Known limit: while Secure Input is on (password fields, Terminal "Secure Keyboard Entry") macOS
/// hides keys from every event tap. Simple remaps therefore go through hidutil, which still works.
final class KeyEventTap {
    /// Return true if the combo was handled and must be swallowed. Called on the input thread; be fast.
    var onKey: ((KeyCombo) -> Bool)?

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

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS disables a tap whose callback is too slow; switch it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker {
            return Unmanaged.passUnretained(event)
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

/// Applies simple remaps through `hidutil` (ADR-0008). Reset on logout/reboot, so applied at start.
enum HIDRemapper {
    /// The longest `clear` waits for hidutil, so a stuck hidutil cannot hang Quit.
    static let clearTimeout: TimeInterval = 1

    /// Does not wait: starting the module must not block.
    static func apply(_ remaps: [HIDKeyRemap]) {
        run(HIDKeyRemap.hidutilJSON(remaps), waitUpTo: 0)
    }

    /// Waits for hidutil, at most `clearTimeout`: on Quit the app exits right after, and launchd may kill a
    /// hidutil still running, which would leave the remaps on until logout (security audit, #11).
    static func clear() {
        run(HIDKeyRemap.hidutilJSON([]), waitUpTo: clearTimeout)
    }

    private static func run(_ json: String, waitUpTo timeout: TimeInterval) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = ["property", "--set", json]
        do {
            try process.run()
        } catch {
            dexLog("Dexterity: hidutil failed: \(error)")
            return
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            dexLog("Dexterity: hidutil did not finish within \(timeout) s")
        }
    }
}
