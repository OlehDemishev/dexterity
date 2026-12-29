import AppKit
import DexterityCore

/// Where the mouse keys' events go (#114, ADR-0061 part 1). The default (`NoMouseKeys`) does nothing and sees nothing, so a test
/// or a probe never moves the pointer or clicks; only `SystemMouseKeys` (`EngineDependencies.live`) is real. `start` and `stop`
/// are called on main, everything else on the driver's queue.
protocol MouseKeysBackend: AnyObject {
    func start()
    func stop()
    /// The screens, in global points with the origin at the top left of the main display: a snapshot taken on main.
    var screens: [CGRect] { get }
    /// The system's double-click time, read on main.
    var doubleClickTime: TimeInterval { get }
    func pointer() -> CGPoint?
    /// A movement; with `dragging`, a drag of that button, with the click count its down had.
    func move(to point: CGPoint, dx: Int, dy: Int, dragging: MouseKeyButton?, clickCount: Int, flags: KeyFlags)
    func button(_ button: MouseKeyButton, down: Bool, at point: CGPoint, clickCount: Int, flags: KeyFlags)
    /// Pixels; up and left are positive.
    func scroll(x: Int, y: Int, flags: KeyFlags)
}

final class NoMouseKeys: MouseKeysBackend {
    func start() {}
    func stop() {}
    var screens: [CGRect] { [] }
    var doubleClickTime: TimeInterval { 0 }
    func pointer() -> CGPoint? { nil }
    func move(to point: CGPoint, dx: Int, dy: Int, dragging: MouseKeyButton?, clickCount: Int, flags: KeyFlags) {}
    func button(_ button: MouseKeyButton, down: Bool, at point: CGPoint, clickCount: Int, flags: KeyFlags) {}
    func scroll(x: Int, y: Int, flags: KeyFlags) {}
}

/// Posts marked events (rule 8) with explicit flags at the HID tap.
final class SystemMouseKeys: MouseKeysBackend {
    private let snapshot = Atomic<(screens: [CGRect], doubleClick: TimeInterval)>(([], 0.5))
    private var observer: NSObjectProtocol?

    var screens: [CGRect] { snapshot.value.screens }
    var doubleClickTime: TimeInterval { snapshot.value.doubleClick }

    func start() {
        read()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.read() }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func read() {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return }
        snapshot.set((displays.prefix(Int(count)).map(CGDisplayBounds), NSEvent.doubleClickInterval))
    }

    func pointer() -> CGPoint? { CGEvent(source: nil)?.location }

    func move(to point: CGPoint, dx: Int, dy: Int, dragging: MouseKeyButton?, clickCount: Int, flags: KeyFlags) {
        Self.moveEvent(to: point, dx: dx, dy: dy, dragging: dragging, clickCount: clickCount, flags: flags)?.post(tap: .cghidEventTap)
    }

    func button(_ button: MouseKeyButton, down: Bool, at point: CGPoint, clickCount: Int, flags: KeyFlags) {
        Self.buttonEvent(button, down: down, at: point, clickCount: clickCount, flags: flags)?.post(tap: .cghidEventTap)
    }

    func scroll(x: Int, y: Int, flags: KeyFlags) {
        Self.scrollEvent(x: x, y: y, flags: flags)?.post(tap: .cghidEventTap)
    }

    // The events are made apart from being posted, so tests can read them.

    private static func source() -> CGEventSource? { CGEventSource(stateID: .hidSystemState) }

    private static func marked(_ event: CGEvent?, _ flags: KeyFlags) -> CGEvent? {
        event?.flags = CGEventFlags(rawValue: flags.rawValue)
        event?.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        return event
    }

    private static func cgButton(_ button: MouseKeyButton) -> CGMouseButton {
        switch button {
        case .left: return .left
        case .right: return .right
        case .middle: return .center
        }
    }

    static func moveEvent(to point: CGPoint, dx: Int, dy: Int, dragging: MouseKeyButton?, clickCount: Int, flags: KeyFlags) -> CGEvent? {
        let type: CGEventType
        switch dragging {
        case nil: type = .mouseMoved
        case .left: type = .leftMouseDragged
        case .right: type = .rightMouseDragged
        case .middle: type = .otherMouseDragged
        }
        let event = CGEvent(mouseEventSource: source(), mouseType: type, mouseCursorPosition: point,
                            mouseButton: cgButton(dragging ?? .left))
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        if dragging != nil { event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount)) }
        return marked(event, flags)
    }

    static func buttonEvent(_ button: MouseKeyButton, down: Bool, at point: CGPoint, clickCount: Int, flags: KeyFlags) -> CGEvent? {
        let type: CGEventType
        switch button {
        case .left: type = down ? .leftMouseDown : .leftMouseUp
        case .right: type = down ? .rightMouseDown : .rightMouseUp
        case .middle: type = down ? .otherMouseDown : .otherMouseUp
        }
        let event = CGEvent(mouseEventSource: source(), mouseType: type, mouseCursorPosition: point, mouseButton: cgButton(button))
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        return marked(event, flags)
    }

    static func scrollEvent(x: Int, y: Int, flags: KeyFlags) -> CGEvent? {
        marked(CGEvent(scrollWheelEvent2Source: source(), units: .pixel, wheelCount: 2, wheel1: Int32(clamping: y),
                       wheel2: Int32(clamping: x), wheel3: 0), flags)
    }
}

