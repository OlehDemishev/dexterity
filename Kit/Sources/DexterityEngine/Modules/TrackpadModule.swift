import Foundation
import CoreGraphics
import DexterityCore

/// Whether a mouse button is down now (#55): a physical click while fingers press on the trackpad is no tap.
/// Read on the input thread; must be fast and never block.
protocol MouseButtonsReading: AnyObject {
    func anyButtonDown() -> Bool
}

/// The HID system's button state (CGEventSource): read-only, needs no permission, posts nothing. The left
/// button for a click, the right one for macOS's two-finger secondary click.
final class SystemMouseButtons: MouseButtonsReading {
    func anyButtonDown() -> Bool {
        CGEventSource.buttonState(.hidSystemState, button: .left) || CGEventSource.buttonState(.hidSystemState, button: .right)
    }
}

/// Trackpad and Magic Mouse gestures (spec: "Trackpad and Magic Mouse").
/// Frames arrive on the MultitouchSupport thread and are processed on the input thread (ADR-0006), one
/// touch session per device (#53). Magic Mouse touches go through the same recognizers as a trackpad's,
/// in a session of their own, until it has triggers of its own (#63).
final class TrackpadModule: TouchSourceModule {
    let id = "trackpad"
    var title: String { Loc.string("Trackpad & Magic Mouse", comment: "Module name in Settings → Modules. Use the macOS word for trackpad; Magic Mouse is a product name.") }
    let requiredPermissions: [Permission] = []
    private(set) var isRunning = false

    private let source: MultitouchSource
    /// Touched only on the input thread.
    private let sessions = TouchSessions(settings: GestureSettings())
    private var context: ModuleContext?
    /// Touched only on the input thread.
    private var recorder: TouchRecorder?
    /// The touch visualizer's check and where its updates go (#54, ADR-0037). Only while the visualizer is
    /// open; nil otherwise, and then reading it is all the visualizer costs per frame. Input thread only.
    private var watcher: (diagnostics: TouchDiagnostics, feed: TouchObserving)?
    /// Touch sessions the visualizer's checks have numbered so far: the next check goes on from here, so a
    /// number never names two touches (sleep, module restarts). Input thread only.
    private var sessionsSeen = 0
    /// The button state, read into frames only while `readsButtons` (#55).
    private let buttons: MouseButtonsReading
    /// A 1- or 2-finger tap or double tap is armed: frames need the button state. Input thread only.
    private var smallTapsArmed = false
    /// One-shot timers of taps that wait for a second one (GestureArbiter rule 9), by device. Input thread
    /// only; each is removed from the run loop when it fires, is replaced, or the waits are dropped.
    private var waitTimers: [Int?: CFRunLoopTimer] = [:]
    // What to arm. Main thread only; the sessions get a copy on the input thread.
    private var ruleTriggers = Set<Trigger>()
    private var gestureSettings = GestureSettings()
    private var recordingTriggers = false
    /// Only triggers that have rules (ADR-0005), or while recording a trigger every recordable one.
    private var armedTriggers: Set<Trigger> {
        recordingTriggers ? TriggerRecording.recordableTrackpadTriggers : ruleTriggers
    }

    /// Tests pass a source with a fake backend, so they never open a device, and may pass fake buttons.
    init(source: MultitouchSource = MultitouchSource(), buttons: MouseButtonsReading = SystemMouseButtons()) {
        self.source = source
        self.buttons = buttons
    }

