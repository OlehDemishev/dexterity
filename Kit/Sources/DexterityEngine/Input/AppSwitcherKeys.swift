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
/// A key that macOS lets go of only when somebody posts the up is of the failure class of the held pointer, and worse:
/// after `kill -9` it stays down. So ONE worker alone presses, steps, releases, sleeps and touches the marker file;
/// everybody else only writes a request under one condition and signals it. There is no second poster to race: no gate,
/// no epoch, no separate watchdog thread. The worker's own wait is the watchdog, and it needs no frame, no main thread
/// and no timer. (A `CGEvent.post` that hangs means the window server hangs, and a second thread would hang as well: that
/// is not defended against; the marker covers it at the next start.)
///
/// - **Shared, under `cond`**: the active request, the one pending request (a newer begin replaces it), `closed`,
///   `holding`, and when the end was asked for. A request: token, times, where the fingers are, how it ended (the first
///   writer wins: pick or cancel).
/// - **`isHolding`** (typed keys are swallowed) is `holding`, but never longer than `holdingBound` after the end was
///   asked for: whatever goes wrong here must not take the user's keyboard away.
/// - **Escape only if a Tab was posted**; a cancel before the first Tab is Command up alone. A pick posts the opening
///   Tab, catches up (at most `maxCatchUp` steps) and picks on where the fingers are; if it cannot catch up it cancels.
/// - **Command up** that fails is tried again every tick for `releaseBound`; the marker goes only after a successful up.
/// - **Quit and a module that stops** ask for the end and wait for idle (bounded). Only if that fails, one Command up is
///   posted from the caller and the marker stays. Nothing else posts.
/// - Locks: the slider's lock, then `cond`; callbacks (`onStopped`, `onRefused`) come with neither held.
final class AppSwitcherKeys {
    /// The most steps a pick catches up with after the fingers lifted.
    static let maxCatchUp = 16
    /// How long typed keys stay swallowed after the end was asked for, whatever happens.
    static let holdingBound: TimeInterval = 2
    /// How long a Command up that fails is tried again.
    static let releaseBound: TimeInterval = 2

    enum End { case pick, cancel }

    private final class Request {
        let token: UInt64
        let began: TimeInterval
        var lastFrame: TimeInterval
        var desired = 0
        var end: End?
        init(token: UInt64, time: TimeInterval) {
            self.token = token
            began = time
            lastFrame = time
        }
    }

    /// The watchdog or a failed key ended this hold: the slider ends the slide. No lock held.
    var onStopped: ((UInt64) -> Void)?
    /// Nothing was pressed, for this reason. No lock held.
    var onRefused: ((UInt64, AppSwitchRefusal) -> Void)?

    private let backend: SwitcherKeyBackend
    private let markerURL: URL
    private let isAccessibilityTrusted: () -> Bool
    private let timing: Slider.Timing
    private let now: () -> TimeInterval
    private let queue = DispatchQueue(label: "app.dexterity.switcherkeys", qos: .userInteractive)

    private let cond = NSCondition()
    private var active: Request?
    private var pending: Request?
    private var closed = false
    private var holding = false
    private var releaseAskedAt: Date?
    private var leftoversWanted = false
    private var workerRunning = false
    /// The worker waits in its loop with nothing to do (tests: everything asked so far was done).
    private var quiet = false
    /// Quit gave up on a stuck worker and posted Command up itself: the worker posts nothing more when it comes back.
    private var abandoned = false

    init(backend: SwitcherKeyBackend, markerURL: URL, isAccessibilityTrusted: @escaping () -> Bool,
         timing: Slider.Timing = Slider.Timing(),
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.backend = backend
        self.markerURL = markerURL
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.timing = timing
        self.now = now
    }

    // MARK: - From the slider (its lock held: these take `cond` for a moment and nothing else)