/// The ONE owner of the pointer's movement, scrolling and buttons for the mouse keys (#114): everything happens on its own queue,
/// so the input thread only hands over what began and ended and never waits. A button Dexterity holds down is as bad as a stuck
/// key: it goes up at the key's up, at every end (`endAll`), and by a watchdog of its own after `Timing.limit` at the latest,
/// whatever happens to the input thread. Letting go twice is safe. Nothing here is logged (ADR-0015).
final class MouseKeyDriver {
    struct Timing {
        /// Between two steps of a movement: 90 a second.
        var tick: TimeInterval = 1.0 / 90
        /// No button is held, and nothing moves or scrolls, longer than this: the up may have been lost.
        var limit: TimeInterval = 30
    }

    private let queue = DispatchQueue(label: "app.dexterity.mousekeys", qos: .userInteractive)
    private let backend: MouseKeysBackend
    private let timing: Timing
    private let now: () -> TimeInterval
    /// A slide holds the pointer (ADR-0036): it wins, the keys do not move the pointer meanwhile.
    private let pointerIsHeld: () -> Bool

    private var motion: PointerMotion
    private var buttons = MouseButtonState()
    /// What is on, with when it began.
    private var since: [MouseKeyTarget: TimeInterval] = [:]
    private var flags: KeyFlags = []
    private var mover: DispatchSourceTimer?
    private var watchdog: DispatchSourceTimer?
    private var lastTick: TimeInterval = 0
    /// Where the pointer was put last, and where each button went down (in case its place cannot be read at the up).
    private var lastPoint: CGPoint?
    private var downPoints: [MouseKeyButton: CGPoint] = [:]

    init(backend: MouseKeysBackend, speed: MouseKeySpeed, timing: Timing = Timing(),
         now: @escaping () -> TimeInterval, pointerIsHeld: @escaping () -> Bool = { false }) {
        self.backend = backend
        self.timing = timing
        self.now = now
        self.pointerIsHeld = pointerIsHeld
        motion = PointerMotion(speed: speed)
    }

    /// A driver that goes away lets go of everything.
    deinit {
        releaseEverything()
    }

    func apply(_ changes: [MouseKeyChange]) {
        guard !changes.isEmpty else { return }
        queue.async { [self] in
            for change in changes {
                switch change {
                case .began(let target, let flags):
                    self.flags = flags
                    begin(target)
                case .ended(let target, let flags):
                    self.flags = flags
                    end(target)
                case .modifiers(let flags):
                    self.flags = flags
                }
            }
            updateTimers()
        }
    }

    /// Every button up, nothing moves. Safe to call at any time and any number of times.
    func endAll() {
        queue.async { [self] in releaseEverything() }
    }

