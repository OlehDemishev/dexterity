import Foundation
import DexterityCore

/// Follows a continuous gesture with a system level and holds the pointer while it runs (#65, ADR-0036).
/// One slide at a time, whatever the device.
///
/// Threads:
/// - `begin`, `changed`, `end` come from the input thread and only take a short lock and queue work.
/// - Levels are read and written on `levelsQueue`. The input thread adds each frame's change to one
///   pending `LevelStep`; at most one drain is queued at a time and takes the newest step: no backlog.
/// - The pointer is held and released on `pointerQueue`, in the order the slides began and ended, and a
///   watchdog runs there that does not depend on frames: a slide without a frame for `frameTimeout`, or
///   longer than `maxDuration`, is ended.
/// - `endAll` comes from main (pause, reload, module stopped, sleep, quit) or the watchdog.
/// Every way out releases the pointer; releasing is idempotent. While held, a marker file says so, so the
/// next start can release a pointer a crash left held (`releaseLeftover`).
final class LevelSlider {
    struct Timing {
        /// No frame for this long ends the slide. The trackpad sends frames every ~15 ms while a finger
        /// is down, also when it rests.
        var frameTimeout: TimeInterval = 0.5
        /// No slide lasts longer than this.
        var maxDuration: TimeInterval = 60
        /// How often the watchdog looks.
        var watchdogInterval: TimeInterval = 0.1
    }

    private struct Session {
        var id: UInt64
        var device: Int?
        var level: SystemLevel
        var progress: Double
        var lastFrame: TimeInterval
        var began: TimeInterval
    }

    private struct Following {
        var id: UInt64
        var level: SystemLevel
        var reading: LevelReading
        var target: UInt32?
        var writeFailed = false
    }

    let pointerQueue = DispatchQueue(label: "app.dexterity.pointer", qos: .userInteractive)
    let levelsQueue = DispatchQueue(label: "app.dexterity.levels", qos: .userInitiated)
    let timing: Timing

    private let pointer: PointerHolding
    private let levels: SystemLevelAccess
    private let markerURL: URL?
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
    private var drainQueued = false

    /// Pointer queue only.
    private var holding = false
    private var watchdog: DispatchSourceTimer?

    /// Levels queue only.
    private var following: Following?

    /// The newest indicator not yet delivered to main. Lock.
    private var undelivered: LevelIndicator?
    /// The level or the reason it cannot change, on main, coalesced to the newest.
    var onIndicator: ((LevelIndicator) -> Void)?

    init(pointer: PointerHolding, levels: SystemLevelAccess, markerURL: URL?, timing: Timing = Timing(),
         now: @escaping () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.pointer = pointer
        self.levels = levels
        self.markerURL = markerURL
        self.timing = timing
        self.now = now
    }

    // MARK: - From the input thread

    /// Starts following `level` for a slide on `device`. False if a slide is already under way.
    func begin(level: SystemLevel, device: Int?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard accepting, session == nil else { return false }
        lastID += 1
        let id = lastID
        let time = now()
        session = Session(id: id, device: device, level: level, progress: 0, lastFrame: time, began: time)
        pending = LevelStep()
        drainQueued = false
        // Queued under the lock, so the pointer queue sees holds and releases in the order they happened.
        pointerQueue.async { self.holdPointer(for: id) }
        levelsQueue.async { self.startFollowing(id, level) }
        return true
    }

    /// A frame of the slide on `device`: its travel since the start. Also the heartbeat.
    func changed(device: Int?, progress: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard var current = session, current.device == device else { return }
        pending.add(progress - current.progress)
        current.progress = progress
        current.lastFrame = now()
        session = current
        if !drainQueued, !pending.isIdentity {
            drainQueued = true
            let id = current.id
            levelsQueue.async { self.drain(id) }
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

    /// At start: a marker left by a crash while the pointer was held means it may still be held. Release
    /// it then, and only then: another app may hold the pointer for reasons of its own.
    func releaseLeftover() {
        pointerQueue.async {
            guard let url = self.markerURL, FileManager.default.fileExists(atPath: url.path) else { return }
            dexLog("Dexterity: the pointer was held when Dexterity stopped last time; releasing it")
            self.pointer.release()
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Blocks until the pointer queue has done what was queued (a release on Quit). Main only.
    func waitForPointer() {
        pointerQueue.sync {}
    }

    /// Blocks until the levels queue is idle. Tests only.
    func waitForLevels() {
        levelsQueue.sync {}
    }

    private func finishLocked() {
        session = nil
        pointerQueue.async { self.releasePointer() }
    }

    // MARK: - Pointer queue

    private func holdPointer(for id: UInt64) {
        lock.lock()
        let current = session?.id == id
        lock.unlock()
        // Ended before this ran: its release is queued after this, but nothing needs holding.
        guard current, !holding else { return }
        if let markerURL { FileManager.default.createFile(atPath: markerURL.path, contents: Data()) }
        pointer.hold()
        holding = true
        startWatchdog()
    }

    private func releasePointer() {
        watchdog?.cancel()
        watchdog = nil
        guard holding else { return }
        pointer.release()
        holding = false
        if let markerURL { try? FileManager.default.removeItem(at: markerURL) }
    }

    private func startWatchdog() {
        watchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: pointerQueue)
        timer.schedule(deadline: .now() + timing.watchdogInterval, repeating: timing.watchdogInterval)
        timer.setEventHandler { [weak self] in self?.checkWatchdog() }
        watchdog = timer
        timer.resume()
    }

    /// Ends a slide whose frames stopped or that lasts too long. Internal so tests can call it on a fake clock.
    func checkWatchdog() {
        lock.lock()
        if let current = session {
            let time = now()
            if time - current.lastFrame > timing.frameTimeout || time - current.began > timing.maxDuration {
                dexLog("Dexterity: a slide had no frame for a while or went on too long; ending it")
                finishLocked()
            }
        } else if holding {
            // Nothing slides: whatever is held goes (a release is already queued; this is the second line).
            pointerQueue.async { self.releasePointer() }
        }
        lock.unlock()
    }

    // MARK: - Levels queue

    private func isNewest(_ id: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return lastID == id
    }

    private func startFollowing(_ id: UInt64, _ level: SystemLevel) {
        guard isNewest(id) else { return }
        let reading = levels.read(level)
        following = Following(id: id, level: level, reading: reading, target: Self.target(of: reading))
        publish(LevelIndicator(level: level, reading: reading))
        drain(id)
    }

    private static func target(of reading: LevelReading) -> UInt32? {
        if case .available(_, _, let target) = reading { return target }
        return nil
    }

    private func drain(_ id: UInt64) {
        lock.lock()
        guard lastID == id else {
            lock.unlock()
            return
        }
        let step = pending
        pending = LevelStep()
        drainQueued = false
        lock.unlock()

        guard var follow = following, follow.id == id, !step.isIdentity else { return }
        // The output (or the display) changed during the slide: go on from the new one's level.
        let target = levels.target(of: follow.level)
        if target != follow.target {
            follow.reading = levels.read(follow.level)
            follow.target = Self.target(of: follow.reading)
        }
        if case .available(let value, let muted, let target) = follow.reading {
            let new = step.apply(to: value)
            if new != value {
                // Raising the volume unmutes it, as the volume keys do.
                let unmute = muted && new > value
                if levels.write(follow.level, value: new, target: target, unmute: unmute) {
                    follow.reading = .available(value: new, muted: muted && !unmute, target: target)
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
