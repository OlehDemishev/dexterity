import Foundation
import DexterityCore

/// Follows a continuous gesture with a system level, or through the open windows (#65, #88, ADR-0036, ADR-0044). One
/// slide at a time, whatever the device and the target. The pointer is held only for a slide that asks for it
/// (`holdsPointer`: the edge slide, the one continuous gesture made with one finger); a slide with 3-5 fingers holds
/// nothing.
///
/// Threads:
/// - `begin`, `changed`, `end` come from the input thread and only take a short lock and queue work.
/// - Levels are read and written on `levelsQueue`. The input thread adds each frame's change to one
///   pending `LevelStep`; at most one drain is queued at a time and takes the newest step: no backlog.
///   It also counts brightness key presses (`KeyStepper`, ADR-0038) from the finger's position, so the
///   presses a drain makes are exactly those of every frame. Keys are pressed only while the slide goes on.
/// - The watchdog runs on `pointerQueue` for every slide, held pointer or not, and does not depend on frames: a slide
///   without a frame for `frameTimeout`, or longer than `maxDuration`, is ended. The pointer, for a slide that
///   holds it, is held, kept and released there, in the order the slides began and ended.
/// - `endAll` comes from main (pause, reload, module stopped, sleep, quit) or the watchdog.
/// - A window switch (ADR-0044) does its per-frame work on the input thread too: the steps are counted under the lock
///   (`WindowSwitchSelection`, no allocation) and the panel's newest state is handed to main. The list of windows is
///   made on `listQueue`, off the input thread and off main (Accessibility calls to other apps can be slow); steps
///   counted before it is ready are kept. Only a lift can pick, and only if the slide is still the newest when main
///   gets to it (`commit`); the raise itself runs on `raiseQueue`, off main. Every other end cancels.
/// Every way out ends the slide and releases the pointer if it was held; releasing is idempotent. A hold lasts only
/// as long as the watchdog's timer renews it, so a crash or a stuck queue frees the pointer by itself
/// (`PointerHolding`).
final class Slider {
    struct Timing {
        /// No frame for this long ends the slide. The trackpad sends frames every ~15 ms while a finger
        /// is down, also when it rests.
        var frameTimeout: TimeInterval = 0.5
        /// No slide lasts longer than this.
        var maxDuration: TimeInterval = 60
        /// The indicator is shown again this often while the finger rests: the pointer is still held.
        var indicatorInterval: TimeInterval = 0.4
        /// How often the watchdog looks and renews the hold. Well under `WarpPointerHold.lasts`.
        var watchdogInterval: TimeInterval = 0.1
        /// A list of windows that is ready later than this after the lift is too late: nothing is picked.
        var listDeadline: TimeInterval = WindowSwitchSelection.lateAfterLift
        /// Between Command down and the first Tab, and between Escape and Command up (`AppSwitcherKeys`, #90).
        var keyDelay: TimeInterval = 0.05
        /// Between the Tabs of one catch-up.
        var keyStepSpacing: TimeInterval = 0.01
        /// How long Quit waits for the Command key to be let go.
        var keyQuitTimeout: TimeInterval = 1.75
    }

    /// What a slide follows (ADR-0044).
    enum Target: Equatable {
        case level(SystemLevel)
        /// `axis`: along which the panel lies.
        case windows(pick: WindowSwitchPick, axis: SlideAxis)
        /// The app switcher of macOS, driven by a held Command key (#90). `axis`: only for the message of a refusal.
        case apps(pick: WindowSwitchPick, axis: SlideAxis)

        /// A slide with a selection that a lift can pick.
        var switches: Bool {
            switch self {
            case .level: return false
            case .windows, .apps: return true
            }
        }
    }

    private struct Session {
        var id: UInt64
        var device: Int?
        var target: Target
        var holdsPointer: Bool
        var progress: Double
        var lastFrame: TimeInterval
        var began: TimeInterval
    }

    /// The window switch of the newest slide: from its begin until it is picked, cancelled or too late. After the
    /// lift, while the list is not ready yet, it waits here (`liftedAt` set).
    private struct Switching {
        var id: UInt64
        var axis: SlideAxis
        var selection: WindowSwitchSelection
        var windows: [WindowSwitchEntry] = []
        var accessibilityMissing = false
        /// A switch of apps that did not begin (#90): nothing is selected, nothing is felt.
        var refused = false
        var liftedAt: TimeInterval?
    }