    var deviceCount: Int { source.deviceCount }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        let input = context.inputThread
        let sessions = self.sessions
        source.onFrame = { [weak self] frame in
            input.perform { self?.handle(frame) }
        }
        // On main, from the source: before a new device's first frame, after a gone one left the router.
        source.onDevicesChanged = { [weak self] devices in
            // A gone device's slide ends here (ADR-0036).
            input.perform {
                self?.deliver(sessions.setDevices(devices))
                // A gone device's waiting tap went with its session (#55); so does its timer.
                self?.cancelWaits(except: Set(devices.map(\.id)))
                // A device gone mid-touch: the visualizer drops its fingers (#54).
                if let watcher = self?.watcher, let cleared = watcher.diagnostics.setDevices(devices) {
                    watcher.feed.post(cleared)
                }
            }
            self?.context?.statusChanged()
        }
        let triggers = armedTriggers
        let settings = gestureSettings
        input.perform { [weak self] in
            // The lift that ended the last session may have been lost while the module was stopped.
            self?.cancelWaits()
            self?.deliver(sessions.reset())
            self?.deliver(sessions.configure(activeTriggers: triggers, settings: settings))
            self?.smallTapsArmed = Self.armsSmallTaps(triggers)
        }
        source.start()
        isRunning = true
        context.statusChanged()
        return true
    }

    func stop() {
        // Tells the sessions that every device is gone: a frame still on its way is dropped.
        source.stop()
        source.onFrame = nil
        source.onDevicesChanged = nil
        // A slide under way ends with the module (the engine also lets go of the pointer, ADR-0036). The
        // touch visualizer's check goes too: a stopped module watches nothing (#54).
        if let input = context?.inputThread {
            let sessions = self.sessions
            input.perform { [weak self] in
                // A tap waiting for a second one dies with the module (#55).
                self?.cancelWaits()
                self?.deliver(sessions.reset())
                self?.dropWatcher()
            }
        }
        isRunning = false
        context?.statusChanged()
    }

    /// After sleep, devices have to be opened again. They come back with new numbers and fresh sessions:
    /// the lift that ended the last touch may have been lost during sleep.
    func restartDevices() {
        guard isRunning else { return }
        source.start()
        context?.statusChanged()
    }

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {
        ruleTriggers = index.activeTriggers(forModule: id)
        gestureSettings = settings.gestures
        applyConfiguration()
    }

    func setTriggerRecording(_ active: Bool) {
        guard active != recordingTriggers else { return }
        recordingTriggers = active
        applyConfiguration()
    }

    /// Before `start` there is no input thread yet; `start` applies the configuration then.
    /// Mid-gesture, a session stays silent until its fingers lift (GestureArbiter rule 4).
    private func applyConfiguration() {
        let triggers = armedTriggers
        let settings = gestureSettings
        let sessions = self.sessions
        context?.inputThread.perform { [weak self] in
            // Rules changed mid-slide: the slide ends (ADR-0036). A waiting tap is dropped (#55).
            self?.cancelWaits()
            self?.deliver(sessions.configure(activeTriggers: triggers, settings: settings))
            self?.smallTapsArmed = Self.armsSmallTaps(triggers)
            self?.watcher?.diagnostics.configure(realTriggers: triggers, settings: settings)
        }
    }

    /// A 1- or 2-finger tap or double tap is among the triggers.
    private static func armsSmallTaps(_ triggers: Set<Trigger>) -> Bool {
        triggers.contains { trigger in
            switch trigger {
            case .trackpadTap(let n, _), .trackpadDoubleTap(let n, _): return n <= 2
            default: return false
            }
        }
    }

    // MARK: - Double taps (#55, ADR-0039)

    /// Drops every tap that waits for a second one, without firing it: Pause, sleep (the engine calls this).
    /// Main thread; the work happens on the input thread.
    func dropWaitingTaps() {
        guard let input = context?.inputThread else { return }
        let sessions = self.sessions
        input.perform { [weak self] in
            self?.cancelWaits()
            sessions.dropWaitingTaps()
        }
    }

    /// Input thread. The timer of a device's waiting tap; the one before it, if any, goes.
    private func scheduleWait(device: Int?, token: Int, after delay: Double) {
        if let old = waitTimers.removeValue(forKey: device) { CFRunLoopTimerInvalidate(old) }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { [weak self] _ in
            self?.waitEnded(device: device, token: token)
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
        waitTimers[device] = timer
    }

    /// Input thread. Every wait timer goes; the sessions drop their waiting taps on their own (configure,
    /// reset, a gone device), so a timer could only find nothing anyway.
    private func cancelWaits() {
        for timer in waitTimers.values { CFRunLoopTimerInvalidate(timer) }
        waitTimers.removeAll()
    }

    /// Input thread. The timers of devices that are no longer present go (frames without a device keep theirs).
    private func cancelWaits(except present: Set<Int>) {
        for (device, timer) in waitTimers {
            guard let device, !present.contains(device) else { continue }
            CFRunLoopTimerInvalidate(timer)
            waitTimers[device] = nil
        }
    }

    /// Input thread. A wait ran out: the waiting tap fires, unless a new touch decides it.
    private func waitEnded(device: Int?, token: Int) {
        waitTimers[device] = nil
        let events = sessions.expireWaitingTap(device: device, token: token)
        for event in events {
            if case .resolved(let trigger) = event, let watcher {
                let fired = context?.fireExplained(trigger) ?? Fired(accepted: false, outcome: .unexplained)
                watcher.feed.post(watcher.diagnostics.lateTap(trigger, outcome: fired.outcome, device: device))
            } else if case .expired(let trigger) = event, let watcher {
                watcher.feed.post(watcher.diagnostics.expiredTap(trigger, device: device))
            } else {
                handle(event, device: device)
            }
        }
    }

    /// Whether a timer is waiting for a second tap. Input thread (tests).
    var waitingTimerCount: Int { waitTimers.count }

    // MARK: - Touch visualizer (#54, ADR-0037)

    /// Starts or stops sending updates to `feed`. Main thread. The real sessions are not touched: what is
    /// armed, what fires and what runs stay exactly as they are; the check runs in sessions of its own.
    func setTouchObserver(_ feed: TouchObserving?) {
        guard let input = context?.inputThread, isRunning else { return }
        let triggers = armedTriggers
        let settings = gestureSettings
        let sessions = self.sessions
        input.perform { [weak self] in
            guard let self else { return }
            guard let feed else {
                self.dropWatcher()
                return
            }
            if self.watcher?.feed === feed { return }
            self.dropWatcher()
            let diagnostics = TouchDiagnostics(settings: settings, sessionsBefore: self.sessionsSeen)
            diagnostics.configure(realTriggers: triggers, settings: settings)
            diagnostics.setDevices(sessions.devices.values.sorted { $0.id < $1.id })
            self.watcher = (diagnostics, feed)
        }
    }

    /// Input thread. Keeps the check's session count for the next one.
    private func dropWatcher() {
        if let watcher { sessionsSeen = watcher.diagnostics.sessionCount }
        watcher = nil
    }

    /// Whether the visualizer's check is running. Input thread (tests).
    var isWatching: Bool { watcher != nil }

    // MARK: - Recording (ADR-0007)

    func startRecording(label: String?) {
        context?.inputThread.perform { [weak self] in
            self?.recorder = TouchRecorder(label: label)
        }
    }

    func stopRecording() -> TouchRecording? {
        guard let input = context?.inputThread else { return nil }
        return input.performSync { [weak self] () -> TouchRecording? in
            defer { self?.recorder = nil }
            return self?.recorder?.finish(expected: nil)
        }
    }

    // MARK: - Input thread

    private func handle(_ incoming: TouchFrame) {
        // A late frame of a device that is gone is neither recorded nor recognized.
        guard let device = sessions.device(incoming.device) else { return }
        var frame = incoming
        // A click while the fingers press is no tap (#55): read the buttons only when something uses them.
        if !frame.touches.isEmpty, smallTapsArmed || recorder != nil || watcher != nil {
            frame.pressed = buttons.anyButtonDown()
        }
        recorder?.append(frame, device: device)
        if let watcher {
            handleWatched(frame, watcher: watcher)
            return
        }
        let context = self.context
        let events = sessions.processEvents(frame, shouldBegin: { trigger in
            context?.beginContinuous(trigger, device: frame.device) ?? false
        }, mayWait: { context?.mayWaitForDoubleTap($0) ?? false })
        for event in events {
            handle(event, device: frame.device)
        }
    }

    /// `handle` while the touch visualizer is open: the same calls in the same order, asking the engine also
    /// why (`fireExplained`), then the visualizer's check looks at the frame.
    private func handleWatched(_ frame: TouchFrame, watcher: (diagnostics: TouchDiagnostics, feed: TouchObserving)) {
        let context = self.context
        var real = TouchDiagnostics.Real()
        let events = sessions.processEvents(frame, shouldBegin: { trigger in
            let fired = context?.beginContinuousExplained(trigger, device: frame.device)
                ?? Fired(accepted: false, outcome: .unexplained)
            if fired.accepted {
                real.fired = (trigger, fired.outcome)
            } else {
                real.refused = (trigger, fired.outcome)
            }
            return fired.accepted
        }, mayWait: { context?.mayWaitForDoubleTap($0) ?? false })
        for event in events {
            switch event {
            case .fired(let trigger):
                let fired = context?.fireExplained(trigger) ?? Fired(accepted: false, outcome: .unexplained)
                if real.fired == nil { real.fired = (trigger, fired.outcome) }
            case .resolved(let trigger):
                // The tap of the touch before, that waited for a second one (#55).
                let fired = context?.fireExplained(trigger) ?? Fired(accepted: false, outcome: .unexplained)
                real.late = (trigger, fired.outcome)
            case .expired(let trigger):
                real.expired = trigger
            case .waiting:
                real.waiting = true
                handle(event, device: frame.device)
            default:
                handle(event, device: frame.device)
            }
        }
        watcher.feed.post(watcher.diagnostics.observe(frame, real: real))
    }

    private func deliver(_ events: [TouchSessions.DeviceEvent]) {
        for (device, event) in events {
            handle(event, device: device)
        }
    }

    private func handle(_ event: GestureEvent, device: Int?) {
        switch event {
        case .fired(let trigger), .resolved(let trigger):
            context?.fire(trigger)
        case .waiting(_, let token, let after):
            scheduleWait(device: device, token: token, after: after)
        case .expired:
            break  // a tap that waited ended without firing
        case .began:
            break  // `beginContinuous` already took it
        case .changed(_, let progress):
            context?.continuousChanged(device: device, progress: progress)
        case .ended:
            context?.continuousEnded(device: device)
        }
    }
}