    /// Waits until everything asked before is done; false after `timeout`. For Quit and for tests.
    @discardableResult
    func waitUntilIdle(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// One step of the movement. The mover's timer calls it; tests call it with their own clock.
    func tick() {
        queue.sync { step() }
    }

    /// What the watchdog's timer does. Tests call it with their own clock.
    func checkWatchdog() {
        queue.sync { releaseOverdue() }
    }

    /// Whether a movement timer exists (tests).
    var isTicking: Bool { queue.sync { mover != nil } }
    var holdsNothing: Bool { queue.sync { since.isEmpty && buttons.held.isEmpty && !motion.isMoving } }

    // MARK: - On the queue

    private func releaseEverything() {
        // The last one pressed goes up first.
        for held in buttons.held.reversed() { releaseButton(held.button) }
        motion.releaseAll()
        since = [:]
        updateTimers()
    }

    private func begin(_ target: MouseKeyTarget) {
        guard since[target] == nil else { return }
        since[target] = now()
        if let button = target.button {
            guard let point = backend.pointer(),
                  let count = buttons.press(button, at: now(), x: point.x, y: point.y, doubleClickTime: backend.doubleClickTime)
            else { return }
            downPoints[button] = point
            backend.button(button, down: true, at: point, clickCount: count, flags: flags)
        } else {
            let wasMoving = motion.isMoving
            let nudge = motion.press(target)
            if !wasMoving, motion.isMoving {
                lastTick = now()
                lastPoint = nil
            }
            post(nudge)
        }
    }

    private func end(_ target: MouseKeyTarget) {
        guard since.removeValue(forKey: target) != nil else { return }
        if let button = target.button { releaseButton(button) } else { motion.release(target) }
        if !motion.movesPointer { lastPoint = nil }
    }

    private func releaseButton(_ button: MouseKeyButton) {
        guard let count = buttons.release(button) else { return }
        // Always posted: a button that went down must come up.
        let point = backend.pointer() ?? downPoints[button] ?? .zero
        downPoints[button] = nil
        backend.button(button, down: false, at: point, clickCount: count, flags: flags)
    }

    private func step() {
        let time = now()
        let step = motion.advance(time - lastTick)
        lastTick = time
        post(step)
        releaseOverdue()
    }

    private func post(_ step: PointerMotion.Step) {
        if step.scrolls { backend.scroll(x: step.scrollX, y: step.scrollY, flags: flags) }
        guard step.moves else { return }
        guard !pointerIsHeld() else {
            // The slide decides where the pointer is: nothing remembered here counts afterwards.
            lastPoint = nil
            return
        }
        guard let real = backend.pointer() else { return }
        // What was posted last may not be read back yet; farther off than this, somebody else moved the pointer.
        var from = real
        let tolerance = 20 + 3 * Double(max(abs(step.x), abs(step.y)))
        if let lastPoint, abs(lastPoint.x - real.x) <= tolerance, abs(lastPoint.y - real.y) <= tolerance { from = lastPoint }
        let to = ScreenClamp.clamp(CGPoint(x: from.x + CGFloat(step.x), y: from.y + CGFloat(step.y)), from: from,
                                   screens: backend.screens)
        lastPoint = to
        guard to != from else { return }
        let held = buttons.held.first
        backend.move(to: to, dx: Int((to.x - from.x).rounded()), dy: Int((to.y - from.y).rounded()),
                     dragging: held?.button, clickCount: held?.count ?? 0, flags: flags)
    }

    private func releaseOverdue() {
        let time = now()
        let overdue = since.filter { time - $0.value >= timing.limit }.keys
        for target in overdue { end(target) }
        if !overdue.isEmpty { updateTimers() }
    }

    /// The movement timer exists only while something moves or scrolls; the watchdog while anything is on.
    private func updateTimers() {
        if motion.isMoving {
            if mover == nil {
                let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
                timer.schedule(deadline: .now() + timing.tick, repeating: timing.tick, leeway: .milliseconds(1))
                timer.setEventHandler { [weak self] in self?.step() }
                mover = timer
                timer.resume()
            }
        } else {
            mover?.cancel()
            mover = nil
        }
        watchdog?.cancel()
        watchdog = nil
        guard let oldest = since.values.min() else { return }
        // Strict: macOS puts off other timers of an app in the background, here by up to 0.1 s.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        // Looked at again shortly if the clock says it is not time yet.
        timer.schedule(deadline: .now() + max(0, oldest + timing.limit - now()), repeating: min(max(timing.limit / 10, 0.05), 0.25))
        timer.setEventHandler { [weak self] in self?.releaseOverdue() }
        watchdog = timer
        timer.resume()
    }
}