    private struct Following {
        var id: UInt64
        var level: SystemLevel
        var reading: LevelReading
        /// What the level belonged to when it was read, whether it can be changed or not.
        var target: UInt32?
        var writeFailed = false
    }

    let pointerQueue = DispatchQueue(label: "app.dexterity.pointer", qos: .userInteractive)
    let levelsQueue = DispatchQueue(label: "app.dexterity.levels", qos: .userInitiated)
    /// Lists of windows are made here, several at once if slides follow each other: an old one that is slow never
    /// holds up a new one.
    let listQueue = DispatchQueue(label: "app.dexterity.windowlist", qos: .userInitiated, attributes: .concurrent)
    /// Windows are raised here, one at a time, off main.
    let raiseQueue = DispatchQueue(label: "app.dexterity.windowraise", qos: .userInitiated)
    let timing: Timing

    private let pointer: PointerHolding
    private let levels: SystemLevelAccess
    private let windows: WindowListing
    private let isAccessibilityTrusted: () -> Bool
    private let now: () -> TimeInterval
    /// The one owner of the Command key of the app switcher (#90). Nothing else of the app presses it.
    let keys: AppSwitcherKeys
    /// Whether the key tap runs: it is what ends a switch of apps when the user types. Asked on the input thread.
    private let keyTapRunning: () -> Bool

    private let lock = NSLock()
    /// The slide under way. Lock.
    private var session: Session?
    /// False after `close`: no slide begins while the app quits. Lock.
    private var accepting = true
    /// The newest slide, under way or ended: level work of older ones is dropped. Lock.
    private var lastID: UInt64 = 0
    /// Frames not applied yet. Lock.
    private var pending = LevelStep()
    /// Key presses of the slide (ADR-0038), counted on every frame, and those not made yet. Lock.
    private var stepper = KeyStepper()
    private var pendingPresses = 0
    private var drainQueued = false
    /// When the indicator was last asked for. Lock.
    private var lastShown: TimeInterval = 0
    /// The window switch under way, or waiting for its list after the lift. Lock.
    private var switching: Switching?
    /// The slide whose lift picked a window: main raises it if it is still the newest and nothing ended it. Lock.
    private var committing: UInt64?
    /// The slide whose raise is queued on `raiseQueue` and has not started: a cancel or a newer slide clears it, and
    /// the block then raises nothing. Lock.
    private var pendingRaise: UInt64?
    /// What the panel shows now, and the newest state main has not been told yet. Lock.
    private var panelState = WindowSwitchPanelState.closed
    private var undeliveredPanel: WindowSwitchPanelState?

    /// Pointer queue only.
    private var holding = false
    private var watchdog: DispatchSourceTimer?

    /// Levels queue only.
    private var following: Following?

    /// The newest indicator not yet delivered to main. Lock.
    private var undelivered: LevelIndicator?
    /// The level or the reason it cannot change, on main, coalesced to the newest.
    var onIndicator: ((LevelIndicator) -> Void)?
    /// The panel of a window switch: its newest state, on main, coalesced. `closed` after every end. Titles are in
    /// it: they go to the panel and nowhere else (never logged or stored).
    var onWindowSwitch: ((WindowSwitchPanelState) -> Void)?
    /// A step of a slide that deserves a tap of the trackpad (ADR-0047): the window switch moved to another window, or a level
    /// reached its end. Any thread, called with no lock held, never for a frame that changes nothing. The engine decides
    /// whether the user wants it.
    var onStep: (() -> Void)?

