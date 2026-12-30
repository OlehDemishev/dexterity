import CoreGraphics
import DexterityCore
import Foundation

/// The key events the switcher looks at. Tests pass a fake, so no test taps or posts a key.
protocol SwitcherKeyTapping: AnyObject {
    /// True keeps the event from the apps. Must be quick.
    var onEvent: ((SwitcherMachine.Event) -> Bool)? { get set }
    /// macOS turned the tap off: events were missed.
    var onGap: (() -> Void)? { get set }
    /// Call on the thread that owns `runLoop`. False without Accessibility.
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
}

/// Sees nothing: the default outside `EngineDependencies.live`.
final class NoSwitcherKeyTap: SwitcherKeyTapping {
    var onEvent: ((SwitcherMachine.Event) -> Bool)?
    var onGap: (() -> Void)?
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
}

/// The switcher of windows on its own shortcut (ADR-0066 point 4). The keys are read by its own tap on its own thread;
/// windows are listed and raised on its own queue; the panel is the one of ADR-0044. Window titles are never logged.
final class WindowSwitcherController {
    struct Environment {
        /// False while paused, asleep, with an excluded app in front and so on.
        var mayOpen: () -> Bool = { false }
        var frontAppOnly: () -> Bool = { false }
        /// The newest state of the panel. Called on the queue.
        var panel: (WindowSwitchPanelState) -> Void = { _ in }
        /// Which of the four modifiers are down now, to notice a release that was missed.
        var held: () -> Set<KeyModifier>? = { nil }
    }

    /// A list ready later than this after the keys were let go is dropped: a late switch is worse than none.
    static let lateAfterRelease: TimeInterval = 1.0

    private let tap: SwitcherKeyTapping
    private let windows: WindowListing
    private let environment: Environment
    private let queue = DispatchQueue(label: "app.dexterity.switcher", qos: .userInteractive)

    // Main thread.
    private var thread: InputThread?

    private let lock = NSLock()
    private var machine = SwitcherMachine()
    private var shortcut = SwitcherShortcut.off

    // The queue.
    private var token: UInt64 = 1 << 62
    private var list: [WindowSwitchEntry]?
    private var steps = 0
    private var open = false
    private var releasedAt: DispatchTime?

    init(tap: SwitcherKeyTapping, windows: WindowListing, environment: Environment) {
        self.tap = tap
        self.windows = windows
        self.environment = environment
        tap.onEvent = { [weak self] event in self?.handle(event) ?? false }
        tap.onGap = { [weak self] in self?.end() }
    }

    /// Main thread.
    func configure(_ next: SwitcherShortcut) {
        let effect = lock.withLock { () -> SwitcherMachine.Effect? in
            shortcut = next
            return machine.setShortcut(next)
        }
        run(effect)
        if next == .off {
            guard let thread else { return }
            thread.performSync { [tap] in tap.stop() }
            thread.cancel()
            self.thread = nil
        } else if thread == nil {
            let thread = InputThread()
            thread.name = "app.dexterity.switcher"
            thread.startAndWait()
            guard thread.performSync({ [tap] in tap.start(on: CFRunLoopGetCurrent()) }) else {
                thread.cancel()
                return
            }
            self.thread = thread
        }
    }

    /// Pause, sleep, Quit: closes without picking.
    func end() {
        run(lock.withLock { machine.end() })
    }

    /// The queue has done what there was. Tests only.
    func flush() { queue.sync {} }

    private func handle(_ event: SwitcherMachine.Event) -> Bool {
        var may = false
        // Asked only for a press that could open it.
        if case .down = event { may = environment.mayOpen() }
        let answer = lock.withLock { machine.handle(event, mayOpen: may) }
        run(answer.effect)
        return answer.swallow
    }

    private func run(_ effect: SwitcherMachine.Effect?) {
        guard let effect else { return }
        queue.async { [weak self] in self?.perform(effect) }
    }

    // MARK: - The queue

    private func perform(_ effect: SwitcherMachine.Effect) {
        switch effect {
        case .open(let step):
            finish()
            token += 1
            open = true
            steps = step
            releasedAt = nil
            var entries = windows.list(token: token)
            if environment.frontAppOnly(), let front = entries.first?.pid { entries.removeAll { $0.pid != front } }
            list = entries
            // What was pressed or let go while the list was made is queued behind this and comes next.
            queue.async { [weak self, token] in self?.show(token) }
            watch(token)
        case .step(let step):
            steps += step
            show(token)
        case .pick:
            releasedAt = .now()
            let current = token
            queue.async { [weak self] in self?.pick(current) }
        case .cancel:
            finish()
        }
    }

    private var selected: Int {
        guard let count = list?.count, count > 0 else { return 0 }
        return ((steps % count) + count) % count
    }

    private func show(_ shown: UInt64) {
        guard open, shown == token, releasedAt == nil, let list else { return }
        environment.panel(.open(windows: list, selected: selected, axis: .horizontal))
    }

    private func pick(_ picked: UInt64) {
        guard open, picked == token, let list else { return }
        let late = releasedAt.map { Double(DispatchTime.now().uptimeNanoseconds - $0.uptimeNanoseconds) / 1e9 } ?? 0
        if late < Self.lateAfterRelease, list.indices.contains(selected) {
            _ = windows.raise(list[selected], token: token)
        }
        finish()
    }

    private func finish() {
        guard open else { return }
        open = false
        list = nil
        windows.forget(token: token)
        environment.panel(.closed)
    }

    /// While it is open: a release the tap did not see (Secure Input) or a pause ends it.
    private func watch(_ watched: UInt64) {
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.open, watched == self.token else { return }
            let needed = self.lock.withLock { self.shortcut.modifiers }
            if !self.environment.mayOpen() || self.environment.held().map({ !$0.isSuperset(of: needed) }) == true {
                self.end()
            }
            self.watch(watched)
        }
    }
}

/// The real tap: key-downs, key-ups and modifier changes, at the head of the session's events.
final class SwitcherKeyTap: SwitcherKeyTapping {
    var onEvent: ((SwitcherMachine.Event) -> Bool)?
    var onGap: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | CGEventMask(1) << CGEventMask($1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                return Unmanaged<SwitcherKeyTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type, event)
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

    static func held(_ flags: CGEventFlags) -> Set<KeyModifier> {
        var held: Set<KeyModifier> = []
        for (flag, modifier) in [(CGEventFlags.maskControl, KeyModifier.ctrl), (.maskAlternate, .opt),
                                 (.maskShift, .shift), (.maskCommand, .cmd)] where flags.contains(flag) {
            held.insert(modifier)
        }
        return held
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onGap?()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker { return Unmanaged.passUnretained(event) }
        let key = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let seen: SwitcherMachine.Event
        switch type {
        case .keyDown:
            seen = .down(key: key, held: Self.held(event.flags), repeats: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        case .keyUp: seen = .up(key: key)
        case .flagsChanged: seen = .modifiers(held: Self.held(event.flags))
        default: return Unmanaged.passUnretained(event)
        }
        return onEvent?(seen) == true ? nil : Unmanaged.passUnretained(event)
    }
}
