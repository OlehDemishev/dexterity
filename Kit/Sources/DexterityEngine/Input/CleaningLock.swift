import Foundation
import DexterityCore

/// What the key tap needs from the cleaning lock (ADR-0060). Input thread.
protocol KeyCleaning: AnyObject {
    var isLocked: Bool { get }
    /// Locked, or a release is still to be swallowed: the tap must go on seeing releases and modifier changes.
    var watches: Bool { get }
    /// The one decision about a user's key event while `watches`.
    func judge(_ event: KeyEvent) -> CleaningVerdict
    /// macOS disabled the tap: events were missed.
    func tapFailed()
}

/// The cleaning lock as it runs: the `CleaningLock` machine under a lock of its own, so that the key tap (input thread), the
/// timer (a queue of its own) and the window's clock (main) can each end it without waiting for another. The deadline is a
/// monotonic time fixed at the start. A hung main thread therefore never keeps the keyboard. Nothing it sees is stored, logged or
/// reported (ADR-0015).
final class CleaningLockController: KeyCleaning, @unchecked Sendable {
    static let defaultWatchInterval: TimeInterval = 0.25
    /// How long after the end the release of a swallowed key is waited for: a keyboard may have been switched off meanwhile.
    static let releaseWait: TimeInterval = 60

    struct Environment {
        /// Seconds, monotonic.
        var now: () -> TimeInterval
        var secureInputIsOn: () -> Bool = { false }
        var isAccessibilityTrusted: () -> Bool = { true }
        /// How often the timer looks.
        var watchInterval: TimeInterval = CleaningLockController.defaultWatchInterval
    }

    private let environment: Environment
    private let lock = NSLock()
    private var machine = CleaningLock()
    private var session = 0
    /// When the lock was first seen to be over with releases still owed.
    private var overSince: TimeInterval?
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "app.dexterity.cleaning", qos: .userInteractive)

    /// Told once of every lock that ended, from whichever thread ended it, with no lock held. Set before the first `begin`.
    var onEnded: ((CleaningEnd) -> Void)?

    init(environment: Environment) {
        self.environment = environment
    }

    var isLocked: Bool { change { ($0.isLocked, nil) } }
    var watches: Bool { change { ($0.isLocked || $0.owesKeyUps, nil) } }

    /// The lock takes hold.
    func begin(duration: TimeInterval, locksPointer: Bool) {
        lock.lock()
        session += 1
        machine.start(now: environment.now(), duration: duration, locksPointer: locksPointer)
        timer?.cancel()
        // Strict: macOS puts off other timers of an app in the background, here by up to 0.1 s.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + environment.watchInterval, repeating: environment.watchInterval)
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
        lock.unlock()
    }

    /// Every end from outside. Safe to call at any time, any number of times, from any thread.
    func end(_ reason: CleaningEnd) {
        change { ((), $0.end(reason) ? reason : nil) }
    }

    func judge(_ event: KeyEvent) -> CleaningVerdict {
        let now = environment.now()
        return change { machine in
            let result = machine.key(event, now: now)
            return (result.verdict, result.ended)
        }
    }

    /// A button or scroll: true swallows it. Input thread.
    func swallows(_ event: CleaningPointerEvent) -> Bool {
        let now = environment.now()
        return change { machine in
            let result = machine.pointer(event, now: now)
            return (result.swallow, result.ended)
        }
    }

    func tapFailed() { end(.tapDisabled) }

    /// The running lock, for its window; also one of the three that look at the clock.
    func progress() -> CleaningProgress? {
        let now = environment.now()
        return change { machine in
            let ended = machine.timeUp(now: now)
            guard machine.isLocked else { return (nil, ended) }
            return (CleaningProgress(session: session, secondsLeft: machine.timeLeft(now: now),
                                     commandProgress: machine.commandProgress(now: now)), ended)
        }
    }

    /// The timer. Also looks at what no event tells: Secure Input (the tap is then blind) and the permission.
    private func tick() {
        guard watches else { return }
        // The time first: nothing that could be slow may stand before the deadline.
        let now = environment.now()
        change { ((), $0.timeUp(now: now)) }
        if waitedLongEnough(now: now) { return end(.stopped) }
        if environment.secureInputIsOn() { return end(.secureInput) }
        if !environment.isAccessibilityTrusted() { end(.accessibility) }
    }

    /// Whether a release has been owed for so long after the end that it will not come any more.
    private func waitedLongEnough(now: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !machine.isLocked, machine.owesKeyUps else {
            overSince = nil
            return false
        }
        let since = overSince ?? now
        overSince = since
        return now - since >= Self.releaseWait
    }

    /// Runs `body` on the machine; says that the lock ended, and stops the timer once nothing is left to watch.
    @discardableResult
    private func change<T>(_ body: (inout CleaningLock) -> (T, CleaningEnd?)) -> T {
        lock.lock()
        let (result, ended) = body(&machine)
        if !machine.isLocked, !machine.owesKeyUps {
            timer?.cancel()
            timer = nil
        }
        lock.unlock()
        if let ended { onEnded?(ended) }
        return result
    }

    deinit { timer?.cancel() }
}
