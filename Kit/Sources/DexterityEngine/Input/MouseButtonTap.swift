import CoreGraphics
import DexterityCore
import Foundation

/// A press or release of a mouse button beyond left and right.
struct ButtonEvent: Equatable {
    var button: Int
    var isDown: Bool
    var held: Set<KeyModifier>
    var x: Double
    var y: Double
    /// The window under the pointer, for Dexterity's own.
    var windows = ClickWindows()
}

/// The tap of those buttons, and the click it gives back. Tests pass a fake: no test taps, posts or clicks.
protocol ButtonTapping: AnyObject {
    /// Whether the event is kept from the app. Called on the thread of the tap; must be quick.
    var onEvent: ((ButtonEvent) -> Bool)? { get set }
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
    /// The button's ordinary click where the pointer is.
    func click(button: Int)
    var pointer: (x: Double, y: Double) { get }
}

/// Sees and posts nothing: the default outside `EngineDependencies.live`.
final class NoButtonTap: ButtonTapping {
    var onEvent: ((ButtonEvent) -> Bool)?
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
    func click(button: Int) {}
    var pointer: (x: Double, y: Double) { (0, 0) }
}

final class ButtonTap: ButtonTapping {
    var onEvent: ((ButtonEvent) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1) << CGEventMask(CGEventType.otherMouseDown.rawValue)
            | CGEventMask(1) << CGEventMask(CGEventType.otherMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                return Unmanaged<ButtonTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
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
            CFMachPortInvalidate(tap)
        }
        if let source, let runLoop { CFRunLoopRemoveSource(runLoop, source, .defaultMode) }
        tap = nil
        source = nil
        runLoop = nil
    }

    var pointer: (x: Double, y: Double) {
        let location = CGEvent(source: nil)?.location ?? .zero
        return (location.x, location.y)
    }

    func click(button: Int) {
        guard let button = CGMouseButton(rawValue: UInt32(button)), let location = CGEvent(source: nil)?.location else { return }
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button) else { return }
            event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            event.post(tap: .cghidEventTap)
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .otherMouseDown || type == .otherMouseUp,
              event.getIntegerValueField(.eventSourceUserData) != syntheticEventMarker else { return Unmanaged.passUnretained(event) }
        var held: Set<KeyModifier> = []
        for (flag, key) in [(CGEventFlags.maskControl, KeyModifier.ctrl), (.maskAlternate, .opt), (.maskShift, .shift),
                            (.maskCommand, .cmd)] where event.flags.contains(flag) { held.insert(key) }
        let button = ButtonEvent(
            button: Int(event.getIntegerValueField(.mouseEventButtonNumber)), isDown: type == .otherMouseDown, held: held,
            x: event.location.x, y: event.location.y,
            windows: ClickWindows(underPointer: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointer)),
                                  handling: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent))))
        return onEvent?(button) == true ? nil : Unmanaged.passUnretained(event)
    }
}