    /// A slide that switches apps began. False if closed. A pending one that has not started is replaced.
    @discardableResult
    func begin(token: UInt64) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        guard !closed else { return false }
        pending = Request(token: token, time: now())
        quiet = false
        startWorkerLocked()
        return true
    }

    /// Where the fingers are now (0: the app you were in), and the heartbeat.
    func frame(token: UInt64, position: Int) {
        cond.lock()
        defer { cond.unlock() }
        guard let request = request(token), request.end == nil else { return }
        request.lastFrame = now()
        if request.desired != position {
            request.desired = position
            quiet = false
            cond.broadcast()
        }
    }

    /// The slide is over: a pick or a cancel. The first call counts.
    func finish(token: UInt64, pick: Bool) {
        cond.lock()
        defer { cond.unlock() }
        guard let request = request(token), request.end == nil else { return }
        request.end = pick ? .pick : .cancel
        quiet = false
        if request === active { releaseAskedAt = Date() }
        cond.broadcast()
    }

    /// Whether typed keys are swallowed: from before Command goes down until it is up, but never more than `holdingBound`
    /// after the end was asked for.
    var isHolding: Bool {
        cond.lock()
        defer { cond.unlock() }
        guard holding else { return false }
        guard let asked = releaseAskedAt else { return true }
        return Date().timeIntervalSince(asked) < Self.holdingBound
    }

    /// No hold begins after this; one under way ends as a cancel.
    func close() {
        cond.lock()
        closed = true
        pending = nil
        quiet = false
        cond.broadcast()
        cond.unlock()
    }

    /// Wakes the worker to look at its clock now (tests with a fake clock; the real wait is `watchdogInterval`).
    func checkWatchdog() {
        cond.lock()
        quiet = false
        cond.broadcast()
        cond.unlock()
    }

    /// Waits until nothing is active, pending or held (the worker is done), `timeout` at most. Only if that fails, posts
    /// one Command up from here and leaves the marker. True if it was idle by itself.
    @discardableResult
    func settleForQuit(timeout: TimeInterval) -> Bool {
        if waitUntilIdle(timeout: timeout) { return true }
        dexLog("Dexterity: the app switcher keys did not finish in time; posting Command up")
        cond.lock()
        abandoned = true
        cond.broadcast()
        cond.unlock()
        _ = backend.post(.commandUp)
        return false
    }

    @discardableResult
    func waitUntilIdle(timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        cond.lock()
        defer { cond.unlock() }
        while workerRunning {
            if !cond.wait(until: deadline) { return !workerRunning }
        }
        return true
    }

    /// Waits until the worker has done everything asked so far: idle, or holding the key and waiting for the fingers or a
    /// clock (tests).
    @discardableResult
    func waitUntilQuiet(timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        cond.lock()
        defer { cond.unlock() }
        while workerRunning, !(quiet && pending == nil && !leftoversWanted) {
            if !cond.wait(until: deadline) { return !workerRunning || (quiet && pending == nil && !leftoversWanted) }
        }
        return true
    }

    /// Whether the marker file is there (tests).
    var markerExists: Bool { FileManager.default.fileExists(atPath: markerURL.path) }

    /// The token of the hold the worker has (tests).
    var activeToken: UInt64? {
        cond.lock()
        defer { cond.unlock() }
        return active?.token
    }

    /// The state in words (tests, when an invariant fails).
    var debugDescription: String {
        cond.lock()
        defer { cond.unlock() }
        return "active \(active.map { "\($0.token) end \(String(describing: $0.end))" } ?? "-"), pending \(pending?.token.description ?? "-"), holding \(holding), closed \(closed), worker \(workerRunning)"
    }

    /// Once at start: a marker means the last run may have died with Command down. Done first by the worker.
    func clearLeftovers() {
        cond.lock()
        leftoversWanted = true
        quiet = false
        startWorkerLocked()
        cond.unlock()
    }

    private func request(_ token: UInt64) -> Request? {
        if let active, active.token == token { return active }
        if let pending, pending.token == token { return pending }
        return nil
    }

    // MARK: - The worker (the only code that posts, sleeps or touches the marker)

    private func startWorkerLocked() {
        cond.broadcast()
        guard !workerRunning else { return }
        workerRunning = true
        queue.async { self.workerLoop() }
    }

    private func workerLoop() {
        while true {
            cond.lock()
            if leftoversWanted {
                leftoversWanted = false
                holding = true
                releaseAskedAt = Date()
                cond.unlock()
                clearLeftoversNow()
                cond.lock()
                holding = false
                releaseAskedAt = nil
                cond.broadcast()
                cond.unlock()
                continue
            }
            guard let request = pending else {
                workerRunning = false
                cond.broadcast()
                cond.unlock()
                return
            }
            pending = nil
            active = request
            cond.unlock()
            let stopped = work(request)
            cond.lock()
            active = nil
            holding = false
            releaseAskedAt = nil
            cond.broadcast()
            cond.unlock()
            if stopped { onStopped?(request.token) }
        }
    }

    private func endOf(_ request: Request) -> End? {
        cond.lock()
        defer { cond.unlock() }
        return request.end
    }

    /// One hold, top to bottom. True if the worker ended it (the slider must end the slide).
    private func work(_ request: Request) -> Bool {
        func refuse(_ reason: AppSwitchRefusal) -> Bool {
            onRefused?(request.token, reason)
            return false
        }
        cond.lock()
        abandoned = false
        let skip = closed || request.end == .cancel
        cond.unlock()
        if skip { return false }
        if backend.userHoldsModifier() { return refuse(.modifierHeld) }
        if backend.secureInputIsOn() { return refuse(.secureInput) }
        if !isAccessibilityTrusted() { return refuse(.accessibility) }
        guard writeMarker() else { return refuse(.cannotProtect) }
        cond.lock()
        let skipNow = closed || request.end == .cancel
        if !skipNow {
            holding = true
            if request.end != nil { releaseAskedAt = Date() }
        }
        cond.unlock()
        if skipNow {
            removeMarker()
            return false
        }
        guard backend.post(.commandDown) else {
            cond.lock()
            holding = false
            cond.unlock()
            removeMarker()
            return refuse(.cannotProtect)
        }
        var stopped = false
        var opened = false
        var position = 0
        var catchUp = 0
        func cancel(byUs: Bool) {
            cond.lock()
            if request.end != .cancel {
                request.end = .cancel
                releaseAskedAt = Date()
            }
            cond.unlock()
            if byUs { stopped = true }
        }
        Thread.sleep(forTimeInterval: timing.keyDelay)
        if endOf(request) != .cancel {
            if backend.post(.tab) {
                opened = true
                position = 1
                Thread.sleep(forTimeInterval: timing.keyStepSpacing)
            } else {
                cancel(byUs: true)
            }
        }
        while true {
            let secure = backend.secureInputIsOn()
            cond.lock()
            if abandoned {
                cond.unlock()
                return stopped
            }
            let time = now()
            if request.end == nil, closed || secure || time - request.lastFrame > timing.frameTimeout
                || time - request.began > timing.maxDuration {
                request.end = .cancel
                releaseAskedAt = Date()
                stopped = true
            }
            let end = request.end
            let desired = request.desired
            if end == .cancel {
                cond.unlock()
                break
            }
            if opened, desired != position {
                if end == .pick, catchUp >= Self.maxCatchUp {
                    request.end = .cancel
                    cond.unlock()
                    continue
                }
                cond.unlock()
                if end == .pick { catchUp += 1 }
                if backend.post(desired > position ? .tab : .shiftTab) {
                    position += desired > position ? 1 : -1
                    Thread.sleep(forTimeInterval: timing.keyStepSpacing)
                } else {
                    cancel(byUs: true)
                }
                continue
            }
            if end == .pick {
                cond.unlock()
                break
            }
            quiet = true
            cond.broadcast()
            _ = cond.wait(until: Date().addingTimeInterval(timing.watchdogInterval))
            quiet = false
            cond.unlock()
        }
        cond.lock()
        let gone = abandoned
        cond.unlock()
        if gone { return stopped }
        let cancelled = endOf(request) == .cancel
        if cancelled, opened {
            _ = backend.post(.escape)
            Thread.sleep(forTimeInterval: timing.keyDelay)
        }
        cond.lock()
        let goneNow = abandoned
        cond.unlock()
        if goneNow { return stopped }
        let released = postUpUntilItWorks()
        if released { waitUntilCommandReadsUp() }
        if released {
            removeMarker()
        } else {
            dexLog("Dexterity: could not let go of Command; the marker stays for the next start")
        }
        return stopped
    }

    /// Command up, again every tick (at most 0.05 s apart) for `releaseBound`.
    private func postUpUntilItWorks() -> Bool {
        let deadline = Date().addingTimeInterval(Self.releaseBound)
        while true {
            if backend.post(.commandUp) { return true }
            guard Date() < deadline else { return false }
            cond.lock()
            _ = cond.wait(until: Date().addingTimeInterval(min(timing.watchdogInterval, 0.05)))
            cond.unlock()
        }
    }

    /// A key typed right now must not still see Command down (it would become Command-Q): at most 50 ms.
    private func waitUntilCommandReadsUp() {
        let deadline = Date().addingTimeInterval(0.05)
        while backend.commandIsDown(), Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
    }

    private func clearLeftoversNow() {
        guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
        guard isAccessibilityTrusted() else {
            dexLog("Dexterity: Command may have been left down by an earlier run, but Accessibility is off; trying again at the next start")
            return
        }
        if backend.commandIsDown() {
            dexLog("Dexterity: Command was left down by an earlier run; letting go of it")
            _ = backend.post(.escape)
            Thread.sleep(forTimeInterval: timing.keyDelay)
            guard postUpUntilItWorks() else {
                dexLog("Dexterity: could not let go of Command; trying again at the next start")
                return
            }
            waitUntilCommandReadsUp()
        }
        removeMarker()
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
