import AppKit
import CoreGraphics
import DexterityCore

/// Recording a macro in the engine (#114, ADR-0061 part 2): what the key tap and a listen-only tap hand over while a
/// recording runs, and only then. Nothing here changes an event, and nothing it sees is logged, put in the status or
/// kept beyond the steps the app is shown (ADR-0015).

/// Where the key tap hands the user's events while a macro is recorded. Input thread.
protocol MacroKeySink: AnyObject {
    /// True while recording: the event goes on to its app untouched and nothing else looks at it. False: the recording
    /// is over and the tap does what it always did.
    func heard(_ type: CGEventType, _ event: CGEvent) -> Bool
}

/// The listen-only tap for clicks (and media keys) that exists only while a macro is recorded. Everything is called on
/// the input thread. Tests pass a fake.
protocol MacroPointerTapping: AnyObject {
    var onEvent: ((CGEventType, CGEvent) -> Void)? { get set }
    /// A media key went down (`false`) or repeated (`true`); may be called on any thread.
    var onMediaKey: ((_ isRepeat: Bool) -> Void)? { get set }
    /// macOS disabled the tap.
    var onDisabled: (() -> Void)? { get set }
    var isRunning: Bool { get }
    /// Call on the thread that owns `runLoop`. False if the tap could not be made.
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
}

/// Makes no tap, so no recording starts. The default outside `EngineDependencies.live`.
final class NoMacroPointerTap: MacroPointerTapping {
    var onEvent: ((CGEventType, CGEvent) -> Void)?
    var onMediaKey: ((Bool) -> Void)?
    var onDisabled: (() -> Void)?
    var isRunning: Bool { false }
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
}

/// Button downs, drags and ups of every button, and the system's events of media keys. `listenOnly`: it can change
/// nothing and hold nothing back. The pointer moving and scrolling are not looked at.
final class MacroPointerTap: MacroPointerTapping {
    var onEvent: ((CGEventType, CGEvent) -> Void)?
    var onMediaKey: ((Bool) -> Void)?
    var onDisabled: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    var isRunning: Bool { tap != nil }

    /// `NSEvent.EventType.systemDefined`: media keys.
    static let systemDefined: UInt32 = 14
    static let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
                                       .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged]

    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        let mask = Self.types.reduce(CGEventMask(1) << CGEventMask(Self.systemDefined)) {
            $0 | CGEventMask(1) << CGEventMask($1.rawValue)
        }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: macroPointerCallback, userInfo: userInfo) else {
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

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onDisabled?()
        } else if type.rawValue == Self.systemDefined {
            // Which key it was can only be read through AppKit: not in the callback.
            guard let copy = event.copy() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let system = NSEvent(cgEvent: copy), system.subtype.rawValue == 8 else { return }
                let state = (system.data1 & 0xFF00) >> 8
                guard state == 0x0A else { return }
                self?.onMediaKey?(system.data1 & 1 == 1)
            }
        } else {
            onEvent?(type, event)
        }
    }
}

private func macroPointerCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                  userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let userInfo {
        Unmanaged<MacroPointerTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}

/// The one recording (#114): the pure `MacroRecorder` under a lock, its own timer that looks for the time limit, Secure
/// Input and the permission, and a queue of its own that asks for window frames. The limit holds even if main hangs:
/// the deadline is looked at by the timer and at every event.
final class MacroRecordingController: MacroKeySink {
    struct Environment {
        var now: () -> TimeInterval
        var secureInputIsOn: () -> Bool
        var isAccessibilityTrusted: () -> Bool
        var frontApp: () -> String?
        var ownBundleID: String?
        var excludedApps: () -> Set<String>
        var ownUI: () -> OwnUISnapshot
        /// The top left corner of the focused window of this app, as the macro player reads it.
        var windowOrigin: (String) -> CGPoint?
        var watchInterval: TimeInterval
    }

    /// The recording is over, whoever ended it. Once per recording, from any thread, outside the lock.
    var onEnded: (_ number: Int, _ reason: MacroRecordingEnd) -> Void = { _, _ in }

