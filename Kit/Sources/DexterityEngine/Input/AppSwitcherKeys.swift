import AppKit
import Carbon.HIToolbox
import DexterityCore

/// One synthetic key of the app switcher (#90, ADR-0044). Dexterity posts exactly these and no other.
enum SwitcherKeyEvent: Equatable, Sendable {
    /// Command goes down and stays down (a modifier: it has no "press", only down and up).
    case commandDown
    case commandUp
    /// A press (down and up) of Tab or Shift-Tab, with Command held.
    case tab
    case shiftTab
    /// A press of Escape with Command held: the switcher closes and picks nothing.
    case escape
}

/// What `AppSwitcherKeys` needs from the Mac. `SystemSwitcherKeys` is the real one; tests pass a fake, so they never
/// post a real key. The default of `EngineDependencies` presses nothing (`NoSwitcherKeys`).
protocol SwitcherKeyBackend: AnyObject {
    /// Posts the event, marked as Dexterity's own. False if it could not be made (nothing was posted). May be called
    /// from any thread, one call at a time.
    func post(_ event: SwitcherKeyEvent) -> Bool
    /// Whether the session's flags say that Command is down now (whoever pressed it).
    func commandIsDown() -> Bool
    /// Whether the user holds Shift, Control, Option or Command.
    func userHoldsModifier() -> Bool
    /// Whether macOS has Secure Input on: it hides typed keys from the key tap.
    func secureInputIsOn() -> Bool
}

/// Presses nothing and sees nothing; every post "works". The default outside `EngineDependencies.live`.
final class NoSwitcherKeys: SwitcherKeyBackend {
    func post(_ event: SwitcherKeyEvent) -> Bool { true }
    func commandIsDown() -> Bool { false }
    func userHoldsModifier() -> Bool { false }
    func secureInputIsOn() -> Bool { false }
}

/// The real keys. Only `EngineDependencies.live` makes one: posting is through `KeySender`, with the synthetic marker,
/// so the key tap lets the events through.
final class SystemSwitcherKeys: SwitcherKeyBackend {
    func post(_ event: SwitcherKeyEvent) -> Bool {
        switch event {
        case .commandDown: return KeySender.post(modifier: Self.command, down: true, flags: .maskCommand)
        case .commandUp: return KeySender.post(modifier: Self.command, down: false, flags: [])
        case .tab: return KeySender.press(keyCode: Self.tab, flags: .maskCommand)
        case .shiftTab: return KeySender.press(keyCode: Self.tab, flags: [.maskCommand, .maskShift])
        case .escape: return KeySender.press(keyCode: Self.escape, flags: .maskCommand)
        }
    }

    func commandIsDown() -> Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
    }

    func userHoldsModifier() -> Bool {
        !CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty
    }

    func secureInputIsOn() -> Bool { IsSecureEventInputEnabled() }

    private static let command = UInt16(kVK_Command)
    private static let tab = UInt16(kVK_Tab)
    private static let escape = UInt16(kVK_Escape)
}