    init(pointer: PointerHolding, levels: SystemLevelAccess, windows: WindowListing = NoWindowList(),
         isAccessibilityTrusted: @escaping () -> Bool = { false }, timing: Timing = Timing(),
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 },
         keys: AppSwitcherKeys? = nil, keyTapRunning: @escaping () -> Bool = { true }) {
        // The default presses nothing and writes its marker in a folder of its own that nobody else reads.
        self.keys = keys ?? AppSwitcherKeys(
            backend: NoSwitcherKeys(),
            markerURL: FileManager.default.temporaryDirectory.appendingPathComponent("dexterity-\(UUID().uuidString)-command-key-held.json"),
            isAccessibilityTrusted: isAccessibilityTrusted, timing: timing, now: now)
        self.keyTapRunning = keyTapRunning
        self.pointer = pointer
        self.levels = levels
        self.windows = windows
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.timing = timing
        self.now = now
        self.keys.onStopped = { [weak self] token in self?.keysStopped(token) }
        self.keys.onRefused = { [weak self] token, reason in self?.keysRefused(token, reason) }
    }

    // MARK: - From the input thread

    /// Starts following `level` for a slide on `device`. False if a slide is already under way.
    func begin(level: SystemLevel, device: Int?, holdsPointer: Bool, isPaused: () -> Bool = { false }) -> Bool {
        begin(target: .level(level), device: device, holdsPointer: holdsPointer, isPaused: isPaused)
    }

    /// Starts following `target` for a slide on `device`. False if a slide is already under way.
    /// `holdsPointer`: the pointer stays where it is until the slide ends (the edge slide, ADR-0036); false for a
    /// slide with 3-5 fingers (ADR-0044), which never touches the pointer. The watchdog runs either way.
    /// `isPaused` is asked under the lock: pausing sets it and then calls `endAll`, so a slide either sees
    /// it here or is ended there.
    func begin(target: Target, device: Int?, holdsPointer: Bool, isPaused: () -> Bool = { false }) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard accepting, session == nil, !isPaused() else { return false }
        lastID += 1
        let id = lastID
        let time = now()
        session = Session(id: id, device: device, target: target, holdsPointer: holdsPointer, progress: 0,
                          lastFrame: time, began: time)
        pending = LevelStep()
        stepper = KeyStepper()
        pendingPresses = 0
        drainQueued = false
        lastShown = time
        // A switch of an older slide that still waits for its list or its commit is over: this one is the newest.
        cancelWindowSwitchLocked()
        // Queued under the lock, so the pointer queue sees starts and releases in the order they happened.
        pointerQueue.async { self.startWatching(id, holdsPointer: holdsPointer) }
        switch target {
        case .apps(let pick, let axis):
            // No list: macOS has its own. Only the selection is kept, to know where the fingers are and what a lift
            // means (unbounded above: the switcher wraps).
            var selection = WindowSwitchSelection(pick: pick, began: time)
            selection.listReady(count: Int.max)
            switching = Switching(id: id, axis: axis, selection: selection)
            if keyTapRunning() {
                keys.begin(token: id)
            } else {
                switching?.refused = true
                setPanelLocked(.cannotSwitchApps(.keyTapOff, axis: axis))
            }
        case .level(let level):
            levelsQueue.async { self.startFollowing(id, level) }
        case .windows(let pick, let axis):
            switching = Switching(id: id, axis: axis, selection: WindowSwitchSelection(pick: pick, began: time))
            listQueue.async { self.buildList(id) }
        }
        return true
    }

    /// A frame of the slide on `device`: its travel since the start. Also the heartbeat.
    func changed(device: Int?, progress: Double) {
        if changedLocked(device: device, progress: progress) { onStep?() }
    }

    /// `changed` under the lock. True: the window switch moved to another window.
    private func changedLocked(device: Int?, progress: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var current = session, current.device == device else { return false }
        let time = now()
        if current.target.switches {
            // Steps are counted here, under the lock, with no allocation; the panel hears of a change only.
            var moved = false
            if switching?.refused != true, switching?.selection.move(to: progress, at: time) == true {
                if case .windows = current.target { showSelectionLocked() }
                moved = true
            }
            if case .apps = current.target, let selection = switching?.selection, switching?.refused != true {
                keys.frame(token: current.id, position: selection.selected)
            }
            current.progress = progress
            current.lastFrame = time
            session = current
            return moved
        }
        pending.add(progress - current.progress)
        pendingPresses += stepper.move(to: progress)
        current.progress = progress
        current.lastFrame = time
        session = current
        guard !drainQueued else { return false }
        let id = current.id
        if !pending.isIdentity {
            drainQueued = true
            lastShown = time
            levelsQueue.async { self.drain(id) }
        } else if time - lastShown > timing.indicatorInterval {
            lastShown = time
            levelsQueue.async { self.showAgain(id) }
        }
        return false
    }

    /// The slide on `device` is over. Frames already added still apply. A level ignores `reason`; a window switch
    /// picks only after `.lifted`, every other end cancels.
    func end(device: Int?, reason: GestureEndReason = .interrupted) {
        lock.lock()
        defer { lock.unlock() }
        guard session != nil, session?.device == device else { return }
        finishLocked(reason)
    }

    // MARK: - From anywhere

    /// Ends the slide under way, if any. Also a window switch that waits for its list or its commit: it is cancelled.
    func endAll() {
        lock.lock()
        defer { lock.unlock() }
        if session != nil { finishLocked() }
        cancelWindowSwitchLocked()
    }

    /// Escape while a window switch is open (the key tap, ADR-0044): cancels it. True if there was one, so the key
    /// is not passed on to the app in front. Nothing about the key is kept: only whether it hit a switch.
    func cancelWindowSwitchOnEscape() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        // Only while the panel is open: before it (the list is being made) and after the lift Escape is the app's.
        guard panelState.isOpen, switching != nil else { return false }
        if session != nil { finishLocked() }
        cancelWindowSwitchLocked()
        return true
    }

    /// The user typed a key (the key tap, input thread): while Dexterity holds Command for the app switcher the key
    /// already carries it, and the open switcher acts on some keys itself (Q quits, H hides), so the switch is cancelled
    /// and the key is swallowed, before any rule is looked at. Auto-repeats are swallowed by the tap. True if the key
    /// is to be swallowed. Nothing about the key is looked at, kept or logged: only whether Command is held.
    func swallowTypedKey() -> Bool {
        guard keys.isHolding else { return false }
        lock.lock()
        defer { lock.unlock() }
        if let current = session, case .apps = current.target { finishLocked() }
        return true
    }

    /// The keys' watchdog ended the hold of slide `token`: the slide ends with it.
    private func keysStopped(_ token: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        if session?.id == token { finishLocked() }
    }

    /// Nothing was pressed for slide `token`: the panel says why.
    private func keysRefused(_ token: UInt64, _ reason: AppSwitchRefusal) {
        lock.lock()
        defer { lock.unlock() }
        guard session?.id == token, let current = switching, current.id == token else { return }
        switching?.refused = true
        setPanelLocked(.cannotSwitchApps(reason, axis: current.axis))
    }

    /// Quit: ends the slide under way and refuses new ones, so none can begin on the input thread after
    /// the pointer was released for the last time.
    func close() {
        lock.lock()
        accepting = false
        if session != nil { finishLocked() }
        cancelWindowSwitchLocked()
        lock.unlock()
        keys.close()
    }

    /// Quit: waits, for `keyQuitTimeout` at most, for the Command key to be let go; a posting queue that is stuck is
    /// bypassed and the release is posted from here. Main only, after `close`.
    func waitForKeys() {
        keys.cancelAndSettle(timeout: timing.keyQuitTimeout)
    }

    var isSliding: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session != nil
    }

    /// Blocks until the pointer queue has done what was queued (a release on Quit). Main only.
    func waitForPointer() {
        pointerQueue.sync {}
    }

    /// Blocks until the levels queue is idle: on Quit, so no key is pressed after the engine stopped; tests.
    func waitForLevels() {
        levelsQueue.sync {}
    }

    /// The slide is over: `.lifted` may pick a window (a level has nothing to pick), anything else cancels. Lock.
    private func finishLocked(_ reason: GestureEndReason = .interrupted) {
        let ended = session
        session = nil
        pointerQueue.async { self.releasePointer() }
        guard let ended, ended.target.switches else { return }
        if case .apps = ended.target {
            finishAppsLocked(ended, reason)
            return
        }
        guard reason == .lifted, var current = switching, current.id == ended.id else {
            cancelWindowSwitchLocked()
            return
        }
        // The panel closes at the lift, whatever comes of it.
        setPanelLocked(.closed)
        guard current.selection.isReady else {
            // The list is not ready: the lift waits for it, for a second at most.
            current.liftedAt = now()
            switching = current
            let id = ended.id
            listQueue.asyncAfter(deadline: .now() + timing.listDeadline) { self.expireWaiting(id) }
            return
        }
        decideLocked(current, liftedAt: now())
    }

    /// A switch of apps is over: a lift that selected another app picks it (Command up), anything else cancels (Escape,
    /// then Command up). The release is queued once, here, whatever the way out. Lock.
    private func finishAppsLocked(_ ended: Session, _ reason: GestureEndReason) {
        var pick = false
        if reason == .lifted, let current = switching, current.id == ended.id,
           case .pick = current.selection.outcome(liftedAt: now()) {
            pick = true
        }
        switching = nil
        keys.finish(token: ended.id, pick: pick)
        setPanelLocked(.closed)
    }

    /// What the lift means once the list is there: pick a window (main raises it) or nothing. Lock.
    private func decideLocked(_ current: Switching, liftedAt: TimeInterval) {
        switching = nil
        guard !current.accessibilityMissing, case .pick(let index) = current.selection.outcome(liftedAt: liftedAt),
              current.windows.indices.contains(index) else {
            forgetLater([current.id])
            return
        }
        committing = current.id
        let id = current.id
        let entry = current.windows[index]
        DispatchQueue.main.async { self.commit(id, entry) }
    }

    /// Whatever a window switch has pending is dropped: its panel closes, nothing is raised. Lock.
    private func cancelWindowSwitchLocked() {
        forgetLater(Set([switching?.id, committing, pendingRaise].compactMap { $0 }))
        switching = nil
        committing = nil
        pendingRaise = nil
        setPanelLocked(.closed)
    }

    /// A slide goes on, a window switch is open or Command is held for the app switcher: a macro does not start then (#114).
    var isBusy: Bool {
        if keys.isHolding { return true }
        lock.lock()
        defer { lock.unlock() }
        return session != nil || switching != nil || committing != nil || pendingRaise != nil
    }

    /// A slide that holds the pointer is under way (#114: the mouse keys leave the pointer to it). Any thread.
    var isHoldingPointer: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session?.holdsPointer == true
    }

    // MARK: - Pointer queue

    /// The watchdog starts for every slide; the pointer is held only for one that asks (ADR-0044).
    private func startWatching(_ id: UInt64, holdsPointer: Bool) {
        lock.lock()
        let current = session?.id == id
        lock.unlock()
        // Ended before this ran: its release is queued after this, but nothing needs watching or holding.
        guard current else { return }
        startWatchdog()
        guard holdsPointer, !holding else { return }
        pointer.hold()
        holding = true
    }

    private func releasePointer() {
        watchdog?.cancel()
        watchdog = nil
        guard holding else { return }
        pointer.release()
        holding = false
    }

    /// The second line of `checkWatchdog`: releases only while no slide is under way, so it can never end the hold
    /// or the timer of a slide that began after the check.
    private func releasePointerIfIdle() {
        lock.lock()
        let idle = session == nil
        lock.unlock()
        if idle { releasePointer() }
    }

    private func startWatchdog() {
        watchdog?.cancel()
        // Strict: macOS puts off other timers of an app in the background, here by up to 0.1 s.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: pointerQueue)
        timer.schedule(deadline: .now() + timing.watchdogInterval, repeating: timing.watchdogInterval)
        timer.setEventHandler { [weak self] in self?.checkWatchdog() }
        watchdog = timer
        timer.resume()
    }

    /// Ends a slide whose frames stopped or that lasts too long; renews the hold of one that goes on.
    /// Pointer queue. Internal so tests can call it on a fake clock.
    func checkWatchdog() {
        var keep = false
        lock.lock()
        if let current = session {
            let time = now()
            if time - current.lastFrame > timing.frameTimeout || time - current.began > timing.maxDuration {
                dexLog("Dexterity: a slide had no frame for a while or went on too long; ending it")
                finishLocked()
            } else if current.holdsPointer, holding {
                keep = true
            }
        } else if holding || watchdog != nil {
            // Nothing slides: whatever is held goes and the timer with it (a release is already queued; this is
            // the second line). Only if still nothing slides when it runs: a slide may have begun meanwhile.
            pointerQueue.async { self.releasePointerIfIdle() }
        }
        lock.unlock()
        // Outside the lock: the input thread takes it on every frame.
        if keep { pointer.keep() }
    }

    // MARK: - The list of windows (ADR-0044)

    /// Makes the list for slide `id`, off the input thread and off main.
    private func buildList(_ id: UInt64) {
        guard isNewest(id) else { return }
        // Without the permission nothing is listed, so no Accessibility call is made at all.
        let trusted = isAccessibilityTrusted()
        let list = trusted ? windows.list(token: id) : []
        listBuilt(id, list, trusted: trusted)
    }

    /// The list for slide `id` is ready. It counts only if that slide is still the newest and its switch was not
    /// cancelled meanwhile; the steps counted so far are walked through it.
    func listBuilt(_ id: UInt64, _ list: [WindowSwitchEntry], trusted: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard lastID == id, var current = switching, current.id == id, !current.selection.isReady else {
            // Nobody wants this list: what it learned about the windows goes with it.
            forgetLater([id])
            return
        }
        current.windows = list
        current.accessibilityMissing = !trusted
        current.selection.listReady(count: list.count)
        guard let liftedAt = current.liftedAt else {
            switching = current
            showSelectionLocked()
            return
        }
        // Lifted before the list was ready: picked only if it is not too late (a switch the user no longer expects is
        // worse than none).
        if now() - liftedAt > timing.listDeadline {
            switching = nil
            forgetLater([id])
        } else {
            decideLocked(current, liftedAt: liftedAt)
        }
    }

    /// The lift waited for a list that never came in time: it is over. List queue.
    private func expireWaiting(_ id: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        if let current = switching, current.id == id, current.liftedAt != nil {
            switching = nil
            forgetLater([id])
        }
    }

    /// The panel shows the selection, or says why there is nothing to select. Lock.
    private func showSelectionLocked() {
        guard let current = switching, current.selection.isReady else { return }
        setPanelLocked(current.accessibilityMissing
            ? .needsAccessibility(axis: current.axis)
            : .open(windows: current.windows, selected: current.selection.selected, axis: current.axis))
    }

    /// Hands main the newest state of the panel, one delivery at a time: a state that is replaced before main looks is
    /// never shown. Lock.
    private func setPanelLocked(_ state: WindowSwitchPanelState) {
        guard state != panelState else { return }
        panelState = state
        let queued = undeliveredPanel != nil
        undeliveredPanel = state
        guard !queued else { return }
        DispatchQueue.main.async {
            self.lock.lock()
            let newest = self.undeliveredPanel
            self.undeliveredPanel = nil
            self.lock.unlock()
            if let newest { self.onWindowSwitch?(newest) }
        }
    }

    /// Main. The lift picked `entry`: raised only if that slide is still the newest and nothing ended it since.
    private func commit(_ id: UInt64, _ entry: WindowSwitchEntry) {
        lock.lock()
        let valid = committing == id && lastID == id
        if committing == id { committing = nil }
        if valid { pendingRaise = id }
        lock.unlock()
        guard valid else {
            forgetLater([id])
            return
        }
        // AX calls to another app run off main (ADR-0006). The queue may get to this block later, after a cancel or a
        // newer slide: it checks again, and a window that vanished is not replaced by another one.
        raiseQueue.async {
            self.lock.lock()
            // The same door as `commit`'s: still the newest slide, and nothing cancelled the pick.
            let go = self.pendingRaise == id && self.lastID == id
            if self.pendingRaise == id { self.pendingRaise = nil }
            self.lock.unlock()
            if go { _ = self.windows.raise(entry, token: id) }
            self.windows.forget(token: id)
        }
    }

    /// Waits for the windows work queued, but not for ever: Quit must not hang on main behind an app that does not
    /// answer (a raise that has not started is dropped by the cancel; one that has gets this long). True if done.
    @discardableResult
    func waitForWindows(timeout: TimeInterval = 0.5) -> Bool {
        let done = DispatchSemaphore(value: 0)
        raiseQueue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// Lets go of the lists of these slides on the list queue: `forget` releases Accessibility elements, which must
    /// not happen on the input thread (this is called under the lock, from there) or on main. It cannot overtake the
    /// `list` of its token for good: a list that finishes after it is rejected by `listBuilt`, which forgets again.
    private func forgetLater(_ ids: Set<UInt64>) {
        guard !ids.isEmpty else { return }
        let windows = self.windows
        listQueue.async { for id in ids { windows.forget(token: id) } }
    }

    /// Whether anything of the windows (titles are in them) is still kept: tests check it is nothing after every end.
    var retainsWindowList: Bool {
        lock.lock()
        defer { lock.unlock() }
        func carries(_ state: WindowSwitchPanelState?) -> Bool {
            if case .open(let windows, _, _)? = state { return !windows.isEmpty }
            return false
        }
        return switching?.windows.isEmpty == false || carries(panelState) || carries(undeliveredPanel)
    }

    // MARK: - Levels queue

    private func isNewest(_ id: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return lastID == id
    }

    /// The slide `id` is still under way: keys are pressed only then.
    private func isSliding(_ id: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return session?.id == id
    }

    private func startFollowing(_ id: UInt64, _ level: SystemLevel) {
        guard isNewest(id) else { return }
        let target = levels.target(of: level)
        let reading = levels.read(level)
        following = Following(id: id, level: level, reading: reading, target: target)
        publish(LevelIndicator(level: level, reading: reading))
        drain(id)
    }

    private func showAgain(_ id: UInt64) {
        guard isNewest(id), let follow = following, follow.id == id else { return }
        publish(LevelIndicator(level: follow.level, reading: follow.reading))
    }

    private func drain(_ id: UInt64) {
        lock.lock()
        guard lastID == id else {
            lock.unlock()
            return
        }
        let step = pending
        pending = LevelStep()
        var presses = pendingPresses
        pendingPresses = 0
        drainQueued = false
        lock.unlock()

        guard var follow = following, follow.id == id, !step.isIdentity else { return }
        // The output, the display or the app that answers the brightness keys changed during the slide: go on
        // from the new one's level. Presses counted before a switch to the keys are not made.
        let target = levels.target(of: follow.level)
        if target != follow.target {
            follow.reading = levels.read(follow.level)
            follow.target = target
            presses = 0
        }
        if case .pressesKeys(_, let target) = follow.reading, presses != 0 {
            if !levels.press(follow.level, presses: presses, target: target, stillSliding: { self.isSliding(id) }),
               !follow.writeFailed {
                follow.writeFailed = true
                dexLog("Dexterity: could not press the \(follow.level.rawValue) keys")
            }
        }
        var reachedEnd = false
        if case .available(let value, let muted, let target) = follow.reading {
            let new = step.apply(to: value)
            // Raising the volume unmutes it, as the volume keys do, also when it is at the top already.
            let unmute = muted && (new > value || (new >= 1 && step.shift > 0))
            if new != value || unmute {
                if levels.write(follow.level, value: new, target: target, unmute: unmute) {
                    var stillMuted = muted
                    // Some outputs do not let macOS change their mute: show what is true.
                    if unmute, case .available(_, let now, _) = levels.read(follow.level) { stillMuted = now }
                    follow.reading = .available(value: new, muted: stillMuted, target: target)
                    // The level reached an end it was not at: one tap, never again while it stays there (ADR-0047).
                    if new != value, new <= 0 || new >= 1 { reachedEnd = true }
                } else if !follow.writeFailed {
                    follow.writeFailed = true
                    dexLog("Dexterity: could not set the \(follow.level.rawValue) level")
                }
            }
        }
        following = follow
        publish(LevelIndicator(level: follow.level, reading: follow.reading))
        if reachedEnd { onStep?() }
    }

    private func publish(_ indicator: LevelIndicator) {
        // Another app's keys: that app shows the level (ADR-0038).
        guard indicator.isShown else { return }
        lock.lock()
        let queued = undelivered != nil
        undelivered = indicator
        lock.unlock()
        guard !queued else { return }
        DispatchQueue.main.async {
            self.lock.lock()
            let newest = self.undelivered
            self.undelivered = nil
            self.lock.unlock()
            if let newest { self.onIndicator?(newest) }
        }
    }
}
