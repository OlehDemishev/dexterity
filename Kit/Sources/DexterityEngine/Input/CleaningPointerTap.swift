import Foundation
import CoreGraphics
import DexterityCore

/// The tap of the cleaning lock for the trackpad and mouse (ADR-0060): it exists only while such a lock runs. Everything is
/// called on the input thread. Tests pass a fake.
protocol CleaningPointerTapping: AnyObject {
    /// Return true to swallow. Must be fast.
    var onEvent: ((CleaningPointerEvent) -> Bool)? { get set }
    /// macOS disabled the tap.
    var onDisabled: (() -> Void)? { get set }
    var isRunning: Bool { get }
    /// Call on the thread that owns `runLoop`. False if the tap could not be made.
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
}

/// Makes no tap, so no lock of the trackpad and mouse starts. The default outside `EngineDependencies.live`.
final class NoCleaningPointerTap: CleaningPointerTapping {
    var onEvent: ((CleaningPointerEvent) -> Bool)?
    var onDisabled: (() -> Void)?
    var isRunning: Bool { false }
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
}

/// Clicks, drags and scrolling of every button. The pointer moving is not looked at: it is never held.
final class CleaningPointerTap: CleaningPointerTapping {
    var onEvent: ((CleaningPointerEvent) -> Bool)?
    var onDisabled: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    var isRunning: Bool { tap != nil }

    static let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
                                       .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        let mask = Self.types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << CGEventMask($1.rawValue) }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: cleaningPointerCallback, userInfo: userInfo) else {
            dexLog("Dexterity: could not create the pointer tap of the cleaning lock")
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
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        KeyEventTap.dismantle(tap, source: source, from: runLoop)
        tap = nil
        source = nil
        runLoop = nil
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onDisabled?()
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) != syntheticEventMarker,
              let pointer = Self.pointerEvent(type: type, event: event), onEvent?(pointer) == true else {
            return Unmanaged.passUnretained(event)
        }
        return nil
    }

    static func pointerEvent(type: CGEventType, event: CGEvent) -> CleaningPointerEvent? {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return .down(button)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: return .up(button)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return .dragged(button)
        case .scrollWheel: return .scrolled
        default: return nil
        }
    }
}

private func cleaningPointerCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                     userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<CleaningPointerTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
}
