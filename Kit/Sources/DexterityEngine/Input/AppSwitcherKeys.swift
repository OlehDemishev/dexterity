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
/// worse: after `kill -9` Command stays down until someone presses it. So:
///
/// - Every slide that holds Command is a `Hold`, known here from the moment `begin` is called until its release is
///   posted. Everything that posts runs on `queue`, one thing at a time: Command down, about 50 ms, Tab; then one Tab
///   or Shift-Tab per step; at the end, for a pick Command up, for every other end Escape, about 50 ms, Command up.
/// - **Exactly one release per hold**: `finish` asks once (a second ask changes nothing). A release is Escape then
///   Command up (a pick has only Command up) and Command up is always last.
/// - **The watchdog is its own**: a timer on `watchdogQueue`, which is neither main, nor the input thread, nor `queue`.
///   No frame for `frameTimeout`, or the hold older than `maxDuration`, or Secure Input coming on: it posts the release
///   itself, directly from its queue, whatever `queue` is doing, and asks the slider to end the slide. A release that
///   is forced ignores what the state says (it was "released" already, `queue` may be stuck in the middle of it).
/// - **A forced release and a stuck poster**: every post goes through `gate` after checking that its hold is still
///   there, so nothing is posted for a hold that was released. A poster stuck inside the backend may finish later: if
///   it was the one that pressed Command down, it sees the hold gone and releases again.
/// - **A marker file** is written before Command goes down, and removed after it is up. If it cannot be written,
///   nothing is pressed. A start that finds it lets go of Command if it still reads as down (`clearLeftovers`).
/// - **Never begun** (nothing is pressed, `onRefused` says why): the user holds a modifier, Secure Input is on,
///   Accessibility is missing, the marker cannot be written. (That the key tap is not running is the slider's to say.)
///
/// Locks: `lock` guards the state and is never held while posting, sleeping or calling out. `gate` serialises posts.
/// The slider calls in with its own lock held (slider → keys, never the other way): `begin`, `frame`, `finish` only
/// take `lock` and queue work.
final class AppSwitcherKeys {
    struct Hold {
        var token: UInt64
        var began: TimeInterval
        var lastFrame: TimeInterval
        /// The position the fingers are at (0: the app you were in), and the one the switcher shows.
        var desired = 0
        var position = 0
        /// Set before Command goes down, so "may be down" is never missed. Until the release is posted.
        var commandMayBeDown = false
        /// The opening Tab was posted: steps may follow.
        var ready = false
        var release: Release?
        var drainQueued = false
    }

    enum Release: Equatable {
        /// Command up: macOS switches to the app that is selected.
        case pick
        /// Escape, then Command up: macOS picks nothing.
        case cancel
    }

    /// The most steps a pick catches up with after the fingers lifted: a switcher that is behind the fingers is
    /// brought to them first, but a runaway stops.
    static let maxCatchUp = 32

    let queue = DispatchQueue(label: "app.dexterity.switcherkeys", qos: .userInteractive)
    let watchdogQueue = DispatchQueue(label: "app.dexterity.switcherkeys.watchdog", qos: .userInteractive)

    /// The watchdog or Secure Input ended this hold: the slider ends the slide. Called with no lock held.
    var onStopped: ((UInt64) -> Void)?
    /// Nothing was pressed, for this reason. Called with no lock held, on `queue`.
    var onRefused: ((UInt64, AppSwitchRefusal) -> Void)?

    private let backend: SwitcherKeyBackend
    private let markerURL: URL
    private let isAccessibilityTrusted: () -> Bool
    private let timing: Slider.Timing
    private let now: () -> TimeInterval

