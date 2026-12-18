import Foundation
import DexterityCore

/// Follows a continuous gesture with a system level (#65, ADR-0036, ADR-0044). One slide at a time, whatever the
/// device. The pointer is held only for a slide that asks for it (`holdsPointer`: the edge slide, the one continuous
/// gesture made with one finger); a slide with 3-5 fingers holds nothing.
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
    }

    private struct Session {
        var id: UInt64
        var device: Int?
        var level: SystemLevel
        var holdsPointer: Bool
        var progress: Double
        var lastFrame: TimeInterval
        var began: TimeInterval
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
    let timing: Timing

    private let pointer: PointerHolding
    private let levels: SystemLevelAccess
    private let now: () -> TimeInterval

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

    /// Pointer queue only.
    private var holding = false
    private var watchdog: DispatchSourceTimer?

    /// Levels queue only.
    private var following: Following?

    /// The newest indicator not yet delivered to main. Lock.
    private var undelivered: LevelIndicator?
    /// The level or the reason it cannot change, on main, coalesced to the newest.
    var onIndicator: ((LevelIndicator) -> Void)?

    init(pointer: PointerHolding, levels: SystemLevelAccess, timing: Timing = Timing(),
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.pointer = pointer
        self.levels = levels
        self.timing = timing
        self.now = now
    }

    // MARK: - From the input thread

    /// Starts following `level` for a slide on `device`. False if a slide is already under way.
    /// `holdsPointer`: the pointer stays where it is until the slide ends (the edge slide, ADR-0036); false for a
    /// slide with 3-5 fingers (ADR-0044), which never touches the pointer. The watchdog runs either way.
    /// `isPaused` is asked under the lock: pausing sets it and then calls `endAll`, so a slide either sees
    /// it here or is ended there.
    func begin(level: SystemLevel, device: Int?, holdsPointer: Bool, isPaused: () -> Bool = { false }) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard accepting, session == nil, !isPaused() else { return false }
        lastID += 1
        let id = lastID
        let time = now()
        session = Session(id: id, device: device, level: level, holdsPointer: holdsPointer, progress: 0,
                          lastFrame: time, began: time)
        pending = LevelStep()
        stepper = KeyStepper()
        pendingPresses = 0
        drainQueued = false
        lastShown = time
        // Queued under the lock, so the pointer queue sees starts and releases in the order they happened.
        pointerQueue.async { self.startWatching(id, holdsPointer: holdsPointer) }
        levelsQueue.async { self.startFollowing(id, level) }
        return true
    }

    /// A frame of the slide on `device`: its travel since the start. Also the heartbeat.
    func changed(device: Int?, progress: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard var current = session, current.device == device else { return }
        pending.add(progress - current.progress)
        pendingPresses += stepper.move(to: progress)
        current.progress = progress
        let time = now()
        current.lastFrame = time
        session = current
        guard !drainQueued else { return }
        let id = current.id
        if !pending.isIdentity {
            drainQueued = true
            lastShown = time
            levelsQueue.async { self.drain(id) }
        } else if time - lastShown > timing.indicatorInterval {
            lastShown = time
            levelsQueue.async { self.showAgain(id) }
        }
    }

    /// The slide on `device` is over (lift, second finger, device gone). Frames already added still apply.
    func end(device: Int?) {
        lock.lock()
        defer { lock.unlock() }
        guard session != nil, session?.device == device else { return }
        finishLocked()
    }

    // MARK: - From anywhere

    /// Ends the slide under way, if any.
    func endAll() {
        lock.lock()
        defer { lock.unlock() }
        if session != nil { finishLocked() }
    }

    /// Quit: ends the slide under way and refuses new ones, so none can begin on the input thread after
    /// the pointer was released for the last time.
    func close() {
        lock.lock()
        defer { lock.unlock() }
        accepting = false
        if session != nil { finishLocked() }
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

    private func finishLocked() {
        session = nil
        pointerQueue.async { self.releasePointer() }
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
        let timer = DispatchSource.makeTimerSource(queue: pointerQueue)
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
                } else if !follow.writeFailed {
                    follow.writeFailed = true
                    dexLog("Dexterity: could not set the \(follow.level.rawValue) level")
                }
            }
        }
        following = follow
        publish(LevelIndicator(level: follow.level, reading: follow.reading))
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
