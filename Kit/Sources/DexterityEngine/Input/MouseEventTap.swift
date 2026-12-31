import AppKit
import DexterityCore

/// One mouse event as the click handling sees it (#56, ADR-0040). Made from a `CGEvent` by `MouseEventTap`
/// from documented CoreGraphics fields only (no AppKit on the input thread); tests make them by hand, so no
/// test posts or taps a real event.
struct MouseEvent {
    enum Kind: Equatable {
        case down, dragged, up
    }

    var kind: Kind
    var button: ClickButton
    /// Where the pointer is, global points.
    var x: Double
    var y: Double
    /// Posted by Dexterity itself (`syntheticEventMarker`): never looked at.
    var synthetic = false
    /// The windows the event names (`ClickWindows`); 0 where not known.
    var windows = ClickWindows()
    /// What a down event says about its source (`ClickOrigin`); nil for other events and in tests that do not
    /// care.
    var signals: MouseDownSignals?
    /// The modifier keys held, of the four a shortcut has.
    var modifiers: Set<KeyModifier> = []
}

/// What `TrackpadModule` needs from the click tap. Tests pass a fake. Everything is called on the input thread.
protocol MouseTapping: AnyObject {
    /// Return true to swallow the event. Must be fast.
    var onEvent: ((MouseEvent) -> Bool)? { get set }
    /// macOS turned the tap off (too slow, Secure Input): events were missed. Called before the tap is
    /// switched back on and before any later event.
    var onGap: (() -> Void)? { get set }
    var isRunning: Bool { get }
    /// Call on the thread that owns `runLoop`. False if the tap could not be made (no Accessibility).
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
}

/// The pressure stages of the trackpad, for Force Click (#56). Main thread only. Tests pass a fake.
protocol PressureTapping: AnyObject {
    /// The new stage (1 a click, 2 a Force Click) and how long ago it happened (seconds, by the event's own
    /// time: main may get to it late). Main thread.
    var onStage: ((_ stage: Int, _ age: Double) -> Void)? { get set }
    var isRunning: Bool { get }
    /// False if the tap could not be made.
    func start() -> Bool
    func stop()
}

/// The mouse event tap of clicks (#56, ADR-0040). Like `KeyEventTap`: a session tap at the head, on the input
/// thread's run loop (ADR-0006), so it shares the thread with the touch frames and reads what they showed
/// without a lock. It sees the left and right buttons' downs, drags and ups; never mouse moves, scrolls, other
/// buttons or pressure (`PressureEventTap`). Needs Accessibility; without it `tapCreate` returns nil and every
/// click goes on as usual. Reads only documented `CGEvent` fields: no AppKit here.
final class MouseEventTap: MouseTapping {
    var onEvent: ((MouseEvent) -> Bool)?
    var onGap: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    var isRunning: Bool { tap != nil }

    init() {}

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        var mask: CGEventMask = 0
        for type: CGEventType in [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                  .leftMouseDragged, .rightMouseDragged] {
            mask |= CGEventMask(1) << CGEventMask(type.rawValue)
        }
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
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS turns off a tap whose callback is slow, or on user input such as Secure Input. Events passed
        // meanwhile, so every press known from before is forgotten first (fail open), then the tap goes on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onGap?()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard let mouse = Self.mouseEvent(type: type, event: event) else {
            return Unmanaged.passUnretained(event)
        }
        return onEvent?(mouse) == true ? nil : Unmanaged.passUnretained(event)
    }

    /// The event as `MouseEvent`, or nil for one the clicks do not handle.
    static func mouseEvent(type: CGEventType, event: CGEvent) -> MouseEvent? {
        let kind: MouseEvent.Kind
        let button: ClickButton
        switch type {
        case .leftMouseDown: (kind, button) = (.down, .left)
        case .leftMouseUp: (kind, button) = (.up, .left)
        case .leftMouseDragged: (kind, button) = (.dragged, .left)
        case .rightMouseDown: (kind, button) = (.down, .right)
        case .rightMouseUp: (kind, button) = (.up, .right)
        case .rightMouseDragged: (kind, button) = (.dragged, .right)
        default: return nil
        }
        let location = event.location
        var modifiers: Set<KeyModifier> = []
        for (flag, modifier) in [(CGEventFlags.maskControl, KeyModifier.ctrl), (.maskAlternate, .opt),
                                 (.maskShift, .shift), (.maskCommand, .cmd)] where event.flags.contains(flag) {
            modifiers.insert(modifier)
        }
        return MouseEvent(
            kind: kind, button: button, x: Double(location.x), y: Double(location.y),
            synthetic: event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker,
            windows: ClickWindows(
                underPointer: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointer)),
                handling: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent))
            ),
            signals: kind == .down
                ? MouseDownSignals(subtype: event.getIntegerValueField(.mouseEventSubtype))
                : nil,
            modifiers: modifiers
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