    private let lock = NSLock()
    private let gate = NSLock()
    /// How long a forced release waits for the gate before it posts without it.
    private let gateWait: TimeInterval = 0.2
    private var accepting = true
    private var holds: [UInt64: Hold] = [:]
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
        holds[token] = Hold(token: token, began: time, lastFrame: time)
        startWatchdogLocked()
        lock.unlock()
        queue.async { self.runBegin(token) }
        return true
    }

    /// A frame of the slide: where the fingers are now (0: the app you were in; steps are counted by the slider) and
    /// the heartbeat. The steps are posted coalesced, in order, on `queue`.
    func frame(token: UInt64, position: Int) {
        lock.lock()
        guard var hold = holds[token], hold.release == nil else {
            lock.unlock()
            return
        }
        hold.lastFrame = now()
        hold.desired = position
        let kick = hold.ready && hold.desired != hold.position && !hold.drainQueued
        if kick { hold.drainQueued = true }
        holds[token] = hold
        lock.unlock()
        if kick { queue.async { self.drain(token) } }
    }

    /// The slide is over: one release, a pick or a cancel. The first call counts; later ones change nothing, and a
    /// hold that was refused or never existed has nothing to release.
    func finish(token: UInt64, pick: Bool) {
        lock.lock()
        guard var hold = holds[token], hold.release == nil else {
            lock.unlock()
            return
        }
        hold.release = pick ? .pick : .cancel
        // The watchdog gives the release as long after the lift as it gives a frame.
        hold.lastFrame = now()
        holds[token] = hold
        lock.unlock()
        queue.async { self.runRelease(token) }
    }

    /// Whether Command may be down because of Dexterity: from just before it goes down until the release is posted.
    /// A key the user types now is swallowed (the engine asks).
    var isHolding: Bool {
        lock.lock()
        defer { lock.unlock() }
        return holds.values.contains { $0.commandMayBeDown }
    }

    // MARK: - Quit

    /// No hold begins after this.
    func close() {
        lock.lock()
        accepting = false
        lock.unlock()
    }

    /// Quit: waits until what is queued has run, for `timeout` at most. If `queue` is stuck, the release is posted
    /// from here. True if it was done by the queue.
    @discardableResult
    func settleForQuit(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        if done.wait(timeout: .now() + timeout) == .success { return true }
        releaseNow(tokens: nil)
        return false
    }

    /// Waits until `queue` has done what was queued so far (tests).
    @discardableResult
    func waitUntilIdle(timeout: TimeInterval = 10) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// Whether the marker file is there (tests).
    var markerExists: Bool { FileManager.default.fileExists(atPath: markerURL.path) }

    // MARK: - After a crash

    /// Once at start, before any slide: a marker means the last run may have died with Command down. Command is let go
    /// (Escape first, so nothing is picked) only if it still reads as down; otherwise only the marker goes, because a
    /// stray Escape must not reach the user's app. A marker stays if the release could not be posted.
    func clearLeftovers() {
        queue.async { [self] in
            guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
            if backend.commandIsDown() {
                dexLog("Dexterity: Command was left down by an earlier run; letting go of it")
                gate.lock()
                let escaped = backend.post(.escape)
                gate.unlock()
                if escaped { Thread.sleep(forTimeInterval: timing.keyDelay) }
                gate.lock()
                let released = backend.post(.commandUp)
                gate.unlock()
                guard released else {
                    dexLog("Dexterity: could not let go of Command; trying again at the next start")
                    return
                }
            }
            removeMarker()
        }
    }

    // MARK: - On the queue

    private func runBegin(_ token: UInt64) {
        lock.lock()
        guard accepting, let hold = holds[token], hold.release == nil else {
            // Over before it began (a lift at once, or a quit): nothing was pressed, so nothing needs releasing.
            holds[token] = nil
            stopWatchdogIfIdleLocked()
            lock.unlock()
            return
        }
        lock.unlock()

        if backend.userHoldsModifier() { return refuse(token, .modifierHeld) }
        if backend.secureInputIsOn() { return refuse(token, .secureInput) }
        if !isAccessibilityTrusted() { return refuse(token, .accessibility) }
        // Before Command goes down: if this cannot be written, nothing is pressed.
        guard writeMarker() else { return refuse(token, .cannotProtect) }

        lock.lock()
        guard accepting, var current = holds[token], current.release == nil else {
            holds[token] = nil
            stopWatchdogIfIdleLocked()
            lock.unlock()
            removeMarker()
            return
        }
        current.commandMayBeDown = true
        holds[token] = current
        lock.unlock()

        guard post(.commandDown, for: token, whileHeld: false) else {
            // Nothing went down. The up is for the case an event went out after all.
            _ = post(.commandUp, for: nil, whileHeld: false)
            drop(token)
            removeMarker()
            return onRefusedCall(token, .cannotProtect)
        }
        // A forced release (the watchdog, Quit) ran while Command was going down: whoever ran it did not know the
        // down was in flight, so it is let go of again, here.
        guard isHeld(token) else {
            releasePosts(cancel: true)
            removeMarker()
            return
        }
        Thread.sleep(forTimeInterval: timing.keyDelay)
        // A lift before the first Tab: no Tab, the release is queued behind this.
        guard isHeld(token, notReleased: true) else { return }
        _ = post(.tab, for: token, whileHeld: true)
        lock.lock()
        if var opened = holds[token] {
            // Tab opens the switcher with the next app selected: position 1.
            opened.position = 1
            opened.ready = true
            holds[token] = opened
        }
        lock.unlock()
        drain(token)
    }

    /// Posts the Tabs the fingers asked for, one per step and in order, until the switcher shows what the fingers do
    /// (or, with a pick, up to `maxCatchUp` steps).
    private func drain(_ token: UInt64) {
        var made = 0
        while true {
            lock.lock()
            guard var hold = holds[token], hold.ready,
                  hold.release == nil || (hold.release == .pick && made < Self.maxCatchUp) else {
                if var hold = holds[token] {
                    hold.drainQueued = false
                    holds[token] = hold
                }
                lock.unlock()
                return
            }
            let delta = hold.desired - hold.position
            guard delta != 0 else {
                hold.drainQueued = false
                holds[token] = hold
                lock.unlock()
                return
            }
            let forward = delta > 0
            hold.position += forward ? 1 : -1
            holds[token] = hold
            lock.unlock()
            _ = post(forward ? .tab : .shiftTab, for: token, whileHeld: true)
            made += 1
            Thread.sleep(forTimeInterval: timing.keyStepSpacing)
        }
    }

    private func runRelease(_ token: UInt64) {
        lock.lock()
        guard let hold = holds[token] else {
            // A forced release did it.
            lock.unlock()
            return
        }
        let release = hold.release ?? .cancel
        let down = hold.commandMayBeDown
        lock.unlock()
        if down {
            if release == .pick { drain(token) }
            releasePosts(cancel: release == .cancel)
        }
        drop(token)
        removeMarker()
    }

    // MARK: - The watchdog

    /// Ends every hold whose frames stopped or that lasts too long, and all of them when Secure Input comes on. The
    /// timer runs it on `watchdogQueue`; tests call it on a fake clock. It does not use `queue`.
    func checkWatchdog() {
        lock.lock()
        let time = now()
        var stale = holds.values.filter {
            time - $0.lastFrame > timing.frameTimeout || time - $0.began > timing.maxDuration
        }.map(\.token)
        let anyDown = holds.values.contains { $0.commandMayBeDown }
        lock.unlock()
        if stale.isEmpty, anyDown, backend.secureInputIsOn() {
            lock.lock()
            stale = Array(holds.keys)
            lock.unlock()
        }
        guard !stale.isEmpty else { return }
        dexLog("Dexterity: a switch of apps had no frame for a while, went on too long or lost its keys; letting go of Command")
        releaseNow(tokens: Set(stale))
        for token in stale { onStopped?(token) }
    }

    /// Posts the release for these holds (all, if nil) from the calling thread, and forgets them. Whatever their
    /// state says: a hold that is "released" already may be stuck in the middle of it. Nothing is posted for a hold
    /// that never pressed Command.
    private func releaseNow(tokens: Set<UInt64>?) {
        lock.lock()
        let chosen = holds.values.filter { tokens?.contains($0.token) ?? true }
        let down = chosen.contains { $0.commandMayBeDown }
        for hold in chosen { holds[hold.token] = nil }
        stopWatchdogIfIdleLocked()
        lock.unlock()
        if down { releasePosts(cancel: true, waitForGate: true) }
        if !chosen.isEmpty { removeMarker() }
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
        guard holds.isEmpty else { return }
        watchdog?.cancel()
        watchdog = nil
    }

    // MARK: - Posting

    /// A hold is there (and, with `notReleased`, nobody has asked for its release).
    private func isHeld(_ token: UInt64, notReleased: Bool = false) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let hold = holds[token] else { return false }
        return !notReleased || hold.release == nil
    }

    private func drop(_ token: UInt64) {
        lock.lock()
        holds[token] = nil
        stopWatchdogIfIdleLocked()
        lock.unlock()
    }

    /// One event, if the hold it belongs to is still there when the gate is got. `token` nil: always.
    /// `whileHeld`: also needs Command to be down by this hold (a Tab after the release would hit the app).
    private func post(_ event: SwitcherKeyEvent, for token: UInt64?, whileHeld: Bool) -> Bool {
        gate.lock()
        defer { gate.unlock() }
        if let token, whileHeld {
            lock.lock()
            let alive = holds[token]?.commandMayBeDown == true
            lock.unlock()
            guard alive else { return false }
        }
        return backend.post(event)
    }

    /// The release: Escape (a cancel), about 50 ms, Command up. Command up is always last and is posted even if
    /// Escape could not be.
    private func releasePosts(cancel: Bool, waitForGate: Bool = false) {
        if cancel {
            postUnconditionally(.escape, waitForGate: waitForGate)
            Thread.sleep(forTimeInterval: timing.keyDelay)
        }
        postUnconditionally(.commandUp, waitForGate: waitForGate)
    }

    private func postUnconditionally(_ event: SwitcherKeyEvent, waitForGate: Bool) {
        // A poster stuck inside the backend holds the gate: a forced release waits a moment, then posts anyway.
        let got = waitForGate ? gate.lock(before: Date(timeIntervalSinceNow: gateWait)) : { gate.lock(); return true }()
        defer { if got { gate.unlock() } }
        if !backend.post(event) { dexLog("Dexterity: could not post a key of the app switcher") }
    }

    private func refuse(_ token: UInt64, _ reason: AppSwitchRefusal) {
        drop(token)
        onRefusedCall(token, reason)
    }

    private func onRefusedCall(_ token: UInt64, _ reason: AppSwitchRefusal) {
        onRefused?(token, reason)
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
