import CoreGraphics
import DexterityCore
import Foundation

/// What the pointer does, as far as screen corners care.
struct PointerEvent: Equatable {
    enum Kind: Equatable { case moved, pressed, wheel(up: Bool) }
    var kind: Kind
    var x: Double
    var y: Double
    var windows = ClickWindows()
}

/// A tap that only listens: every event goes on unchanged. Tests pass a fake.
protocol PointerListening: AnyObject {
    var onEvent: ((PointerEvent) -> Void)? { get set }
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
    /// The screens, y growing downwards.
    var screens: [CGRect] { get }
}

final class NoPointerListener: PointerListening {
    var onEvent: ((PointerEvent) -> Void)?
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
    var screens: [CGRect] { [] }
}

final class PointerListener: PointerListening {
    var onEvent: ((PointerEvent) -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << CGEventMask($1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                if let userInfo { Unmanaged<PointerListener>.fromOpaque(userInfo).takeUnretainedValue().handle(type, event) }
                return Unmanaged.passUnretained(event)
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

    var screens: [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard event.getIntegerValueField(.eventSourceUserData) != syntheticEventMarker else { return }
        let kind: PointerEvent.Kind
        switch type {
        case .mouseMoved: kind = .moved
        case .scrollWheel:
            let lines = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0, lines != 0 else { return }
            kind = .wheel(up: lines > 0)
        default: kind = .pressed
        }
        onEvent?(PointerEvent(kind: kind, x: event.location.x, y: event.location.y, windows: ClickWindows(
            underPointer: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointer)),
            handling: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)))))
    }
}