/// Keyboard shortcuts and remaps (spec: "Keyboard"). Step 3 adds Hyper key, tap-hold, layers, snippets.
final class KeyboardModule: KeyTapModule {
    let id = "keyboard"
    var title: String { Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.") }
    let requiredPermissions: [Permission] = [.accessibility]
    private(set) var isRunning = false

    private let tap: KeyTapping
    /// nil: the real permissions (`missingPermissions`).
    private let permissionsGranted: (() -> Bool)?
    private var context: ModuleContext?
    private var appliedRemaps = false

    var tapActive: Bool { tap.isRunning }

    /// Tests pass a fake tap and permission, so they never install an event tap.
    init(tap: KeyTapping = KeyEventTap(), permissionsGranted: (() -> Bool)? = nil) {
        self.tap = tap
        self.permissionsGranted = permissionsGranted
    }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        guard permissionsGranted?() ?? missingPermissions.isEmpty else { return false }
        tap.onKey = { [weak self] combo in
            // Unmatched keys are never reported or logged: Dexterity is not a key logger (ADR-0015).
            self?.context?.fire(.keyboardShortcut(combo: combo), reportUnmatched: false) ?? false
        }
        let input = context.inputThread
        let tap = self.tap
        let started = input.performSync { tap.start(on: CFRunLoopGetCurrent()) }

        // Simple 1:1 remaps through hidutil. Option "hidRemaps" = JSON array of HIDKeyRemap. Does not wait;
        // a marker covers a crash before `stop` (HIDRemapController).
        let remaps = HIDRemapController.configuredRemaps(context.settings)
        if !remaps.isEmpty {
            context.hidRemaps.apply(remaps)
            appliedRemaps = true
        }

        isRunning = started
        context.statusChanged()
        return started
    }

    func stop() {
        if let input = context?.inputThread {
            let tap = self.tap
            input.performSync { tap.stop() }
        }
        if appliedRemaps {
            // Does not wait; Quit waits for it in `Engine.stop` (security audit F6).
            context?.hidRemaps.clear()
            appliedRemaps = false
        }
        isRunning = false
        context?.statusChanged()
    }
}
