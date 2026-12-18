import AppKit
import DexterityCore

/// One mouse event as the click handling sees it (#56, ADR-0040). Made from a `CGEvent` by `MouseEventTap`;
/// tests make them by hand, so no test posts or taps a real event.
struct MouseEvent {
    enum Kind: Equatable {
        case down, dragged, up
        /// The trackpad's pressure stage (NSEvent.stage): 1 a click, 2 a Force Click. Only while armed.
        case pressure(stage: Int)
    }

    var kind: Kind
    var button: ClickButton
    /// Where the pointer is, global points.
    var x: Double
    var y: Double
    /// Posted by Dexterity itself (`syntheticEventMarker`): never looked at.
    var synthetic = false
    /// Whether the window under the pointer is one of Dexterity's own (a window, the menu): asked only when a
    /// click would be kept back, because it may ask the window server (`OwnWindowChecking`).
    var isOverOwnWindow: () -> Bool = { false }
}

/// What `TrackpadModule` needs from a mouse tap. Tests pass a fake.
protocol MouseTapping: AnyObject {
    /// Return true to swallow the event. Called on the input thread; must be fast.
    var onEvent: ((MouseEvent) -> Bool)? { get set }
    var isRunning: Bool { get }
    /// Whether pressure events are tapped too (a Force Click rule is armed).
    var watchesPressure: Bool { get }
    /// Call on the thread that owns `runLoop`. False if the tap could not be made (no Accessibility).
    func start(on runLoop: CFRunLoop, pressure: Bool) -> Bool
    func stop()
}

/// Tells whether a window belongs to this process (#56): a click there is never kept back.
protocol OwnWindowChecking {
    func isOwnWindow(_ windowNumber: Int) -> Bool
}

/// Asks the window server who owns the window. One call per click that would be kept back, never per event.
struct WindowServerOwnWindows: OwnWindowChecking {
    func isOwnWindow(_ windowNumber: Int) -> Bool {
        guard windowNumber > 0 else { return false }
        let ids = [CGWindowID(windowNumber)] as CFArray
        guard let info = CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]],
              let pid = info.first?[kCGWindowOwnerPID as String] as? Int else { return false }
        return pid == Int(getpid())
    }
}

/// The mouse event tap of clicks (#56, ADR-0040). Like `KeyEventTap`: a session tap at the head, on the input
/// thread's run loop (ADR-0006), so it shares the thread with the touch frames and reads what they showed
/// without a lock. It sees the left and right buttons' downs, drags and ups, and the pressure events only while
/// a Force Click rule is armed. Never mouse moves, scrolls or other buttons. Needs Accessibility; without it
/// `tapCreate` returns nil and every click goes on as usual.
final class MouseEventTap: MouseTapping {
    var onEvent: ((MouseEvent) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private let ownWindows: OwnWindowChecking
    private(set) var watchesPressure = false

    var isRunning: Bool { tap != nil }

    init(ownWindows: OwnWindowChecking = WindowServerOwnWindows()) {
        self.ownWindows = ownWindows
    }

    /// NSEvent.EventType.pressure; CGEventType has no name for it.
    static let pressureType: UInt32 = 34

    func start(on runLoop: CFRunLoop, pressure: Bool) -> Bool {
        if tap != nil, pressure == watchesPressure { return true }
        stop()
        var mask: CGEventMask = 0
        for type: CGEventType in [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                  .leftMouseDragged, .rightMouseDragged] {
            mask |= CGEventMask(1) << CGEventMask(type.rawValue)
        }
        if pressure { mask |= CGEventMask(1) << CGEventMask(Self.pressureType) }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: mouseTapCallback,
            userInfo: userInfo
        ) else {
            dexLog("Dexterity: could not create the click tap (Accessibility not granted?)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(runLoop, source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        self.runLoop = runLoop
        watchesPressure = pressure
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source, let runLoop {
            CFRunLoopRemoveSource(runLoop, source, .defaultMode)
        }
        tap = nil
        source = nil
        runLoop = nil
        watchesPressure = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS turns off a tap whose callback is slow, or on user input such as Secure Input; switch it back
        // on. Events that passed meanwhile went on as usual; a press whose up was missed is closed by the
        // module's watchdog (ADR-0040).
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard let mouse = Self.mouseEvent(type: type, event: event, ownWindows: ownWindows) else {
            return Unmanaged.passUnretained(event)
        }
        return onEvent?(mouse) == true ? nil : Unmanaged.passUnretained(event)
    }

    /// The event as `MouseEvent`, or nil for one the clicks do not handle.
    private static func mouseEvent(type: CGEventType, event: CGEvent, ownWindows: OwnWindowChecking) -> MouseEvent? {
        let kind: MouseEvent.Kind
        let button: ClickButton
        switch type {
        case .leftMouseDown: (kind, button) = (.down, .left)
        case .leftMouseUp: (kind, button) = (.up, .left)
        case .leftMouseDragged: (kind, button) = (.dragged, .left)
        case .rightMouseDown: (kind, button) = (.down, .right)
        case .rightMouseUp: (kind, button) = (.up, .right)
        case .rightMouseDragged: (kind, button) = (.dragged, .right)
        default:
            guard type.rawValue == pressureType, let stage = NSEvent(cgEvent: event)?.stage else { return nil }
            (kind, button) = (.pressure(stage: stage), .left)
        }
        let location = event.location
        let window = Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointer))
        return MouseEvent(
            kind: kind, button: button, x: Double(location.x), y: Double(location.y),
            synthetic: event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker,
            isOverOwnWindow: { ownWindows.isOwnWindow(window) }
        )
    }
}

private func mouseTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<MouseEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}

/// Posts a middle click at the pointer (#56): button 2 down and up, marked as Dexterity's own. Behind a
/// protocol so tests never post one.
protocol MiddleClickPosting {
    /// False if the events could not be made.
    @discardableResult
    func postMiddleClick() -> Bool
}

/// Posts through the HID event tap, like `KeySender`.
struct SystemMiddleClick: MiddleClickPosting {
    func postMiddleClick() -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        // Where the pointer is now.
        let location = CGEvent(source: nil)?.location ?? .zero
        // Both first, then post: a button that went down must come up.
        let events = [CGEventType.otherMouseDown, .otherMouseUp].compactMap {
            CGEvent(mouseEventSource: source, mouseType: $0, mouseCursorPosition: location, mouseButton: .center)
        }
        guard events.count == 2 else { return false }
        for event in events {
            event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            // A single click: apps that look at the click count (browsers) see one.
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
        return true
    }
}

/// Runs the Middle click action on the actions queue (#56). Never on the input thread: the executor's queue.
final class MouseActionHandler: ActionHandler {
    private let poster: MiddleClickPosting

    init(poster: MiddleClickPosting = SystemMiddleClick()) {
        self.poster = poster
    }

    func handles(_ action: Action) -> Bool {
        if case .middleClick = action { return true }
        return false
    }

    func perform(_ action: Action) {
        guard case .middleClick = action else { return }
        if !poster.postMiddleClick() { dexLog("Dexterity: could not make a middle click") }
    }
}