/// The pressure events of the trackpad (#56, ADR-0040): a listen-only tap on the **main** run loop, so the
/// stage can be read with AppKit (`NSEvent.stage`), which is only allowed there. It never swallows anything
/// (a Force Click never does), so it needs no place at the head. It exists only while a Force Click rule is
/// armed and the trackpad module runs. The stage goes to the input thread through `onStage`.
final class PressureEventTap: PressureTapping {
    var onStage: ((_ stage: Int, _ age: Double) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var lastStage = 0

    var isRunning: Bool { tap != nil }

    /// NSEvent.EventType.pressure; CGEventType has no name for it.
    static let pressureType: UInt32 = 34

    init() {}

    func start() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        if tap != nil { return true }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1) << CGEventMask(Self.pressureType),
            callback: pressureTapCallback,
            userInfo: userInfo
        ) else {
            dexLog("Dexterity: could not create the pressure tap (Force Click)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        gap()
        return true
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        gap()
    }

    func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            gap()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        // Main thread: AppKit is allowed here.
        guard type.rawValue == Self.pressureType, let pressure = NSEvent(cgEvent: event) else { return }
        receive(stage: pressure.stage,
                age: Self.age(eventTimestamp: pressure.timestamp, now: ProcessInfo.processInfo.systemUptime))
    }

    /// How long ago an event happened. `NSEvent.timestamp` and `systemUptime` are both seconds since startup on
    /// the same clock (uptime, not counting sleep); only their difference is used, so the module may keep its
    /// own clock. A negative difference (the clocks do not agree after all) counts as no delay: the stage is
    /// then stamped when main got to it, as before.
    static func age(eventTimestamp: Double, now: Double) -> Double {
        max(0, now - eventTimestamp)
    }

    /// Main thread. Passes on changes of stage only.
    func receive(stage: Int, age: Double = 0) {
        guard stage != lastStage else { return }
        lastStage = stage
        onStage?(stage, age)
    }

    /// Main thread. Stages were missed (the tap was off or disabled): the last one is not known any more, so the
    /// next stage counts as a change, a Force Click included.
    func gap() {
        lastStage = 0
    }
}

private func pressureTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let userInfo {
        Unmanaged<PressureEventTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}

/// Dexterity's own windows and menus, kept current on main from window and menu notifications (#56). The
/// mouse tap reads the snapshot; it never asks the window server.
protocol OwnUIWatching: AnyObject {
    /// Main thread. `publish` gets every new snapshot, on main.
    func start(publish: @escaping (OwnUISnapshot) -> Void)
    func stop()
}

/// Publishes nothing: the default outside `EngineDependencies.live`.
final class NoOwnUI: OwnUIWatching {
    func start(publish: @escaping (OwnUISnapshot) -> Void) {}
    func stop() {}
}

/// The live watcher: the app's visible windows after every pass of the event loop
/// (`NSApplication.didUpdateNotification`, sent only when the app handled something, so an idle menu bar app
/// costs nothing) and when a window closes, and the menus being tracked (`NSMenu.didBeginTracking` /
/// `didEndTracking`). Publishes changes, always at the start, and an empty snapshot at the stop.
/// Main thread only: the notifications are observed with `queue: nil`, and are posted on main.
final class OwnUIMonitor: OwnUIWatching {
    private var observers: [NSObjectProtocol] = []
    private var snapshot = OwnUISnapshot()
    private var publish: ((OwnUISnapshot) -> Void)?

    func start(publish: @escaping (OwnUISnapshot) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        stop()
        self.publish = publish
        let center = NotificationCenter.default
        // `queue: nil`: these are posted on main, so the snapshot changes at once, and no queued block can run
        // after the observers were removed.
        observers = [
            center.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: nil) { [weak self] _ in
                self?.refreshWindows()
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil) { [weak self] note in
                self?.refreshWindows(closing: (note.object as? NSWindow)?.windowNumber)
            },
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] _ in
                self?.menus(+1)
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] _ in
                self?.menus(-1)
            },
        ]
        // Always published at the start, even if it equals the last one: the engine's copy may be older.
        snapshot = currentWindows()
        publish(snapshot)
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        // The engine's copy must not keep "a menu is open" or a window number macOS may give to another app.
        snapshot = OwnUISnapshot()
        publish?(snapshot)
        publish = nil
    }

    private func currentWindows(closing: Int? = nil) -> OwnUISnapshot {
        let windows = Self.ownWindows(NSApplication.shared.windows.map {
            OwnWindow(number: $0.windowNumber, visible: $0.isVisible, ignoresMouse: $0.ignoresMouseEvents)
        }, closing: closing)
        return OwnUISnapshot(windows: windows, menusOpen: snapshot.menusOpen)
    }

    struct OwnWindow {
        var number: Int
        var visible: Bool
        var ignoresMouse: Bool
    }

    /// The window numbers that count as ours: visible, not closing, and taking the mouse. A click-through
    /// window of ours (the HUD) is left out, so a click under it on another app is judged by that app's window.
    static func ownWindows(_ windows: [OwnWindow], closing: Int?) -> Set<Int> {
        Set(windows.filter { $0.visible && !$0.ignoresMouse && $0.number != closing }.map(\.number))
    }

    private func refreshWindows(closing: Int? = nil) {
        guard Thread.isMainThread else { return }
        update(currentWindows(closing: closing))
    }

    private func menus(_ change: Int) {
        guard Thread.isMainThread else { return }
        update(OwnUISnapshot(windows: snapshot.windows, menusOpen: snapshot.menusOpen + change))
    }

    private func update(_ next: OwnUISnapshot) {
        guard next != snapshot else { return }
        snapshot = next
        publish?(next)
    }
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