    private let environment: Environment
    private let lock = NSLock()
    private var machine: MacroRecorder?
    private var number = 0
    /// `onEnded` was called for this number.
    private var reported = true
    private var sign = MacroSignShown()
    private var timer: DispatchSourceTimer?
    private let timerQueue = DispatchQueue(label: "app.dexterity.macro-recording.timer")
    private let windowQueue = DispatchQueue(label: "app.dexterity.macro-recording.windows", qos: .userInitiated)

    init(environment: Environment) {
        self.environment = environment
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// The number of the recording under way; nil: none.
    var recordingNumber: Int? { locked { machine.map { $0.isOver ? nil : number } ?? nil } }
    var isRecording: Bool { recordingNumber != nil }

    /// Begins number `number + 1`, which the caller has already told the sign.
    var nextNumber: Int { locked { number + 1 } }

    func begin(origin: MacroOrigin, room: Int, sign: MacroSignShown) {
        locked {
            number += 1
            reported = false
            self.sign = sign
            machine = MacroRecorder(origin: origin, room: room, startedAt: environment.now())
            // Strict: macOS puts off other timers of an app in the background, here by up to 0.1 s.
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: timerQueue)
            timer.schedule(deadline: .now() + environment.watchInterval, repeating: environment.watchInterval)
            timer.setEventHandler { [weak self] in self?.watch() }
            self.timer = timer
            timer.resume()
        }
    }

    /// Ends the recording under way, if there is one. Any thread; safe to call twice.
    func end(_ reason: MacroRecordingEnd) {
        change { $0.finish(reason) }
    }

    /// What the sign shows; also one more look at the limits.
    func progress() -> MacroRecordingProgress? {
        watch()
        return locked { machine.flatMap { $0.isOver ? nil : $0.progress(now: environment.now()) } }
    }

    private func watch() {
        let secure = environment.secureInputIsOn()
        let trusted = environment.isAccessibilityTrusted()
        change { machine in
            if secure { machine.finish(.secureInput) }
            if !trusted { machine.finish(.noPermission) }
            machine.check(now: environment.now())
        }
    }

    /// Runs `body` on the recording under way and reports its end, once, if that was it.
    private func change(_ body: (inout MacroRecorder) -> Void) {
        let ended: (Int, MacroRecordingEnd)? = locked {
            guard var current = machine, !current.isOver else { return nil }
            body(&current)
            machine = current
            guard let reason = current.end, !reported else { return nil }
            reported = true
            timer?.cancel()
            timer = nil
            return (number, reason)
        }
        if let ended { onEnded(ended.0, ended.1) }
    }

    /// What recording `number` made, on main, after every window question asked for it has been answered. Forgets it:
    /// nothing is kept here afterwards.
    func take(_ wanted: Int, done: @escaping (MacroRecording) -> Void) {
        windowQueue.async { [self] in
            let result: MacroRecording? = locked {
                guard wanted == number, let machine, machine.isOver else { return nil }
                self.machine = nil
                sign = MacroSignShown()
                return machine.result()
            }
            if let result { DispatchQueue.main.async { done(result) } }
        }
    }

    /// Recording `number` is forgotten, whether or not it ran to an end.
    func forget(_ wanted: Int) {
        locked {
            guard wanted == number else { return }
            machine = nil
            sign = MacroSignShown()
            reported = true
            timer?.cancel()
            timer = nil
        }
    }

    // MARK: - Keys (input thread)

