import Foundation
import CoreGraphics
import DexterityCore

/// Whether a mouse button is down now (#55): a physical click while fingers press on the trackpad is no tap.
/// Read on the input thread; must be fast and never block.
protocol MouseButtonsReading: AnyObject {
    func anyButtonDown() -> Bool
    /// One button, for the click watchdog (#56).
    func isDown(_ button: ClickButton) -> Bool
}

extension MouseButtonsReading {
    func isDown(_ button: ClickButton) -> Bool { anyButtonDown() }
}

/// The HID system's button state (CGEventSource): read-only, needs no permission, posts nothing. The left
/// button for a click, the right one for macOS's two-finger secondary click.
final class SystemMouseButtons: MouseButtonsReading {
    func anyButtonDown() -> Bool {
        CGEventSource.buttonState(.hidSystemState, button: .left) || CGEventSource.buttonState(.hidSystemState, button: .right)
    }

    func isDown(_ button: ClickButton) -> Bool {
        CGEventSource.buttonState(.hidSystemState, button: button == .left ? .left : .right)
    }
}

/// Which of the four modifier keys are held now (ADR-0046). Read on the input thread; must be fast and never block. Only
/// the four modifier flags: no key is seen, stored or logged.
protocol ModifierFlagsReading: AnyObject {
    func current() -> ModifierKeys
}

/// The HID system's flags (CGEventSource): read-only, needs no permission, posts nothing, and says nothing about any key
/// but Control, Option, Shift and Command.
final class SystemModifierFlags: ModifierFlagsReading {
    func current() -> ModifierKeys {
        let flags = CGEventSource.flagsState(.hidSystemState)
        var keys = ModifierKeys()
        if flags.contains(.maskControl) { keys.insert(.ctrl) }
        if flags.contains(.maskAlternate) { keys.insert(.opt) }
        if flags.contains(.maskShift) { keys.insert(.shift) }
        if flags.contains(.maskCommand) { keys.insert(.cmd) }
        return keys
    }
}

/// Reads nothing: the default outside `EngineDependencies.live`, so no test reads the real keyboard.
final class NoModifierFlags: ModifierFlagsReading {
    func current() -> ModifierKeys { [] }
}

/// Never taps anything: the default outside `EngineDependencies.live`, so no test installs a real event tap.
final class NoMouseTap: MouseTapping {
    var onEvent: ((MouseEvent) -> Bool)?
    var onGap: (() -> Void)?
    var isRunning: Bool { false }
    func start(on runLoop: CFRunLoop) -> Bool { false }
    func stop() {}
}

/// Never taps pressure: the default outside `EngineDependencies.live`.
final class NoPressureTap: PressureTapping {
    var onStage: ((_ stage: Int, _ age: Double) -> Void)?
    var isRunning: Bool { false }
    func start() -> Bool { false }
    func stop() {}
}

/// Trackpad and Magic Mouse gestures (spec: "Trackpad and Magic Mouse").
/// Frames arrive on the MultitouchSupport thread and are processed on the input thread (ADR-0006), one
/// touch session per device (#53). Magic Mouse touches go through the same recognizers as a trackpad's,
/// in a session of their own, until it has triggers of its own (#63).
final class TrackpadModule: TouchSourceModule {
    let id = "trackpad"
    var title: String { Loc.string("Trackpad & Magic Mouse", comment: "Module name, in a tile of the Overview. Use the macOS word for trackpad; Magic Mouse is a product name.") }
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
    /// The modifier keys, read into frames only while a shape rule that begins with keys is armed (ADR-0046); nothing for the visualizer alone.
    private let modifierFlags: ModifierFlagsReading
    /// A drawn shape that begins with keys held is armed: frames need the modifier keys. Input thread only.
    private var shapeKeysArmed = false
    /// Any drawn shape that can run is armed: frames need the button state, so a drag is never a drawing. Input thread only.
    private var shapesArmed = false
    /// A trigger is being recorded: every recordable gesture is armed, whatever the rules say now (#132). Input thread only.
    private var armsForRecording = false
    /// A 1- or 2-finger tap or double tap, a hold or a tap beside resting fingers is armed: frames need the
    /// button state. Input thread only.
    private var smallTapsArmed = false
    /// One-shot timers of taps that wait for a second one (GestureArbiter rule 9), by device. Input thread
    /// only; each is removed from the run loop when it fires, is replaced, or the waits are dropped.
    private var waitTimers: [Int?: CFRunLoopTimer] = [:]
    /// One-shot timers of fingers resting for a hold (GestureArbiter rule 12, #57), by device. Input thread only;
    /// removed with the wait timers, every way those go.
    private var holdTimers: [Int?: CFRunLoopTimer] = [:]
    // What to arm. Main thread only; the sessions get a copy on the input thread.
    private var ruleTriggers = Set<Trigger>()
    /// The known drawn shapes (ADR-0046); the sessions get a copy on the input thread.
    private var shapes = ShapeLibrary.readyMade
    /// A new shape is being recorded (ADR-0046). Main thread; nothing is armed for rules meanwhile.
    private var recordingShape = false
    /// The number of the recording being served (the engine's), or nil. Main thread.
    private var recordingNumber: Int?
    /// Looks at every touch while a shape is recorded. Input thread only; nil when not recording.
    private var capture: ShapeCapture?
    /// The recording `capture` serves, the time of the last live drawing posted, and whether one is on the sheet now.
    private var captureNumber = 0
    private var lastLivePost = -1.0
    private var liveShown = false
    private var gestureSettings = GestureSettings()
    private var recordingTriggers = false
    /// What a step of the gesture check arms in the visualizer's check, on top of the rules (#79, ADR-0045). Main
    /// thread. Only ever passed to `TouchDiagnostics`: never to the real sessions, the clicks or the buttons.
    private var checkTriggers = Set<Trigger>()
    /// Only triggers that have rules (ADR-0005), or while recording a trigger every recordable one.
    private var armedTriggers: Set<Trigger> {
        if recordingShape { return [] }
        return recordingTriggers ? TriggerRecording.recordableTrackpadTriggers : ruleTriggers
    }

    // Clicks (#56, ADR-0040). Input thread only, except `clickArming`, which main sets and copies over.
    /// The mouse tap of clicks. Installed only while a click or Force Click rule is armed and the module runs.
    private let mouseTap: MouseTapping
    /// The pressure tap of Force Clicks, on main. Installed only while a Force Click rule is armed and the
    /// module runs (main thread state).
    private let pressureTap: PressureTapping
    /// What each trackpad's newest frame showed, for the button that goes down.
    private let clickTouches = ClickTouchTracker()
    /// The presses of the buttons: a swallowed down's up is swallowed, a down that went on has its up go on.
    private let presses = ClickPresses()
    /// The monotonic clock of the input thread (seconds): when a frame came, when a button went down.
    private let now: () -> Double
    /// Finger counts of click and Force Click rules, with the most precise zone they use; whether a Force Click
    /// rule is armed. Main thread; the input thread gets a copy (`armedClicks`).
    private var clickArming = ClickArming()
    /// The copy on the input thread. `wanted` false: the tap only stays for a swallowed press's up.
    private var armedClicks = ClickArming()
    /// The gesture settings as the input thread has them (`gestureSettings` is main's).
    private var inputSettings = GestureSettings()
    /// While a press is held: looks at the buttons, so a press whose up was missed does not stay open.
    private var clickWatchdog: CFRunLoopTimer?