/// The one owner of the synthetic Command key of the app switcher (#90, ADR-0044). Only `Slider` uses it.
///
/// Holding a key that macOS would not let go of by itself is of the failure class of the held pointer (ADR-0036), and
/// worse: after `kill -9` Command stays down until someone presses it. So the whole of it is ONE state machine, and every
/// transition that posts is one critical section, so that no interleaving of the queues can be reached:
///
/// - **One state** under `lock`: `idle`, `pressing` (Command is going down), `held`, `releasing`. At most one hold at a
///   time. A begin that comes while the state is not idle waits its turn on the posting queue and is dropped if it ended
///   meanwhile; it never starts during a release, whoever runs the release.
/// - **`gate` covers whole transitions**: look at the state, post, update the state, all under `gate`. Command down checks
///   that the hold is alive and that nothing is closed right before it posts. A release (Escape if the switcher was
///   opened, about 50 ms, Command up, marker removed, idle) is one critical section.
/// - **A release is claimed once** (held → releasing, under `lock`). Whoever does not get the claim posts nothing. There
///   is never an Escape after Command up.
/// - **A stuck poster** (inside the backend, holding `gate`) is the one exception. A forced release (the watchdog, Quit)
///   waits for `gate` at most `keyGateWait` in all, then posts Command up alone, without `gate`, and raises `epoch`. A
///   poster that comes back and finds the epoch changed lets go of what it did (Command up again if it had pressed
///   Command down; never an Escape) and finishes the hold. The marker stays until then.
/// - **`isHolding`** is true from just before Command goes down until Command up was posted successfully, a release
///   included. A failed Command up keeps the state `releasing`, the marker and `isHolding`; the watchdog tries again.
/// - **Escape only if Tab was posted**: a cancel before the first Tab is Command up alone. A pick that comes before the
///   first Tab still posts it, catches up (one budget per hold) and picks; one that cannot catch up cancels, never a
///   wrong app. A post that fails moves no position.
/// - **The watchdog is its own**: a timer on `watchdogQueue`, neither main, nor the input thread, nor the posting queue.
///   No frame for `frameTimeout`, a hold older than `maxDuration`, or Secure Input (checked on every tick): it releases
///   and asks the slider to end the slide.
/// - **The marker** is written before Command goes down and removed after it is up. If it cannot be written, nothing
///   is pressed. A start that finds it lets go of Command if it still reads as down (`clearLeftovers`).
/// - **Never begun** (nothing is pressed, `onRefused` says why): the user holds a modifier, Secure Input is on,
///   Accessibility is missing, the marker cannot be written, Command could not be pressed.
///
/// Locks: `lock` guards the state and is never held while posting, sleeping or calling out; `gate` serialises posts and
/// is taken without `lock`. The slider calls in with its own lock held (slider → keys, never the other way): `begin`,
/// `frame`, `finish` only take `lock` and queue work.
final class AppSwitcherKeys {
    enum Phase: Equatable {
        case idle, pressing, held, releasing
    }

    enum Release: Equatable {
        /// Command up: macOS switches to the app that is selected.
        case pick
        /// Escape (if the switcher is open), then Command up: macOS picks nothing.
        case cancel
    }

    struct Entry {
        var token: UInt64
        var began: TimeInterval
        var lastFrame: TimeInterval
        /// The position the fingers are at (0: the app you were in), and the one the switcher shows.
        var desired = 0
        var position = 0
        /// The opening Tab was posted: the switcher is open and steps may follow.
        var opened = false
        /// A Tab was not posted: the switcher is not where the fingers are, so nothing is picked.
        var failed = false
        var release: Release?
        /// Steps posted after the release was asked for.
        var catchUp = 0
        var drainQueued = false
        /// Decided when the release was claimed.
        var escapeWanted = false
        var escaped = false
    }

    /// The most steps a pick catches up with after the fingers lifted, in all for a hold: well inside the watchdog's 0.5 s.
    static let maxCatchUp = 16

    let queue = DispatchQueue(label: "app.dexterity.switcherkeys", qos: .userInteractive)
    let watchdogQueue = DispatchQueue(label: "app.dexterity.switcherkeys.watchdog", qos: .userInteractive)

    /// The watchdog or Secure Input ended this hold: the slider ends the slide. Called with no lock held.
    var onStopped: ((UInt64) -> Void)?
    /// Nothing was pressed, for this reason. Called with no lock held.
    var onRefused: ((UInt64, AppSwitchRefusal) -> Void)?

    private let backend: SwitcherKeyBackend
    private let markerURL: URL
    private let isAccessibilityTrusted: () -> Bool
    private let timing: Slider.Timing
    private let now: () -> TimeInterval

    private let lock = NSLock()
    private let gate = NSLock()
    private var accepting = true
    /// The slides that began and have not ended: the one that holds Command (`current`), and those waiting their turn.
    private var entries: [UInt64: Entry] = [:]
    private var current: UInt64?
    private var phase = Phase.idle
    /// Raised by a forced release that did not wait for a stuck poster.
    private var epoch: UInt64 = 0
    /// Someone is inside `backend.post` (and holds `gate`).
    private var posterInFlight = false
    /// Command ups that were posted around a stuck poster and are not through yet: the poster that comes back waits for
    /// them (bounded, ten gate waits: the up may itself be slow, and a new hold must not start before it is through) before it removes the marker and lets a new hold begin, so an old up cannot land in a new hold.
    private let bypasses = DispatchGroup()
    /// How many of those ups were posted successfully (a failed one must not let the late poster call it done).
    private var bypassUpsPosted = 0
    private var watchdog: DispatchSourceTimer?

    init(backend: SwitcherKeyBackend, markerURL: URL, isAccessibilityTrusted: @escaping () -> Bool,
         timing: Slider.Timing = Slider.Timing(),
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.backend = backend
        self.markerURL = markerURL
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.timing = timing
        self.now = now
    }

