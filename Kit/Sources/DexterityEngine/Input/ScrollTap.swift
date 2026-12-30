import CoreGraphics
import DexterityCore
import Foundation

/// One step of a wheel as the settings see it.
struct WheelStep: Equatable {
    var vertical: Int
    var held: Set<KeyModifier>
    /// How far macOS would move the page, in pixels.
    var pointsX = 0.0
    var pointsY = 0.0
    /// The window under the pointer, for Dexterity's own.
    var windows = ClickWindows()
}

/// The tap of wheel steps. Tests pass a fake, so no test taps or posts an event.
protocol ScrollTapping: AnyObject {
    /// What becomes of the step. Called on the thread of the tap; must be quick.
    var onStep: ((WheelStep) -> ScrollSettings.Change)? { get set }
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
    /// A button was pressed: a glide ends.
    var onPress: (() -> Void)? { get set }
    /// Scrolls by pixels, as a continuous device would, with these keys held.
    func post(x: Int, y: Int, held: Set<KeyModifier>)
    var pointer: (x: Double, y: Double) { get }
}

/// Sees nothing: the default outside `EngineDependencies.live`.
final class NoScrollTap: ScrollTapping {
    var onStep: ((WheelStep) -> ScrollSettings.Change)?
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
    var onPress: (() -> Void)?
    func post(x: Int, y: Int, held: Set<KeyModifier>) {}
    var pointer: (x: Double, y: Double) { (0, 0) }
}

/// Scroll events of a wheel only: a continuous flow (trackpad, Magic Mouse) goes on unchanged, and so does anything
/// Dexterity posted itself.
final class ScrollTap: ScrollTapping {
    var onStep: ((WheelStep) -> ScrollSettings.Change)?

    var onPress: (() -> Void)?

    var pointer: (x: Double, y: Double) {
        let location = CGEvent(source: nil)?.location ?? .zero
        return (location.x, location.y)
    }

    func post(x: Int, y: Int, held: Set<KeyModifier>) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0) else { return }
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.flags = CGEventFlags(Self.flags.filter { held.contains($0.1) }.map(\.0))
        event.post(tap: .cgSessionEventTap)
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: [CGEventType.scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown]
                .reduce(CGEventMask(0)) { $0 | CGEventMask(1) << CGEventMask($1.rawValue) },
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                return Unmanaged<ScrollTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type, event)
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

    private static let flags: [(CGEventFlags, KeyModifier)] = [(.maskControl, .ctrl), (.maskAlternate, .opt),
                                                               (.maskShift, .shift), (.maskCommand, .cmd)]
    private static let lineFields: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2]
    private static let pointFields: [CGEventField] = [.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2]
    private static let fixedFields: [CGEventField] = [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2]

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            onPress?()
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel, event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.eventSourceUserData) != syntheticEventMarker else {
            return Unmanaged.passUnretained(event)
        }
        var held: Set<KeyModifier> = []
        for (flag, key) in Self.flags where event.flags.contains(flag) { held.insert(key) }
        let step = WheelStep(vertical: Int(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)), held: held,
                             pointsX: Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)),
                             pointsY: Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)),
                             windows: ClickWindows(
                                 underPointer: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointer)),
                                 handling: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent))))
        switch onStep?(step) ?? .pass {
        case .pass: return Unmanaged.passUnretained(event)
        case .zoom, .taken: return nil
        case .scroll(let factor, let sideways, let drop):
            rewrite(event, factor: factor, sideways: sideways)
            if let drop, let flag = Self.flags.first(where: { $0.1 == drop })?.0 { event.flags.remove(flag) }
            return Unmanaged.passUnretained(event)
        }
    }

    /// All three measures of both axes are read before any is written: writing one makes macOS derive the others.
    private func rewrite(_ event: CGEvent, factor: Double, sideways: Bool) {
        var lines = Self.lineFields.map { ScrollSettings.scaled(event.getIntegerValueField($0), by: factor) }
        var points = Self.pointFields.map { Double(event.getIntegerValueField($0)) * factor }
        var fixed = Self.fixedFields.map { event.getDoubleValueField($0) * factor }
        if sideways {
            lines.reverse()
            points.reverse()
            fixed.reverse()
        }
        for axis in 0..<2 { event.setIntegerValueField(Self.lineFields[axis], value: lines[axis]) }
        for axis in 0..<2 { event.setDoubleValueField(Self.fixedFields[axis], value: fixed[axis]) }
        for axis in 0..<2 { event.setIntegerValueField(Self.pointFields[axis], value: Int64(points[axis].rounded())) }
    }
}