    /// Which clicks are armed (#56).
    struct ClickArming: Equatable {
        var precision: [Int: TapZone.Precision] = [:]
        var force = false
        /// The module runs and a click or Force Click rule is armed.
        var wanted = false

        init() {}

        init(_ triggers: Set<Trigger>) {
            for trigger in triggers {
                guard let fingers = trigger.clickFingers else { continue }
                precision[fingers] = max(precision[fingers] ?? .none, trigger.tapZone?.precision ?? .none)
                if trigger.isForceClick { force = true }
            }
        }
    }

    /// Tests pass a source with a fake backend, so they never open a device, and may pass fake buttons, a fake
    /// mouse tap and a clock. The default mouse tap taps nothing; `EngineDependencies.live` passes the real one.
    init(source: MultitouchSource = MultitouchSource(), buttons: MouseButtonsReading = SystemMouseButtons(),
         modifiers: ModifierFlagsReading = NoModifierFlags(), mouseTap: MouseTapping = NoMouseTap(), pressureTap: PressureTapping = NoPressureTap(),
         now: @escaping () -> Double = { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.source = source
        self.buttons = buttons
        self.modifierFlags = modifiers
        self.mouseTap = mouseTap
        self.pressureTap = pressureTap
        self.now = now
        // Set once, here: the input thread reads them from the tap's callback, and the tap may outlive a stop
        // of the module (a swallowed press keeps it), so they are never written while it could run.
        mouseTap.onEvent = { [weak self] event in self?.handleMouse(event) ?? false }
        mouseTap.onGap = { [weak self] in self?.clicksGap() }
        // Main → input thread: the stage is read with AppKit on main, used where the presses are.
        // Stamped with when it happened, in the module's clock: now minus the event's age. A stage that main got
        // to after its press ended cannot match the next press (`ClickPresses.pressure(stage:at:)`).
        pressureTap.onStage = { [weak self] stage, age in
            guard let self else { return }
            let time = self.now() - age
            self.context?.inputThread.perform { [weak self] in self?.pressureStage(stage, at: time) }
        }
    }

    var deviceCount: Int { source.deviceCount }

    /// The devices present now (main thread), for whether a Force Click can happen (#56).
    var devices: [TouchDevice] { source.devices }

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
                // A device that is gone takes a drawing it had under way (ADR-0046).
                self?.capture?.setDevices(devices)
                // A gone device's fingers can no longer press a click (#56).
                self?.clickTouches.keepDevices(Set(devices.map(\.id)))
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
        let library = shapes
        let recordingShape = self.recordingShape
        let recordingTriggers = self.recordingTriggers
        let number = recordingNumber ?? 0
        var clicks = recordingShape ? ClickArming() : clickArming
        clicks.wanted = !clicks.precision.isEmpty
        input.perform { [weak self] in
            // The lift that ended the last session may have been lost while the module was stopped.
            self?.cancelWaits()
            self?.deliver(sessions.reset())
            self?.deliver(sessions.configure(activeTriggers: triggers, settings: settings, shapes: library))
            self?.armsForRecording = recordingTriggers
            self?.smallTapsArmed = Self.armsSmallTaps(triggers)
            self?.shapeKeysArmed = Self.armsShapeKeys(triggers, shapes: library)
            self?.shapesArmed = Self.armsShapes(triggers, shapes: library)
            self?.setCapture(recordingShape, settings: settings, number: number)
            self?.clickTouches.reset()
            self?.inputSettings = settings
            self?.presses.settings = settings.clicks
            self?.armClicks(clicks)
        }
        source.start()
        isRunning = true
        syncPressureTap()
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
                self?.capture?.reset()
                self?.dropWatcher()
                // No new click is looked at; a swallowed press keeps the tap until its up (#56, ADR-0040).
                self?.clickTouches.reset()
                self?.armClicks(ClickArming())
            }
        }
        isRunning = false
        syncPressureTap()
        context?.statusChanged()
    }

    /// Main thread. The pressure tap is there only while the module runs and a Force Click rule is armed. A
    /// Force Click never swallows anything, so it can go at once.
    private func syncPressureTap() {
        let wanted = isRunning && clickArming.force
        if wanted, !pressureTap.isRunning {
            _ = pressureTap.start()
        } else if !wanted, pressureTap.isRunning {
            pressureTap.stop()
        }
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
        clickArming = ClickArming(ruleTriggers)
        gestureSettings = settings.gestures
        applyConfiguration()
    }

    /// The shapes changed (ADR-0046): the recognizers are rebuilt like for a change of rules, so a drawing under way is
    /// dropped, and so is a tap that waits. Nothing is rebuilt if the shapes are the same.
    func shapesDidChange(_ library: ShapeLibrary) {
        guard library != shapes else { return }
        shapes = library
        applyConfiguration()
    }

    /// A new shape is recorded while on (ADR-0046): no rule is armed, no click is kept back, every touch is looked at. The
    /// way back arms the rules again. Main thread.
    func setShapeRecording(_ number: Int?) {
        guard number != recordingNumber else { return }
        recordingNumber = number
        recordingShape = number != nil
        applyConfiguration()
    }

    /// Input thread. Starts or ends looking at touches for a new shape; a drawing half done is gone.
    private func setCapture(_ on: Bool, settings: GestureSettings, number: Int) {
        liveShown = false
        lastLivePost = -1
        captureNumber = number
        guard on else {
            capture = nil
            return
        }
        let looking = ShapeCapture(settings: settings)
        looking.setDevices(sessions.devices.values.sorted { $0.id < $1.id })
        capture = looking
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
        let check = checkTriggers
        let settings = gestureSettings
        let library = shapes
        let recordingShape = self.recordingShape
        let recordingTriggers = self.recordingTriggers
        let number = recordingNumber ?? 0
        let sessions = self.sessions
        // A new shape being recorded keeps every click: nothing is held back for a drawing.
        var clicks = recordingShape ? ClickArming() : clickArming
        clicks.wanted = isRunning && !clicks.precision.isEmpty
        syncPressureTap()
        context?.inputThread.perform { [weak self] in
            // Rules changed mid-slide: the slide ends (ADR-0036). A waiting tap is dropped (#55).
            self?.cancelWaits()
            self?.deliver(sessions.configure(activeTriggers: triggers, settings: settings, shapes: library))
            self?.armsForRecording = recordingTriggers
            self?.smallTapsArmed = Self.armsSmallTaps(triggers)
            self?.shapeKeysArmed = Self.armsShapeKeys(triggers, shapes: library)
            self?.shapesArmed = Self.armsShapes(triggers, shapes: library)
            self?.setCapture(recordingShape, settings: settings, number: number)
            self?.watcher?.diagnostics.configure(realTriggers: triggers, checkTriggers: check, settings: settings, shapes: library)
            // A press under way keeps what was decided at its down (#56): only new clicks see the new rules.
            self?.inputSettings = settings
            self?.presses.settings = settings.clicks
            self?.armClicks(clicks)
        }
    }

    /// A 1- or 2-finger tap or double tap is among the triggers, or a hold or a tap beside resting fingers
    /// (#57: a click is neither, and a tap beside resting fingers needs the button state as a small tap does).
    private static func armsSmallTaps(_ triggers: Set<Trigger>) -> Bool {
        triggers.contains { trigger in
            switch trigger {
            case .trackpadTap(let n, _), .trackpadDoubleTap(let n, _): return n <= 2
            case .trackpadHold, .trackpadTipTap: return true
            default: return false
            }
        }
    }

    /// A drawn shape that can run is among the triggers, in whatever way.
    private static func armsShapes(_ triggers: Set<Trigger>, shapes: ShapeLibrary) -> Bool {
        triggers.contains { trigger in
            guard let (shape, way) = trigger.shapeAndWay else { return false }
            return way.isValid && shapes.exists(shape)
        }
    }

    /// A drawn shape that begins with keys held is among the triggers (ADR-0046): only then are the modifier keys read.
    private static func armsShapeKeys(_ triggers: Set<Trigger>, shapes: ShapeLibrary) -> Bool {
        triggers.contains { trigger in
            guard let (shape, way) = trigger.shapeAndWay else { return false }
            return way.isValid && way.fingers == 1 && shapes.exists(shape)
        }
    }

    // MARK: - Double taps (#55, ADR-0039)

    /// Drops every tap that waits for a second one, without firing it: Pause, sleep (the engine calls this).
    /// Also every hold whose fingers rest and every tap beside resting fingers under way (#57): nothing of a touch
    /// that rested through the pause or the sleep fires after it. Main thread; the work happens on the input thread.
    func dropWaitingTaps() {
        guard let input = context?.inputThread else { return }
        let sessions = self.sessions
        input.perform { [weak self] in
            self?.cancelWaits()
            sessions.dropWaitingTaps()
            sessions.interruptRests()
            self?.watcher?.diagnostics.interruptRests()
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

    /// Input thread. Every wait timer and hold timer goes; the sessions drop their waiting taps and their holds
    /// on their own (configure, reset, a gone device, `interruptRests`), so a timer could only find nothing anyway.
    private func cancelWaits() {
        for timer in waitTimers.values { CFRunLoopTimerInvalidate(timer) }
        waitTimers.removeAll()
        for timer in holdTimers.values { CFRunLoopTimerInvalidate(timer) }
        holdTimers.removeAll()
    }

    /// Input thread. The timers of devices that are no longer present go (frames without a device keep theirs).
    private func cancelWaits(except present: Set<Int>) {
        for (device, timer) in waitTimers {
            guard let device, !present.contains(device) else { continue }
            CFRunLoopTimerInvalidate(timer)
            waitTimers[device] = nil
        }
        for (device, timer) in holdTimers {
            guard let device, !present.contains(device) else { continue }
            CFRunLoopTimerInvalidate(timer)
            holdTimers[device] = nil
        }
    }

    // MARK: - Holds (#57, ADR-0043)

    /// Input thread. The timer of a device's resting fingers; the one before it, if any, goes.
    private func scheduleHold(device: Int?, token: Int, after delay: Double) {
        if let old = holdTimers.removeValue(forKey: device) { CFRunLoopTimerInvalidate(old) }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { [weak self] _ in
            self?.holdTimeUp(device: device, token: token)
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
        holdTimers[device] = timer
    }

    /// Input thread. The fingers have rested the whole time: the session decides now, from what it has; the
    /// engine decides whether a rule runs (pause, sleep, the app in front, the approval), now too.
    private func holdTimeUp(device: Int?, token: Int) {
        holdTimers[device] = nil
        for event in sessions.holdTimeUp(device: device, token: token) {
            switch event {
            case .fired(let trigger) where watcher != nil:
                let fired = context?.fireExplained(trigger) ?? Fired(accepted: false, outcome: .unexplained)
                if let watcher { watcher.feed.post(watcher.diagnostics.holdFired(trigger, outcome: fired.outcome, device: device)) }
            case .resolved(let trigger) where watcher != nil:
                // The tap of the touch before, that waited for a second one: this touch is no second tap.
                let fired = context?.fireExplained(trigger) ?? Fired(accepted: false, outcome: .unexplained)
                if let watcher { watcher.feed.post(watcher.diagnostics.lateTap(trigger, outcome: fired.outcome, device: device)) }
            case .expired(let trigger) where watcher != nil:
                if let watcher { watcher.feed.post(watcher.diagnostics.expiredTap(trigger, device: device)) }
            default:
                handle(event, device: device)
            }
        }
    }

    /// Whether a timer is counting the rest of a hold. Input thread (tests).
    var holdTimerCount: Int { holdTimers.count }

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

    // MARK: - Clicks (#56, ADR-0040)

    /// Input thread. Arms the clicks: the tap goes on or goes. While a swallowed press waits for its up the tap
    /// stays, whatever is asked: that up must be swallowed too. It goes once the press ends (`pressEnded`).
    private func armClicks(_ arming: ClickArming) {
        armedClicks = arming
        if !arming.wanted { clickTouches.reset() }
        syncMouseTap()
    }

    /// Input thread. Puts the tap in the state `armedClicks` asks for, unless a swallowed press holds it. A
    /// tap that stops forgets every press: whatever happens while it is off is not seen (`clicksGap`).
    private func syncMouseTap() {
        if presses.holdsSwallowedPress, mouseTap.isRunning { return }
        if armedClicks.wanted {
            // Without Accessibility there is no tap: every click goes on as usual.
            if !mouseTap.isRunning { _ = mouseTap.start(on: CFRunLoopGetCurrent()) }
        } else if mouseTap.isRunning {
            mouseTap.stop()
            forgetPresses()
        }
    }

    /// Input thread. Events were missed (macOS disabled the tap: a slow callback, Secure Input): every press
    /// known from before is forgotten at once, before anything else is handled, so no later drag or up is
    /// matched to it. An up or a drag without a press goes on (ADR-0040).
    func clicksGap() {
        forgetPresses()
        syncMouseTap()
    }

    private func forgetPresses() {
        presses.forgetAll()
        endWatchdog()
    }

    /// Input thread. Takes the tap away at once, a swallowed press or not: Quit (`Engine.stop`), when the input
    /// thread is about to end and could serve no tap. The up of a press it swallowed then reaches the app; a
    /// lone up does nothing there, and no button is left down.
    func releaseMouseTap() {
        guard let input = context?.inputThread else { return }
        input.performSync { [weak self] in
            guard let self else { return }
            self.armedClicks = ClickArming()
            self.mouseTap.stop()
            self.forgetPresses()
        }
    }

    /// Input thread. One mouse event from the tap. Returns whether to swallow it. Decided at the down, once.
    private func handleMouse(_ event: MouseEvent) -> Bool {
        if event.synthetic { return false }
        switch event.kind {
        case .down:
            return clickWentDown(event)
        case .dragged:
            return presses.dragged(event.button, x: event.x, y: event.y)
        case .up:
            let wasDrag = presses.movedLikeADrag(event.button, x: event.x, y: event.y)
            let press = presses.presses[event.button]
            let (swallow, fire) = presses.up(event.button, x: event.x, y: event.y)
            if let fire {
                if let watcher {
                    let fired = context?.fireExplained(fire) ?? Fired(accepted: false, outcome: .unexplained)
                    let verdict: TouchVerdict = fired.outcome == .noRule ? .unarmed(fire, nil) : .handled(fire, fired.outcome)
                    watcher.feed.post(watcher.diagnostics.click(verdict, device: press?.device))
                } else {
                    context?.fire(fire)
                }
            } else if let press, press.plan == .passAndFireAtUp, wasDrag, !press.forceClickRan,
                      let trigger = press.trigger, let watcher {
                watcher.feed.post(watcher.diagnostics.click(.clickDragged(trigger), device: press.device))
            }
            pressEnded()
            return swallow
        }
    }

    /// Input thread. The trackpad's pressure stage, from the pressure tap on main. Fires the Force Click of the
    /// press that is held, once; never swallows anything.
    func pressureStage(_ stage: Int, at time: Double) {
        guard armedClicks.force, let (button, force) = presses.pressure(stage: stage, at: time) else { return }
        let device = presses.presses[button]?.device
        let ran: Bool
        if let watcher {
            let fired = context?.fireExplained(force) ?? Fired(accepted: false, outcome: .unexplained)
            ran = fired.accepted
            let verdict: TouchVerdict = fired.outcome == .noRule ? .unarmed(force, nil) : .handled(force, fired.outcome)
            watcher.feed.post(watcher.diagnostics.click(verdict, device: device))
        } else {
            ran = context?.fire(force) ?? false
        }
        // A Force Click that ran its rule is not also the click at the up.
        if ran { presses.forceClickRan(button) }
    }

    /// Input thread. A button went down: which fingers, which zone, what the engine decides. Fails open: when
    /// the fingers are unknown, the click may not be the trackpad's, no rule is armed for them, or anything
    /// says no, the click goes on.
    private func clickWentDown(_ event: MouseEvent) -> Bool {
        var trigger: Trigger?
        var device: Int?
        var decision = ClickDecision(plan: .pass, outcome: .unexplained)
        let time = now()
        // A second down for a button already held (two devices) is never decided: it goes on (`ClickPresses.down`).
        let alreadyHeld = presses.isHeld(event.button)
        let reading = armedClicks.wanted
            ? clickTouches.reading(at: time, maxAge: inputSettings.clicks.frameMaxAge)
            : .noFingerPressing
        switch reading {
        case .pressed(let touch):
            // Another mouse clicked while fingers rest on the trackpad: not the trackpad's click, left alone.
            guard ClickOrigin.isTrackpadClick(touch, signals: event.signals) else { break }
            device = touch.device?.id
            // Whatever comes of it, this touch clicked: no tap recognizer may take it as a tap.
            sessions.noteClick(device: touch.device?.id)
            if !alreadyHeld, let precision = armedClicks.precision[touch.fingers], let context {
                let click = touch.trigger(precision: precision, settings: inputSettings)
                trigger = click
                // The decision is the engine's, once, now.
                decision = context.clickDown(click, windows: event.windows, explain: watcher != nil)
                if let watcher {
                    let verdict: TouchVerdict?
                    switch (decision.plan, decision.outcome) {
                    case (.passAndFireAtUp, _): verdict = nil  // judged at the up
                    case (_, .noRule): verdict = .unarmed(click, nil)
                    case (_, .unexplained): verdict = nil
                    case (_, let outcome): verdict = .handled(click, outcome)
                    }
                    if let verdict { watcher.feed.post(watcher.diagnostics.click(verdict, device: touch.device?.id)) }
                }
            }
        case .unknown:
            if let watcher { watcher.feed.post(watcher.diagnostics.click(.clickFingersUnknown, device: nil)) }
        case .noFingerPressing:
            break
        }
        let swallow = presses.down(event.button, trigger: trigger, plan: decision.plan, x: event.x, y: event.y,
                                   device: device, at: time)
        startWatchdog()
        return swallow
    }

    /// Input thread. A press ended (its up, or the watchdog): the watchdog and a tap kept only for it may go.
    private func pressEnded() {
        if presses.isIdle { endWatchdog() }
        syncMouseTap()
    }

    /// Input thread. While a press is held, looks at the buttons every `watchdogInterval`: a press whose button
    /// is up lost its up (the tap was off for a moment) and is closed, firing nothing. Needs no event and no frame.
    private func startWatchdog() {
        guard clickWatchdog == nil else { return }
        let interval = inputSettings.clicks.watchdogInterval
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + interval, interval, 0, 0) { [weak self] _ in
            self?.watchdogFired()
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
        clickWatchdog = timer
    }

    private func endWatchdog() {
        if let clickWatchdog { CFRunLoopTimerInvalidate(clickWatchdog) }
        clickWatchdog = nil
    }

    /// Input thread (tests call it directly, as the timer would).
    func watchdogFired() {
        let buttons = self.buttons
        presses.expire { buttons.isDown($0) }
        pressEnded()
    }

    /// Input thread (tests): whether the mouse tap is on, and whether a press is held.
    var clickTapRunning: Bool { mouseTap.isRunning }
    var heldPresses: Int { presses.presses.count }
    var clickWatchdogRunning: Bool { clickWatchdog != nil }

    // MARK: - Touch visualizer (#54, ADR-0037)

    /// Starts or stops sending updates to `feed`. Main thread. The real sessions are not touched: what is
    /// armed, what fires and what runs stay exactly as they are; the check runs in sessions of its own.
    func setTouchObserver(_ feed: TouchObserving?) {
        guard let input = context?.inputThread, isRunning else { return }
        let triggers = armedTriggers
        let check = checkTriggers
        let settings = gestureSettings
        let library = shapes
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
            diagnostics.configure(realTriggers: triggers, checkTriggers: check, settings: settings, shapes: library)
            diagnostics.setDevices(sessions.devices.values.sorted { $0.id < $1.id })
            self.watcher = (diagnostics, feed)
        }
    }

    /// The gesture check's step (#79, ADR-0045): the visualizer's check arms `triggers` on top of the rules. Main
    /// thread. The real sessions, `smallTapsArmed` (the button reading of the real path), the clicks and the mouse
    /// tap are left exactly as the rules set them; only `TouchDiagnostics` hears of it, as `configure` does.
    func setCheckTriggers(_ triggers: Set<Trigger>) {
        guard triggers != checkTriggers else { return }
        checkTriggers = triggers
        guard isRunning, let input = context?.inputThread else { return }
        let real = armedTriggers
        let settings = gestureSettings
        let library = shapes
        input.perform { [weak self] in
            self?.watcher?.diagnostics.configure(realTriggers: real, checkTriggers: triggers, settings: settings, shapes: library)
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
        if !frame.touches.isEmpty, smallTapsArmed || shapesArmed || armedClicks.wanted || recorder != nil || watcher != nil || capture != nil {
            frame.pressed = buttons.anyButtonDown()
        }
        // The modifier keys, for a shape drawn with keys held (ADR-0046): only the four flags, only while such a rule is
        // armed. An armed rule covers the visualizer and a recording too: nothing is read for them alone.
        if !frame.touches.isEmpty, shapeKeysArmed || capture != nil {
            frame.keys = modifierFlags.current()
        }
        // Which fingers press, for a button that goes down (#56). Only while clicks are armed.
        if armedClicks.wanted { clickTouches.observe(frame, device: device, at: now()) }
        recorder?.append(frame, device: device)
        // A new shape is being recorded (ADR-0046): the drawing of each touch goes to the sheet, and only there.
        if let capture { handleCapture(capture, frame) }
        if let watcher {
            handleWatched(frame, watcher: watcher)
            return
        }
        let context = self.context
        let events = sessions.processEvents(frame, shouldBegin: { trigger in
            context?.beginContinuous(trigger, device: frame.device) ?? false
        }, mayWait: { context?.mayWaitForDoubleTap($0) ?? false },
           rules: { armsForRecording ? nil : context?.touchRules() })
        for event in events {
            handle(event, device: frame.device)
        }
    }

    /// A frame while a shape is recorded: a finished drawing goes to the sheet; one under way is shown live, newest only, at
    /// most 60 a second, and only while it counts (keys held, or 3-5 fingers).
    private func handleCapture(_ capture: ShapeCapture, _ frame: TouchFrame) {
        if let result = capture.process(frame) {
            context?.shapeRecorded(result, number: captureNumber)
            if liveShown {
                liveShown = false
                context?.shapeLive(nil, number: captureNumber)
            }
            return
        }
        if capture.isLive {
            guard frame.timestamp - lastLivePost >= 1.0 / 60 || frame.timestamp < lastLivePost else { return }
            lastLivePost = frame.timestamp
            if let live = capture.live {
                liveShown = true
                context?.shapeLive(live, number: captureNumber)
            }
        } else if liveShown {
            liveShown = false
            context?.shapeLive(nil, number: captureNumber)
        }
    }

    /// `handle` while the touch visualizer is open: the same calls in the same order, asking the engine also
    /// why (`fireExplained`), then the visualizer's check looks at the frame.
    private func handleWatched(_ frame: TouchFrame, watcher: (diagnostics: TouchDiagnostics, feed: TouchObserving)) {
        let context = self.context
        var real = TouchDiagnostics.Real()
        var switchesWindows = false
        let events = sessions.processEvents(frame, shouldBegin: { trigger in
            let fired = context?.beginContinuousExplained(trigger, device: frame.device)
                ?? Fired(accepted: false, outcome: .unexplained)
            if fired.accepted {
                switchesWindows = fired.switchesWindows
                real.fired = (trigger, fired.outcome)
            } else {
                real.refused = (trigger, fired.outcome)
            }
            return fired.accepted
        }, mayWait: { context?.mayWaitForDoubleTap($0) ?? false },
           rules: { armsForRecording ? nil : context?.touchRules() })
        // The rules of this touch, also when the window opened in the middle of it.
        real.rules = sessions.touchRules(device: frame.device)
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
            case .began(let trigger):
                real.slide = SlideReadout(trigger: trigger, progress: 0, switchesWindows: switchesWindows)
                handle(event, device: frame.device)
            case .changed(let trigger, let progress):
                real.slide = SlideReadout(trigger: trigger, progress: progress)
                handle(event, device: frame.device)
            case .ended(let trigger, let reason):
                real.slide = SlideReadout(trigger: trigger, progress: 0, ended: reason)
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
            // A slide ended with no frame to say so (a device gone, a reconfiguration): the visualizer shows it.
            if case .ended = event, let watcher, let update = watcher.diagnostics.slideInterrupted(device: device) {
                watcher.feed.post(update)
            }
        }
    }

    private func handle(_ event: GestureEvent, device: Int?) {
        switch event {
        case .fired(let trigger), .resolved(let trigger):
            context?.fire(trigger)
        case .waiting(_, let token, let after):
            scheduleWait(device: device, token: token, after: after)
        case .holding(_, let token, let after):
            scheduleHold(device: device, token: token, after: after)
        case .expired:
            break  // a tap that waited ended without firing
        case .began:
            break  // `beginContinuous` already took it
        case .changed(_, let progress):
            context?.continuousChanged(device: device, progress: progress)
        case .ended(_, let reason):
            context?.continuousEnded(device: device, reason: reason)
        }
    }
}

/// Keyboard shortcuts and remaps (spec: "Keyboard"). Step 3 adds Hyper key, tap-hold, layers, snippets on the key engine
/// (ADR-0048): `recognizers` turns the rules into what the engine arms; with none the tap stays on the key-down-only path.
final class KeyboardModule: KeyTapModule {
    let id = "keyboard"
    var title: String { Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.") }
    let requiredPermissions: [Permission] = [.accessibility]
    private(set) var isRunning = false

    private let tap: KeyTapping
    /// nil: the real permissions (`missingPermissions`).
    private let permissionsGranted: (() -> Bool)?
    private let keyPosting: KeyPosting
    private let secureInputIsOn: () -> Bool
    private let now: () -> TimeInterval
    private let recognizers: (RuleIndex) -> [any KeyRecognizer]
    private let watchInterval: TimeInterval
    private let modifierFlags: () -> KeyFlags?
    private let typingSystem: TypingSystem
    private let mouseKeys: MouseKeysBackend
    private let mouseTiming: MouseKeyDriver.Timing
    /// Works the mouse for the layers (#114); nil while no layer has a mouse key.
    private(set) var mouseDriver: MouseKeyDriver?
    let pointerActivity: PointerActivityReading
    /// Matching and inserting (ADR-0054); nil while no abbreviation is armed.
    private var typing: TypingController?
    private(set) var typingPosting: TypingKeyPosting?
    private var snippets: [Snippet] = []
    private var context: ModuleContext?
    private var appliedRemaps = false
    private var keyEngine: KeyEngine?
    /// Protection from ⌘Q and ⌘W (ADR-0060), while one of them is on. Input thread.
    private var protection: KeyProtection?
    private var carriedProtectionGuard: Set<UInt16> = []
    /// Keys whose repeats stay swallowed across a restart of the engine (a settings change stops and starts it, the key may be held).
    private var carriedRepeatGuard: Set<UInt16> = []
    private var carriedAt: TimeInterval = 0
    /// A restart follows its stop at once; a guard older than this is from a module that was off, and is dropped.
    private static let repeatGuardMemory: TimeInterval = 1
    /// Hyper and Super as they are used (#105): switched on and without a problem. Read at start (a save restarts the module).
    private var hyperSuper = HyperSuperSettings()
    /// Tap-hold keys and the times of double presses and chords (#106), as used: keys without a problem. Read at start too.
    private var keyPresses = KeyPressSettings()
    /// The layers (#107) as used: the ones that work, each with the remaps that work. Read at start too.
    private var layers = LayerSettings()

    var tapActive: Bool { tap.isRunning }

    /// Tests pass a fake tap and permission, so they never install an event tap, and a fake `keyPosting`: the default posts
    /// no key. `recognizers` is what the rules arm in the key engine (none yet: #105 and #106 add them).
    init(tap: KeyTapping = KeyEventTap(), permissionsGranted: (() -> Bool)? = nil,
         keyPosting: KeyPosting = NoKeyPosting(), secureInputIsOn: @escaping () -> Bool = { false },
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 },
         watchInterval: TimeInterval = KeyEngine.defaultWatchInterval,
         modifierFlags: @escaping () -> KeyFlags? = { nil },
         typingSystem: TypingSystem = NoTypingSystem(),
         pointerActivity: PointerActivityReading = NoPointerActivity(),
         mouseKeys: MouseKeysBackend = NoMouseKeys(),
         mouseTiming: MouseKeyDriver.Timing = MouseKeyDriver.Timing(),
         recognizers: @escaping (RuleIndex) -> [any KeyRecognizer] = { _ in [] }) {
        self.watchInterval = watchInterval
        self.modifierFlags = modifierFlags
        self.tap = tap
        self.permissionsGranted = permissionsGranted
        self.keyPosting = keyPosting
        self.secureInputIsOn = secureInputIsOn
        self.now = now
        self.recognizers = recognizers
        self.typingSystem = typingSystem
        self.pointerActivity = pointerActivity
        self.mouseKeys = mouseKeys
        self.mouseTiming = mouseTiming
    }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        guard permissionsGranted?() ?? missingPermissions.isEmpty else { return false }
        let userRemaps = KeyRemapList(settings: context.settings).active
        hyperSuper = HyperSuperSettings(settings: context.settings).effective(remaps: userRemaps)
        var holders: [UInt16] = []
        if hyperSuper.hyper.enabled { holders.append(hyperSuper.hyper.key.eventCode) }
        if hyperSuper.super.enabled { holders.append(hyperSuper.super.key.eventCode) }
        keyPresses = KeyPressSettings(settings: context.settings).effective(remaps: userRemaps, holders: holders)
        layers = LayerSettings(settings: context.settings).effective(
            remaps: userRemaps, holders: holders, tapHold: keyPresses.tapHold.compactMap { KeyCodes.code(for: $0.key) })
        tap.swallowsKey = { [weak self] in self?.context?.swallowsTypedKey() ?? false }
        tap.onKey = { [weak self] combo in
            // Unmatched keys are never reported or logged: Dexterity is not a key logger (ADR-0015).
            self?.context?.fire(.keyboardShortcut(combo: combo), reportUnmatched: false) ?? false
        }
        var environment = KeyEngine.Environment(
            mayWait: { [weak context] in context?.keysMayWait() ?? false },
            secureInputIsOn: secureInputIsOn, now: now, watchInterval: watchInterval,
            modifierFlags: modifierFlags)
        // A modifier pressed alone asks about the mouse once, at its up (#110, ADR-0055).
        environment.pointerActivity = pointerActivity
        // A double press or keys together take part only while a rule can run them (#106); the rule runs from the input thread.
        environment.triggerSession = { [weak context] in context?.keyTriggerSession() ?? KeyEngine.KeyTriggerSession() }
        // The leader hint (#107, ADR-0052): what can follow, from the input thread, newest only.
        environment.sequenceHint = { [weak context] content in context?.sequenceHint(content) }
        // Mouse keys (#114): only with a layer that has one; without, the engine gets none of this.
        if layers.usesMouse {
            mouseKeys.start()
            let driver = MouseKeyDriver(backend: mouseKeys, speed: layers.mouseSpeed, timing: mouseTiming, now: now,
                                        pointerIsHeld: { [weak context] in context?.pointerIsHeld() ?? false })
            mouseDriver = driver
            environment.mouse = { [weak self, driver] changes in
                driver.apply(changes)
                // A click by a key ends what a real click ends in typing: the cursor may be anywhere now.
                if changes.contains(where: { if case .began(let target, _) = $0 { return target.button != nil } else { return false } }) {
                    self?.typing?.forget()
                }
            }
            environment.mouseEnd = { [driver] in driver.endAll() }
        }
        // The sign of a layer switched on by a tap names its key.
        let layerNames = Dictionary(layers.layers.compactMap { layer in layer.code.map { ($0, LayerSettings.signName(for: layer.key)) } },
                                    uniquingKeysWith: { first, _ in first })
        environment.layerSign = { [weak context] code in context?.layerSign(code.flatMap { layerNames[$0] }) }
        // Super stays an ordinary key in the apps the user listed: decided at the key-down, from the front app's snapshot.
        let superSettings = hyperSuper.super
        if superSettings.enabled, !superSettings.ordinaryApps.isEmpty {
            let code = superSettings.key.eventCode
            environment.staysOrdinary = { [weak context] event in
                event.code == code && superSettings.staysOrdinary(in: context?.frontBundleID())
            }
        }
        let posting = TypingKeyPosting(keyPosting)
        typingPosting = posting
        var enginePoster: KeyPosting = posting
        let protectionSettings = QuitProtectionSettings(settings: context.settings)
        if protectionSettings.isOn {
            var protectionEnvironment = KeyProtection.Environment(now: now)
            protectionEnvironment.app = { [weak context] in context?.protectedApp() }
            protectionEnvironment.keys = { [weak context] in context?.protectedKeys() ?? .ansi }
            protectionEnvironment.secureInputIsOn = secureInputIsOn
            protectionEnvironment.modifierFlags = modifierFlags
            protectionEnvironment.hint = { [weak context] hint in context?.quitHint(hint) }
            let made = KeyProtection(settings: protectionSettings, poster: posting, environment: protectionEnvironment)
            made.repeatGuard = now() - carriedAt <= Self.repeatGuardMemory ? carriedProtectionGuard : []
            protection = made
            enginePoster = ProtectedKeyPosting(posting, protection: made)
        }
        carriedProtectionGuard = []
        let engine = KeyEngine(poster: enginePoster, environment: environment)
        engine.repeatGuard = now() - carriedAt <= Self.repeatGuardMemory ? carriedRepeatGuard : []
        carriedRepeatGuard = []
        keyEngine = engine
        tap.onUserPress = { [weak context] in context?.userPressedKey() }
        // macOS disabled the tap: keys were missed, so nothing the engine holds or waits for can be trusted (ADR-0048).
        tap.onDisabled = { [weak engine, weak self] in
            self?.context?.keyTapFailed()
            engine?.endAll()
            self?.protection?.end()
        }
        tap.onDelayedKey = { [weak engine] in engine?.spoilModifierTaps() }
        engine.onEnd = { [weak self] in self?.typing?.forget() }
        let input = context.inputThread
        let tap = self.tap
        let protection = self.protection
        let started = input.performSync {
            tap.protection = protection
            return tap.start(on: CFRunLoopGetCurrent())
        }

        // Simple 1:1 remaps through hidutil, made in the Rules window (#103): option "keyRemaps" = JSON array of KeyRemap
        // (the older "hidRemaps" still reads). Does not wait; a marker covers a crash before `stop` (HIDRemapController).
        // Caps Lock for Hyper or Super is one more remap of the same kind (to F19), cleared with the others on every way off.
        var remaps = HIDRemapController.configuredKeyRemaps(context.settings)
        remaps += hyperSuper.remaps.map { ($0, KeyboardTarget.all) }
        for remap in layers.remaps where !remaps.contains(where: { $0.0 == remap }) { remaps.append((remap, KeyboardTarget.all)) }
        if !remaps.isEmpty {
            context.hidRemaps.apply(targeted: remaps)
            appliedRemaps = true
        }

        isRunning = started
        context.statusChanged()
        return started
    }

    /// The rules changed: arm what they ask of the key engine. A different set ends everything first; with none armed the
    /// tap goes back to key-downs only.
    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return }
        // Order is precedence (ADR-0051, ADR-0052): Hyper, Super, keys together, double presses, tap-hold keys, layer keys, then what a
        // caller adds. (A layer's mapped keys are decided by the arbiter before any recognizer sees them.)
        let triggers = index.activeTriggers
        let armed = hyperSuper.recognizers() + keyPresses.recognizers(triggers: triggers) + layers.recognizers() + recognizers(index)
        let watchers = keyPresses.watchers(triggers: triggers)
        let modifierTaps = keyPresses.modifierTaps(triggers: triggers)
        // Leader sequences (#107, ADR-0052): a plain leader that is the key of Hyper, Super, tap-hold or a layer is left out (it could
        // never start: that key is already something else).
        var keyHolders = Set(keyPresses.tapHold.compactMap { KeyCodes.code(for: $0.key) })
        if hyperSuper.hyper.enabled { keyHolders.insert(hyperSuper.hyper.key.eventCode) }
        if hyperSuper.super.enabled { keyHolders.insert(hyperSuper.super.key.eventCode) }
        for layer in layers.layers { if let code = LayerSettings.holderCode(for: layer.key) { keyHolders.insert(code) } }
        let sequences = keyPresses.sequenceSet(triggers: triggers, keyHolders: keyHolders)
        let tap = self.tap
        // Abbreviations (ADR-0054): the rules' first, in the file's order, then the snippets'. A rule that waits for an
        // approval is not in the index, a snippet that waits not in `snippets`.
        var seen = Set<Trigger>()
        var targets: [TypingTarget] = []
        for rule in index.rules where rule.enabled && rule.isWellFormed {
            let trigger = rule.trigger.matchKey
            if trigger.typedParts != nil, seen.insert(trigger).inserted { targets.append(.rule(trigger)) }
        }
        targets += snippets.map(TypingTarget.snippet)
        input.performSync {
            self.armTyping(targets)
            engine.configure(armed, watchers: watchers, sequences: sequences, modifierTaps: modifierTaps)
            tap.onKeyEvent = engine.isArmed ? { [weak engine] event in engine?.handle(event) ?? .pass } : nil
        }
        // Changing what the tap listens to installs it again; if that failed, the status shows it.
        if !tap.isRunning { context?.statusChanged() }
    }

    func snippetsDidChange(_ snippets: [Snippet]) {
        self.snippets = snippets
    }

    func observeKeys(_ observer: KeyObserving?) {
        guard isRunning, let input = context?.inputThread else { return }
        let tap = self.tap
        input.performSync { tap.observer = observer }
    }

    /// Input thread. Without an abbreviation there is no controller, and the tap looks at no character.
    private func armTyping(_ targets: [TypingTarget]) {
        guard !targets.isEmpty, let context else {
            // Not an end: the tap saw everything, so the up of a key that was taken is still taken.
            typing?.drop()
            typing?.configure([])
            // One that still owes the up of a key it took (Escape after a choice in the panel) stays until then.
            retire(typing)
            return
        }
        let controller = typing ?? makeTypingController(context)
        controller.configure(targets)
        typing = controller
        typingPosting?.typing = controller
        if tap.typing !== controller { tap.typing = controller }
    }

    /// It retires itself once it has nothing left to do: the insertion over, and the up of every key it took seen.
    private func makeTypingController(_ context: ModuleContext) -> TypingController {
        let controller = TypingController(system: typingSystem, environment: context.typingEnvironment())
        let input = context.inputThread
        controller.onIdle = { [weak self, weak controller] in
            // Later, not from inside the tap's callback: taking the controller away installs the tap again.
            input.perform { self?.retire(controller) }
        }
        return controller
    }

    /// The controller (tests, input thread work).
    var typingController: TypingController? { typing }

    /// A snippet picked in the panel (ADR-0054 point 9) goes the same way as one an abbreviation inserts, and begins at
    /// once: from here the user's keys are held. With no abbreviation armed a controller is made for this one insertion, with
    /// no pattern, so it reads no character; it is gone again when the insertion is over. False: nothing began.
    func insertSnippet(_ snippet: Snippet, front: String, panelStays: TimeInterval,
                       keyTyped: @escaping (_ escape: Bool) -> Void = { _ in }, allowed: @escaping () -> Bool) -> Bool {
        guard isRunning, let input = context?.inputThread else { return false }
        return input.performSync { [weak self] in
            guard let self, self.tap.isRunning, let context = self.context else { return false }
            let controller = self.typing ?? self.makeTypingController(context)
            if self.typing == nil {
                self.typing = controller
                self.typingPosting?.typing = controller
                self.tap.typing = controller
            }
            return controller.insert(snippet, front: front, panelStays: panelStays, keyTyped: keyTyped, allowed: allowed)
        }
    }

    func snippetPanelClosed() { onTyping { $0.panelClosed() } }
    func releaseSnippet() { onTyping { $0.release() } }
    func dropSnippet() { onTyping { $0.dropPicked() } }

    private func onTyping(_ body: @escaping (TypingController) -> Void) {
        guard isRunning, let input = context?.inputThread else { return }
        input.perform { [weak self] in
            if let typing = self?.typing { body(typing) }
        }
    }

    /// Input thread. A controller that has no abbreviation and nothing under way goes: the tap looks at no character.
    func retire(_ controller: TypingController?) {
        guard let controller, controller === typing, !controller.hasTargets, !controller.isInserting,
              !controller.owesUps else { return }
        typing = nil
        typingPosting?.typing = nil
        tap.typing = nil
    }

    /// How many keys the key engine holds down now (tests). Input thread work, waits for it.
    var heldKeyCount: Int {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return 0 }
        return input.performSync { engine.heldCount }
    }

    /// How many times the key engine's timer ran (tests: a timer that re-arms at once forever is a busy loop). Waits for the input thread.
    var keyTimerFires: Int {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return 0 }
        return input.performSync { engine.timerFires }
    }

    /// How many ends of the key engine found anything to let go of or to forget (tests). Waits for the input thread.
    var keyEndsWithWork: Int {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return 0 }
        return input.performSync { engine.endsWithWork }
    }

    func endKeys() {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return }
        input.perform { [weak self, engine] in
            engine.endAll()
            self?.protection?.end()
            self?.typing?.end()
        }
    }

    /// A macro is about to play (ADR-0061): what the key engine holds or waits for ends (a leader, Hyper, a layer, a
    /// button of the mouse keys), and the tap watches modifiers too. False: a snippet is being inserted, or there is no tap.
    func beginMacro() -> Bool {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return false }
        let began = input.performSync { [weak self] () -> Bool in
            guard let self, self.tap.isRunning, self.typing?.isInserting != true else { return false }
            engine.endAll()
            self.protection?.end()
            self.typing?.forget()
            self.tap.watchesModifiers = true
            return self.tap.isRunning
        }
        // The button the mouse keys held is up before the macro's first click.
        if began { mouseDriver?.waitUntilIdle(timeout: 0.5) }
        return began
    }

    func endMacro() {
        guard isRunning, let input = context?.inputThread else { return }
        input.perform { [weak self] in self?.tap.watchesModifiers = false }
    }

    /// A macro is recorded from now on (ADR-0061): what the engine holds, the protection and an insertion end, then the
    /// tap only listens for `sink`.
    func beginRecording(_ sink: MacroKeySink) -> Bool {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return false }
        let began = input.performSync { [weak self] () -> Bool in
            guard let self, self.tap.isRunning else { return false }
            engine.endAll()
            self.protection?.end()
            self.typing?.end()
            self.tap.recording = sink
            return self.tap.recording != nil
        }
        // A button the mouse keys held is up before anything is recorded.
        if began { mouseDriver?.waitUntilIdle(timeout: 0.5) }
        return began
    }

    func endRecording() {
        guard isRunning, let input = context?.inputThread else { return }
        input.perform { [weak self] in
            self?.tap.recording = nil
            // What was typed meanwhile went past the abbreviations: their place in the text is lost.
            self?.typing?.forget()
        }
    }

    /// The cleaning lock takes hold (ADR-0060): everything under way ends, then the tap asks `lock` first, then `begin`
    /// starts it, all in one turn of the input thread. False: there is no tap, and nothing was begun.
    func beginCleaning(_ lock: KeyCleaning, begin: @escaping () -> Void) -> Bool {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return false }
        return input.performSync { [weak self] in
            guard let self, self.tap.isRunning else { return false }
            engine.endAll()
            self.protection?.end()
            self.typing?.end()
            self.tap.onCleaningIdle = { [weak self] in
                // Later, not from inside the tap's callback: taking the lock away installs the tap again.
                input.perform { self?.dropIdleCleaning() }
            }
            self.tap.cleaning = lock
            guard self.tap.isRunning, self.tap.cleaning != nil else {
                self.tap.cleaning = nil
                return false
            }
            begin()
            return true
        }
    }

    /// The lock is over: the tap goes back to what it did, once no release is owed.
    func retireCleaning() {
        guard isRunning, let input = context?.inputThread else { return }
        input.perform { [weak self] in self?.dropIdleCleaning() }
    }

    /// Input thread.
    private func dropIdleCleaning() {
        guard let cleaning = tap.cleaning, !cleaning.watches else { return }
        tap.cleaning = nil
    }

    /// What the mouse keys hold ends (#114): a trigger recording begins. Without any, nothing changes.
    func endMouseKeys() {
        guard isRunning, let input = context?.inputThread, let engine = keyEngine else { return }
        input.perform { [engine] in
            if engine.hasMouseWork { engine.endAll() }
        }
    }

    func endProtection() {
        onProtection { $0.end() }
    }

    func frontAppChanged() {
        onProtection { $0.appChanged() }
    }

    private func onProtection(_ body: @escaping (KeyProtection) -> Void) {
        guard isRunning, let input = context?.inputThread else { return }
        input.perform { [weak self] in
            if let protection = self?.protection { body(protection) }
        }
    }

    func stop() {
        if let input = context?.inputThread {
            let tap = self.tap
            let engine = keyEngine
            // The engine lets go of what it holds before the tap goes (ADR-0048), on the thread that posts.
            input.performSync {
                engine?.endAll()
                self.carriedRepeatGuard = engine?.repeatGuard ?? []
                self.carriedAt = self.now()
                engine?.close()
                // After the engine's ups, which pass through it.
                self.protection?.end()
                self.carriedProtectionGuard = self.protection?.repeatGuard ?? []
                self.protection = nil
                // After the engine's ups, so they go out with what waited.
                self.typing?.end()
                self.typing = nil
                self.typingPosting = nil
                // Stopped first: clearing `onKeyEvent` on a running tap would install it again.
                tap.stop()
                tap.typing = nil
                tap.protection = nil
                tap.cleaning = nil
                tap.onCleaningIdle = nil
                tap.onKeyEvent = nil
                tap.onDisabled = nil
                tap.onDelayedKey = nil
                tap.swallowsKey = nil
                tap.onUserPress = nil
                tap.observer = nil
                tap.watchesModifiers = false
                tap.recording = nil
            }
        }
        keyEngine = nil
        if let driver = mouseDriver {
            // Every button is up before the module counts as stopped (Quit goes on right after).
            driver.endAll()
            driver.waitUntilIdle(timeout: 0.5)
            mouseDriver = nil
            mouseKeys.stop()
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