    // MARK: - From the slider (its lock held: these only take `lock` and queue work)

    /// A slide that switches apps began. Command goes down on `queue`, never here. False if closed.
    @discardableResult
    func begin(token: UInt64) -> Bool {
        lock.lock()
        guard accepting else {
            lock.unlock()
            return false
        }
        let time = now()
        entries[token] = Entry(token: token, began: time, lastFrame: time)
        startWatchdogLocked()
        lock.unlock()
        queue.async { self.runBegin(token) }
        return true
    }

    /// A frame of the slide: where the fingers are now (0: the app you were in) and the heartbeat. The steps are posted
    /// coalesced, in order, on `queue`.
    func frame(token: UInt64, position: Int) {
        lock.lock()
        guard var entry = entries[token], entry.release == nil else {
            lock.unlock()
            return
        }
        entry.lastFrame = now()
        entry.desired = position
        let kick = current == token && phase == .held && entry.opened && entry.desired != entry.position && !entry.drainQueued
        if kick { entry.drainQueued = true }
        entries[token] = entry
        lock.unlock()
        if kick { queue.async { self.drain(token) } }
    }

    /// The slide is over: one release, a pick or a cancel. The first call counts; later ones change nothing, and a slide
    /// that was refused or never existed has nothing to release.
    func finish(token: UInt64, pick: Bool) {
        lock.lock()
        guard var entry = entries[token], entry.release == nil else {
            lock.unlock()
            return
        }
        entry.release = pick ? .pick : .cancel
        // The watchdog gives the release as long after the lift as it gives a frame.
        entry.lastFrame = now()
        entries[token] = entry
        lock.unlock()
        queue.async { self.runRelease(token) }
    }

    /// Whether Command may be down because of Dexterity: from just before it goes down until Command up was posted
    /// successfully. A key the user types now is swallowed.
    var isHolding: Bool {
        lock.lock()
        defer { lock.unlock() }
        return phase != .idle
    }

    // MARK: - Quit and a module that stops

    /// No hold begins after this.
    func close() {
        lock.lock()
        accepting = false
        lock.unlock()
    }