    func heard(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard isRecording else { return false }
        let marker = event.getIntegerValueField(.eventSourceUserData)
        guard marker != syntheticEventMarker, marker != typingGivenBackMarker else { return true }
        // A password field: nothing of this key, and nothing after it.
        if environment.secureInputIsOn() {
            end(.secureInput)
            return false
        }
        guard type == .keyDown else { return true }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let time = eventTime(event)
        let app = environment.frontApp()
        // Dexterity's own windows and menus, and an unknown app, are never a step.
        guard let app, app != environment.ownBundleID, environment.ownUI().menusOpen == 0 else {
            change { $0.check(now: time) }
            return true
        }
        let excluded = environment.excludedApps().contains(app)
        // Fn on a key that does not have it by itself would be lost, and the key would do something else.
        let special = (72...74).contains(code)
            || (event.flags.contains(.maskSecondaryFn) && !KeySender.ownFlags(of: code).contains(.maskSecondaryFn))
        let combo = KeyCombo(keyCode: code, flags: event.flags)
        let pointer = event.location
        change { machine in
            if excluded {
                if !isRepeat { machine.excluded(time: time) }
            } else if special {
                machine.specialKey(isRepeat: isRepeat, time: time)
            } else {
                machine.key(combo, isRepeat: isRepeat, app: app, pointer: pointer, time: time)
            }
        }
        return true
    }

    // MARK: - The mouse (input thread; media keys from main)

    func mediaKey(isRepeat: Bool) {
        guard isRecording else { return }
        if environment.secureInputIsOn() { return end(.secureInput) }
        guard let app = environment.frontApp(), app != environment.ownBundleID, environment.ownUI().menusOpen == 0 else { return }
        let excluded = environment.excludedApps().contains(app)
        change { machine in
            if !excluded {
                machine.specialKey(isRepeat: isRepeat, time: environment.now())
            } else if !isRepeat {
                machine.excluded(time: environment.now())
            }
        }
    }

    func pointer(_ type: CGEventType, _ event: CGEvent) {
        guard isRecording, event.getIntegerValueField(.eventSourceUserData) != syntheticEventMarker else { return }
        if environment.secureInputIsOn() { return end(.secureInput) }
        let point = event.location
        let time = eventTime(event)
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        switch type {
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            change { $0.dragged(button, to: point) }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            change { $0.buttonUp(button, at: point, time: time) }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            buttonDown(button, at: point, event: event, time: time)
        default:
            break
        }
    }

    private func buttonDown(_ button: Int, at point: CGPoint, event: CGEvent, time: TimeInterval) {
        let windows = ClickWindows(
            underPointer: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointer)),
            handling: Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)))
        let own = environment.ownUI()
        let sign = locked { self.sign }
        let app = environment.frontApp()
        // A click on the sign (Stop) or on a window or menu of Dexterity's is never a step.
        guard let app, app != environment.ownBundleID, own.menusOpen == 0, !own.covers(windows), !sign.covers(point),
              !sign.windows.contains(windows.underPointer), !sign.windows.contains(windows.handling) else {
            change { $0.check(now: time) }
            return
        }
        if environment.excludedApps().contains(app) {
            change { $0.excluded(time: time) }
            return
        }
        let modified = !event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]).isEmpty
        let clickState = Int(event.getIntegerValueField(.mouseEventClickState))
        var ask: (number: Int, id: Int)?
        change { machine in
            if let id = machine.buttonDown(button, at: point, modified: modified, clickState: clickState, app: app,
                                           time: time) {
                ask = (number, id)
            }
        }
        guard let ask else { return }
        // Off the input thread: the app may be slow to answer. Asked at once, so as near to the press as can be.
        windowQueue.async { [weak self] in
            // Forgotten or begun again meanwhile: another recording's questions do not wait for this one.
            guard let self, self.locked({ ask.number == self.number && self.machine != nil }) else { return }
            let corner = self.environment.windowOrigin(app)
            self.locked {
                // Also after the end: the question belongs to the press.
                guard ask.number == self.number else { return }
                self.machine?.resolve(ask.id, origin: corner)
            }
        }
    }

    /// The event's own time, counted on the recording's clock: how late it arrives is taken off.
    private func eventTime(_ event: CGEvent) -> TimeInterval {
        let now = environment.now()
        let uptime = TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let tick = base.denom == 0 ? 1 : Double(base.numer) / Double(base.denom)
        guard let stamp = EventTimestamp.seconds(event.timestamp, now: uptime, nanosecondsPerTick: tick) else { return now }
        return now - max(0, uptime - stamp)
    }
}
