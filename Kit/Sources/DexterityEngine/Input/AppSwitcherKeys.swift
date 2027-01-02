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
    /// Every time below is counted from `releaseAskedAt`, set once per hold by whoever ends it first. A Command up that
    /// fails is tried again until `releaseBound` (one attempt is always made, however late); typed keys are swallowed
    /// until `holdingBound`; Quit and a stopping module wait `Slider.Timing.keyQuitTimeout` (1.75 s).
    static let releaseBound: TimeInterval = 1.0
    static let holdingBound: TimeInterval = 1.5

    enum End { case pick, cancel }

    private final class Request {
        let token: UInt64
        let began: TimeInterval
        var lastFrame: TimeInterval
        var desired = 0
        var end: End?
        /// The caller gave up waiting for the worker and posted Command up itself: no more Tab, Shift-Tab or Escape. The
        /// worker still ends the hold with Command up.
        var abandoned = false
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
    private let fileExists: (URL) -> Bool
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

    init(backend: SwitcherKeyBackend, markerURL: URL, isAccessibilityTrusted: @escaping () -> Bool,
         timing: Slider.Timing = Slider.Timing(),
         fileExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.backend = backend
        self.markerURL = markerURL
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.timing = timing
        self.fileExists = fileExists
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
        // Before Command goes down there is nothing to let go of: `work` starts the clock together with `holding`.
        if request === active, holding, releaseAskedAt == nil { releaseAskedAt = Date() }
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

    /// Quit and a stopping keyboard module: nothing pending starts, the active hold (a pick too) becomes a cancel, and we
    /// wait for the worker, until `timeout` after the end was asked for. If that runs out the active hold is abandoned
    /// (the worker posts no more Tab or Escape but still ends with Command up) and, only if Command is held, ONE Command up
    /// is posted from here. The marker stays until the worker has done its own. True if it was idle by itself.
    @discardableResult
    func cancelAndSettle(timeout: TimeInterval) -> Bool {
        cond.lock()
        pending = nil
        if let active, active.end != .cancel {
            active.end = .cancel
        }
        if active != nil, holding, releaseAskedAt == nil { releaseAskedAt = Date() }
        quiet = false
        cond.broadcast()
        let deadline = (releaseAskedAt ?? Date()).addingTimeInterval(timeout)
        while workerRunning {
            if !cond.wait(until: deadline) { break }
        }
        if !workerRunning {
            cond.unlock()
            return true
        }
        active?.abandoned = true
        let held = holding
        cond.broadcast()
        cond.unlock()
        dexLog("Dexterity: the app switcher keys did not finish in time")
        if held { _ = backend.post(.commandUp) }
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
                cond.unlock()
                // Typed keys are swallowed only if there may be a Command to let go of: without a marker the first keys
                // after a start reach the apps and the rules as typed (#203).
                if fileExists(markerURL) {
                    cond.lock()
                    holding = true
                    releaseAskedAt = Date()
                    cond.unlock()
                    clearLeftoversNow()
                }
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

    /// `closed` or Secure Input turns anything that is not a cancel into one, a pick as well; `byUs` only if the slide had
    /// not ended by itself. The frame timeout and the longest duration only end a slide that goes on. Returns `byUs`.
    private func applyEnvironment(_ request: Request, secure: Bool) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        var byUs = false
        if request.end != .cancel, closed || secure {
            byUs = request.end == nil
            request.end = .cancel
        } else if request.end == nil {
            let time = now()
            if time - request.lastFrame > timing.frameTimeout || time - request.began > timing.maxDuration {
                request.end = .cancel
                byUs = true
            }
        }
        if request.end == .cancel, releaseAskedAt == nil { releaseAskedAt = Date() }
        return byUs
    }

    /// One hold, top to bottom. True if the worker ended it (the slider must end the slide). Once Command down was
    /// posted, every way out goes through Command up.
    private func work(_ request: Request) -> Bool {
        func refuse(_ reason: AppSwitchRefusal) -> Bool {
            onRefused?(request.token, reason)
            return false
        }
        cond.lock()
        let skip = closed || request.end == .cancel || request.abandoned
        cond.unlock()
        if skip { return false }
        if backend.userHoldsModifier() { return refuse(.modifierHeld) }
        if backend.secureInputIsOn() { return refuse(.secureInput) }
        if !isAccessibilityTrusted() { return refuse(.accessibility) }
        guard writeMarker() else { return refuse(.cannotProtect) }
        cond.lock()
        let skipNow = closed || request.end == .cancel || request.abandoned
        if !skipNow {
            holding = true
            if request.end != nil, releaseAskedAt == nil { releaseAskedAt = Date() }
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
        /// No Tab, Shift-Tab or Escape once the caller gave up on us.
        func mayPress() -> Bool {
            cond.lock()
            defer { cond.unlock() }
            return !request.abandoned
        }
        func cancel() {
            cond.lock()
            if request.end != .cancel {
                request.end = .cancel
                if releaseAskedAt == nil { releaseAskedAt = Date() }
            }
            cond.unlock()
            stopped = true
        }
        Thread.sleep(forTimeInterval: timing.keyDelay)
        if applyEnvironment(request, secure: backend.secureInputIsOn()) { stopped = true }
        if endOf(request) != .cancel, mayPress() {
            if backend.post(.tab) {
                opened = true
                position = 1
                Thread.sleep(forTimeInterval: timing.keyStepSpacing)
            } else {
                cancel()
            }
        }
        while true {
            if applyEnvironment(request, secure: backend.secureInputIsOn()) { stopped = true }
            cond.lock()
            let end = request.end
            let desired = request.desired
            if end == .cancel || request.abandoned {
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
                guard mayPress() else { continue }
                if backend.post(desired > position ? .tab : .shiftTab) {
                    position += desired > position ? 1 : -1
                    Thread.sleep(forTimeInterval: timing.keyStepSpacing)
                } else {
                    cancel()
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
        if endOf(request) == .cancel, opened {
            // An Escape that could not be posted is tried three times, 20 ms apart.
            for attempt in 0..<3 {
                guard mayPress() else { break }
                if backend.post(.escape) { break }
                if attempt < 2 { Thread.sleep(forTimeInterval: 0.02) }
            }
            Thread.sleep(forTimeInterval: timing.keyDelay)
        }
        let released = postUpUntilItWorks()
        if released { waitUntilCommandReadsUp() }
        if released {
            removeMarker()
        } else {
            dexLog("Dexterity: could not let go of Command; the marker stays for the next start")
        }
        return stopped
    }

    /// Command up, again every tick (at most 0.05 s apart) until `releaseBound` after the end was asked for. One attempt
    /// is always made, however late.
    private func postUpUntilItWorks() -> Bool {
        cond.lock()
        let deadline = (releaseAskedAt ?? Date()).addingTimeInterval(Self.releaseBound)
        cond.unlock()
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
            // The folder is made at start; made again if somebody deleted it meanwhile.
            try FileManager.default.createDirectory(at: markerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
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