    /// Waits until the state is idle, whichever queue releases, for `timeout` at most; then forces the release from here
    /// (which waits for a stuck poster at most `keyGateWait` more). True if it was idle by itself.
    @discardableResult
    func settleForQuit(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let idle = phase == .idle && entries.isEmpty
            lock.unlock()
            if idle { return true }
            Thread.sleep(forTimeInterval: 0.001)
        }
        lock.lock()
        for token in entries.keys where token != current { entries[token] = nil }
        lock.unlock()
        forceRelease()
        return false
    }

    /// Waits until `queue` has done what was queued so far (tests).
    @discardableResult
    func waitUntilIdle(timeout: TimeInterval = 10) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// The state in words (tests, when an invariant fails).
    var debugDescription: String {
        lock.lock()
        defer { lock.unlock() }
        return "phase \(phase), current \(String(describing: current)), entries \(entries.mapValues { "\($0.release.map { "\($0)" } ?? "-") opened \($0.opened) pos \($0.position)/\($0.desired)" }), epoch \(epoch), posterInFlight \(posterInFlight), watchdog \(watchdog != nil)"
    }

    /// Whether the marker file is there (tests).
    var markerExists: Bool { FileManager.default.fileExists(atPath: markerURL.path) }

    // MARK: - After a crash

    /// Once at start, before any slide: a marker means the last run may have died with Command down. Command is let go
    /// (Escape first, so nothing is picked) only if it still reads as down; otherwise only the marker goes, because a
    /// stray Escape must not reach the user's app. Without Accessibility nothing can be posted: the marker stays. It also
    /// stays if the release could not be posted.
    func clearLeftovers() {
        queue.async { [self] in
            guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
            guard isAccessibilityTrusted() else {
                dexLog("Dexterity: Command may have been left down by an earlier run, but Accessibility is off; trying again at the next start")
                return
            }
            gate.lock()
            defer { gate.unlock() }
            lock.lock()
            guard phase == .idle else {
                lock.unlock()
                return
            }
            phase = .releasing
            lock.unlock()
            var released = true
            if backend.commandIsDown() {
                dexLog("Dexterity: Command was left down by an earlier run; letting go of it")
                let escape = poster(.escape)
                if !escape.late {
                    Thread.sleep(forTimeInterval: timing.keyDelay)
                    released = poster(.commandUp).ok
                }
            }
            lock.lock()
            if phase == .releasing && current == nil { phase = .idle }
            lock.unlock()
            if released {
                removeMarker()
            } else {
                dexLog("Dexterity: could not let go of Command; trying again at the next start")
            }
        }
    }

    // MARK: - On the queue

    private func runBegin(_ token: UInt64) {
        lock.lock()
        guard accepting, let wanted = entries[token], wanted.release != .cancel else {
            entries[token] = nil
            stopWatchdogIfIdleLocked()
            lock.unlock()
            return
        }
        lock.unlock()

        if backend.userHoldsModifier() { return refuse(token, .modifierHeld) }
        if backend.secureInputIsOn() { return refuse(token, .secureInput) }
        if !isAccessibilityTrusted() { return refuse(token, .accessibility) }

        // Whole transition under the gate. A poster that is stuck does not block this queue for ever: look again later.
        guard gate.lock(before: Date(timeIntervalSinceNow: 0.05)) else { return retryBegin(token) }
        lock.lock()
        guard accepting, let entry = entries[token], entry.release != .cancel else {
            // Ended or closed while it waited: nothing was pressed, nothing is released.
            entries[token] = nil
            stopWatchdogIfIdleLocked()
            lock.unlock()
            gate.unlock()
            return
        }
        guard phase == .idle else {
            lock.unlock()
            gate.unlock()
            return retryBegin(token)
        }
        // Claimed in the same critical section as the look at the entry: from here the watchdog sees this hold.
        phase = .pressing
        current = token
        lock.unlock()
        // Before Command goes down: if this cannot be written, nothing is pressed.
        let wrote = writeMarker()
        lock.lock()
        guard wrote, phase == .pressing, current == token else {
            // Cannot be written, or a forced release ended it while the marker was written: nothing was pressed.
            let ended = wrote
            finishHoldLocked()
            lock.unlock()
            removeMarker()
            gate.unlock()
            if ended { onStopped?(token) } else { onRefused?(token, .cannotProtect) }
            return
        }
        lock.unlock()
        let down = poster(.commandDown)
        if down.late {
            gate.unlock()
            onStopped?(token)
            return
        }
        guard down.ok else {
            // Nothing went down: no Command up, no marker.
            lock.lock()
            finishHoldLocked()
            lock.unlock()
            removeMarker()
            gate.unlock()
            onRefused?(token, .cannotProtect)
            return
        }
        lock.lock()
        if phase == .pressing && current == token { phase = .held }
        lock.unlock()
        gate.unlock()

        Thread.sleep(forTimeInterval: timing.keyDelay)

        // The opening Tab, unless the slide was cancelled meanwhile (a pick still opens it: a quick flick).
        gate.lock()
        lock.lock()
        let mayOpen = phase == .held && current == token && entries[token]?.release != .cancel
        lock.unlock()
        var openFailed = false
        if mayOpen {
            let tab = poster(.tab)
            if tab.late {
                gate.unlock()
                onStopped?(token)
                return
            }
            lock.lock()
            if tab.ok {
                // Tab opens the switcher with the next app selected: position 1.
                entries[token]?.opened = true
                entries[token]?.position = 1
            } else {
                entries[token]?.release = .cancel
                openFailed = true
            }
            lock.unlock()
        }
        gate.unlock()
        if openFailed { onStopped?(token) }

        drain(token)
        lock.lock()
        let ended = entries[token]?.release != nil
        lock.unlock()
        if ended { runRelease(token) }
    }

    private func retryBegin(_ token: UInt64) {
        queue.asyncAfter(deadline: .now() + 0.005) { self.runBegin(token) }
    }

    private func refuse(_ token: UInt64, _ reason: AppSwitchRefusal) {
        lock.lock()
        entries[token] = nil
        stopWatchdogIfIdleLocked()
        lock.unlock()
        onRefused?(token, reason)
    }

    /// Posts the Tabs the fingers asked for, one per step and in order, each its own transition, until the switcher shows
    /// what the fingers do (or, with a pick, until the budget is spent).
    private func drain(_ token: UInt64) {
        while true {
            gate.lock()
            lock.lock()
            guard current == token, phase == .held, let entry = entries[token], entry.opened, !entry.failed,
                  entry.release == nil || (entry.release == .pick && entry.catchUp < Self.maxCatchUp),
                  entry.desired != entry.position else {
                entries[token]?.drainQueued = false
                lock.unlock()
                gate.unlock()
                return
            }
            let forward = entry.desired > entry.position
            lock.unlock()
            let step = poster(forward ? .tab : .shiftTab)
            if step.late {
                gate.unlock()
                return
            }
            lock.lock()
            if step.ok {
                entries[token]?.position += forward ? 1 : -1
                if entries[token]?.release != nil { entries[token]?.catchUp += 1 }
            } else {
                entries[token]?.failed = true
            }
            lock.unlock()
            gate.unlock()
            Thread.sleep(forTimeInterval: timing.keyStepSpacing)
        }
    }

    private func runRelease(_ token: UInt64) {
        lock.lock()
        guard current == token, phase == .held, let entry = entries[token], entry.release != nil else {
            // A slide that never started and was cancelled is simply forgotten; one that was picked starts, and releases.
            if current != token, entries[token]?.release == .cancel {
                entries[token] = nil
                stopWatchdogIfIdleLocked()
            }
            lock.unlock()
            return
        }
        let pick = entry.release == .pick
        lock.unlock()
        if pick { drain(token) }
        claimAndRelease(forced: false)
    }

    // MARK: - Releasing

    /// Claims the release (held → releasing); whoever does not get the claim posts nothing. A forced one cancels.
    private func claimAndRelease(forced: Bool) {
        lock.lock()
        guard phase == .held || phase == .pressing, let token = current, var entry = entries[token] else {
            lock.unlock()
            return
        }
        phase = .releasing
        let pickable = !forced && entry.release == .pick && entry.opened && !entry.failed && entry.desired == entry.position
        entry.escapeWanted = entry.opened && !pickable
        entries[token] = entry
        lock.unlock()
        if forced {
            guard acquireGateForced() else { return bypass() }
        } else {
            gate.lock()
        }
        releaseUnderGate()
        gate.unlock()
    }

    /// Escape (if the switcher was opened and Escape is wanted), about 50 ms, Command up, the marker removed, idle. Under
    /// `gate`. A failed Command up leaves everything as it is: the watchdog tries again.
    private func releaseUnderGate() {
        lock.lock()
        guard phase == .releasing, let token = current, let entry = entries[token] else {
            // A late poster finished it, or it was never claimed.
            lock.unlock()
            return
        }
        let escape = entry.escapeWanted && !entry.escaped
        lock.unlock()
        if escape {
            let escaped = poster(.escape)
            if escaped.late { return }
            if escaped.ok {
                lock.lock()
                entries[token]?.escaped = true
                lock.unlock()
            }
            Thread.sleep(forTimeInterval: timing.keyDelay)
        }
        let up = poster(.commandUp)
        if up.late { return }
        guard up.ok else {
            dexLog("Dexterity: could not let go of Command; trying again")
            return
        }
        lock.lock()
        finishHoldLocked()
        lock.unlock()
        removeMarker()
    }

    /// Ends the hold: idle, nothing current. Lock.
    private func finishHoldLocked() {
        if let current { entries[current] = nil }
        current = nil
        phase = .idle
        stopWatchdogIfIdleLocked()
    }

    /// The release from a thread that must not wait for ever (the watchdog, Quit, a module that stops): claims it if
    /// nobody has, helps one that stalled, and bypasses a stuck poster after `keyGateWait`.
    private func forceRelease() {
        lock.lock()
        let now = phase
        lock.unlock()
        switch now {
        case .idle:
            return
        case .held, .pressing:
            claimAndRelease(forced: true)
        case .releasing:
            guard acquireGateForced() else { return bypass() }
            releaseUnderGate()
            gate.unlock()
        }
    }

    /// `gate`, waiting for it at most `keyGateWait` in all. Not got and someone is inside the backend: raises the epoch
    /// and gives up (false); the caller bypasses. Not got and nobody is: that holder lets go at once, wait for it.
    private func acquireGateForced() -> Bool {
        if gate.lock(before: Date(timeIntervalSinceNow: timing.keyGateWait)) { return true }
        lock.lock()
        let stuck = posterInFlight
        if stuck {
            epoch &+= 1
            // Before the poster can see the new epoch: it waits for this up (see `poster`).
            bypasses.enter()
        }
        lock.unlock()
        if stuck { return false }
        gate.lock()
        return true
    }

    /// Command up alone, without `gate`: the poster that holds it is stuck. The marker and the state stay; that poster
    /// finishes the hold when it comes back.
    private func bypass() {
        dexLog("Dexterity: a key of the app switcher is stuck; letting go of Command without waiting for it")
        let posted = backend.post(.commandUp)
        if posted {
            lock.lock()
            bypassUpsPosted += 1
            lock.unlock()
        }
        bypasses.leave()
    }

    /// One event; `gate` held by the caller. `late`: a forced release bypassed this poster while it was inside the
    /// backend. The Command up of that release is out already; if this was the one that pressed Command down, it lets go
    /// again (no Escape: no Tab was posted), and the hold is finished here.
    private func poster(_ event: SwitcherKeyEvent) -> (ok: Bool, late: Bool) {
        lock.lock()
        let mine = epoch
        let upsBefore = bypassUpsPosted
        posterInFlight = true
        lock.unlock()
        let ok = backend.post(event)
        lock.lock()
        posterInFlight = false
        let late = epoch != mine
        lock.unlock()
        guard late else { return (ok, false) }
        _ = bypasses.wait(timeout: .now() + 10 * timing.keyGateWait)
        lock.lock()
        // A Command down that came out after the bypassing up needs an up of its own; anything else is covered by an up
        // that was posted (its own, or the bypass).
        var letGo = event == .commandDown ? !ok : ((event == .commandUp && ok) || bypassUpsPosted > upsBefore)
        lock.unlock()
        if !letGo {
            // Command may be down and nobody got it up: this poster does it now (never an Escape: it is late).
            letGo = backend.post(.commandUp)
        }
        guard letGo else {
            // Still down: the state, the marker and `isHolding` stay, and the watchdog tries again.
            dexLog("Dexterity: could not let go of Command after a stuck key; trying again")
            return (ok, true)
        }
        lock.lock()
        finishHoldLocked()
        lock.unlock()
        removeMarker()
        return (ok, true)
    }

    // MARK: - The watchdog

    /// Ends a hold whose frames stopped or that lasts too long, and any hold when Secure Input comes on (looked at on every
    /// tick); a release that failed or stalled is tried again. The timer runs it on `watchdogQueue`; tests call it on a
    /// fake clock. It does not use `queue`.
    func checkWatchdog() {
        lock.lock()
        let time = now()
        var stopped = entries.values.filter {
            time - $0.lastFrame > timing.frameTimeout || time - $0.began > timing.maxDuration
        }.map(\.token)
        let active = phase != .idle
        let everyone = Array(entries.keys)
        lock.unlock()
        if active && backend.secureInputIsOn() { stopped = everyone }
        var releasing = false
        lock.lock()
        for token in stopped {
            if token == current {
                releasing = true
            } else {
                entries[token] = nil
            }
        }
        stopWatchdogIfIdleLocked()
        lock.unlock()
        if releasing {
            dexLog("Dexterity: a switch of apps had no frame for a while, went on too long or lost its keys; letting go of Command")
            forceRelease()
        } else {
            helpStalledRelease()
        }
        for token in stopped { onStopped?(token) }
    }

    /// A release that failed (Command up was not posted) or that nobody is carrying out: try again, if the gate is free.
    private func helpStalledRelease() {
        lock.lock()
        let stalled = phase == .releasing && current != nil
        lock.unlock()
        guard stalled, gate.lock(before: Date(timeIntervalSinceNow: 0.02)) else { return }
        releaseUnderGate()
        gate.unlock()
    }

    private func startWatchdogLocked() {
        guard watchdog == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.schedule(deadline: .now() + timing.watchdogInterval, repeating: timing.watchdogInterval)
        timer.setEventHandler { [weak self] in self?.checkWatchdog() }
        watchdog = timer
        timer.resume()
    }

    private func stopWatchdogIfIdleLocked() {
        guard entries.isEmpty, phase == .idle else { return }
        watchdog?.cancel()
        watchdog = nil
    }

    // MARK: - The marker

    private struct Marker: Encodable {
        let note = "Dexterity holds the Command key for the app switcher. If Dexterity does not let go of it, it does at its next start."
    }

    private func writeMarker() -> Bool {
        do {
            try JSONEncoder().encode(Marker()).write(to: markerURL, options: .atomic)
            return true
        } catch {
            dexLog("Dexterity: apps not switched, the marker could not be written: \(error.localizedDescription)")
            return false
        }
    }

    private func removeMarker() {
        do {
            try FileManager.default.removeItem(at: markerURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            dexLog("Dexterity: could not remove the app switcher marker: \(error.localizedDescription)")
        }
    }
}
