import DexterityCore
import Foundation

// Adapted from AI Hub Bar (AIHubBar/Services/SystemMonitor.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// What the module "Mac load" uses from the engine. Main thread.
struct MacLoadHost {
    /// Whether the menu's section is on screen, and whether the Mac or its display sleeps, as the module starts.
    var onScreen: Bool
    var asleep: Bool
    /// A new reading, newest only. Never called while the module stops.
    var readings: () -> Void
    var alert: (MacAlert) -> Void
}

/// Does the reading, all of it on its own serial queue: never main, never the input thread. What it may do is one value,
/// `Config`; while `MacLoadRhythm` says nothing asks for readings, it has no timer and keeps nothing.
final class MacLoadWorker {
    struct Config: Equatable {
        var running = false
        /// Which run of the module this is: what is sent carries it, so nothing of an earlier run reaches a later one.
        var generation = 0
        var onScreen = false
        var asleep = false
        var settings = MacLoadSettings()
    }

    struct Readings {
        var snapshot: MacSnapshot?
        var processes: [MacProcess] = []
    }

    let queue = DispatchQueue(label: "app.dexterity.mac-load", qos: .utility)
    private let system: MacLoadSystem
    /// The run that goes on now, 0 for none. Set on main at once, read on the queue: a stop holds also for a reading that already
    /// waits or is being taken.
    private let current = Atomic(0)
    private var alive: Bool { config.running && config.generation == current.value }
    /// Both called on the queue, with the run they belong to.
    var publish: (Readings, _ generation: Int) -> Void = { _, _ in }
    var alert: (MacAlert, _ generation: Int) -> Void = { _, _ in }

    private var config = Config()
    private var interval: TimeInterval?
    private var sampler = MacSampler()
    private var alerts = MacAlerts()
    private var readings = Readings()
    /// When the last reading was, and the rhythm then.
    private var lastRead: (time: TimeInterval, interval: TimeInterval)?
    /// The reading before had nothing to compare with: the next comes soon.
    private var needsSecond = false
    /// A `ps` that has not answered: no second one is started.
    private var askingProcesses = false
    private var processesAskedAt: TimeInterval?
    /// Counts up when the section goes: a list that was asked before is not shown after.
    private var processesEpoch = 0

    init(system: MacLoadSystem) {
        self.system = system
    }

    func configure(_ new: Config) {
        current.set(new.running ? new.generation : 0)
        queue.async { [self] in apply(new) }
    }

    private func apply(_ new: Config) {
        let old = config
        config = new
        interval = MacLoadRhythm.interval(running: new.running, onScreen: new.onScreen, settings: new.settings, asleep: new.asleep)
        if !new.settings.notifies || !new.running { alerts = MacAlerts() }
        if !new.onScreen, old.onScreen {
            processesEpoch += 1
            processesAskedAt = nil
            readings.processes = []
        }
        guard let interval else {
            system.setTimer(nil, on: queue) {}
            // Shown and forgotten.
            sampler.reset()
            alerts.interrupted()
            lastRead = nil
            needsSecond = false
            // A `ps` still on its way was asked before the sleep or the stop.
            processesEpoch += 1
            processesAskedAt = nil
            let empty = readings.snapshot == nil && readings.processes.isEmpty
            readings = Readings()
            if !empty, new.running { publish(readings, new.generation) }
            return
        }
        // Stopped meanwhile: the stop comes next on this queue and tidies up.
        guard new != old, alive else { return }
        let now = system.now()
        let wait = nextDelay(interval)
        if let lastRead, now - lastRead.time < wait {
            schedule(wait - (now - lastRead.time))
            if new.onScreen {
                askProcesses(now)
            } else if old.onScreen {
                publish(readings, new.generation)
            }
        } else {
            read()
        }
    }

    /// The second reading makes the first numbers: it comes after 2 s also in the slow rhythm.
    private func nextDelay(_ interval: TimeInterval) -> TimeInterval { needsSecond ? min(interval, MacLoadRhythm.onScreen) : interval }

    private func schedule(_ delay: TimeInterval) {
        system.setTimer(delay, on: queue) { [weak self] in self?.read() }
    }

    private func read() {
        guard let interval, alive else { return }
        needsSecond = !sampler.hasBaseline
        let now = system.now()
        let raw = system.read()
        // Stopped while it was read.
        guard alive else { return }
        readings.snapshot = sampler.take(raw, at: now)
        if config.settings.notifies, let snapshot = readings.snapshot {
            let expected = max(interval, lastRead?.interval ?? interval)
            for event in alerts.take(snapshot, at: now, interval: expected, settings: config.settings) { alert(event, config.generation) }
        }
        lastRead = (now, interval)
        schedule(nextDelay(interval))
        if config.onScreen { askProcesses(now) }
        publish(readings, config.generation)
    }

    private func askProcesses(_ now: TimeInterval) {
        guard !askingProcesses, processesAskedAt.map({ now - $0 >= MacLoadRhythm.processes }) ?? true else { return }
        askingProcesses = true
        processesAskedAt = now
        let epoch = processesEpoch
        system.readProcesses { [weak self] output, pid in
            guard let self else { return }
            queue.async {
                self.askingProcesses = false
                guard epoch == self.processesEpoch, self.config.onScreen, self.interval != nil, self.alive,
                      let output else { return }
                self.readings.processes = MacProcessList.parse(output, skipping: pid)
                self.publish(self.readings, self.config.generation)
            }
        }
    }
}

/// The module "Mac load" (#172, ADR-0062 point 5): processor, memory, graphics, disk, network, battery and the busiest
/// processes, with notifications. Off until the user switches it on; stopped, it reads nothing and has no timer. Main thread;
/// the reading is the worker's. Readings and process names are never logged, stored or put in the status (ADR-0015).
final class MacLoadModule: DexterityModule {
    static let moduleID = "macload"

    let id = MacLoadModule.moduleID
    var title: String { Loc.string("Mac load", comment: "Name of the feature that shows how busy the Mac is (processor, memory, disk, network, battery): in a tile of the Overview.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    let worker: MacLoadWorker
    private var host: MacLoadHost?
    private var config = MacLoadWorker.Config()
    private let mailbox = LatestValueMailbox<(Int, MacLoadWorker.Readings)>()
    /// Counts up at every start: what the worker sends late of an earlier run is dropped.
    private var generation = 0
    /// The newest reading, for `getMacLoad` and the app's callback.
    private(set) var latest = MacLoadWorker.Readings()

    var settings: MacLoadSettings { config.settings }

    init(system: MacLoadSystem = NoMacLoadSystem()) {
        worker = MacLoadWorker(system: system)
        worker.publish = { [weak self] readings, generation in self?.send(readings, generation) }
        worker.alert = { [weak self] event, generation in self?.send(event, generation) }
    }

    func start(context: ModuleContext) -> Bool {
        guard let host = context.macLoad else { return false }
        self.host = host
        generation += 1
        config = MacLoadWorker.Config(running: true, generation: generation, onScreen: host.onScreen, asleep: host.asleep,
                                      settings: MacLoadSettings(settings: context.settings))
        isRunning = true
        worker.configure(config)
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        config.running = false
        worker.configure(config)
        mailbox.clear()
        latest = MacLoadWorker.Readings()
        host = nil
    }

    func update(_ moduleSettings: ModuleSettings) {
        change { $0.settings = MacLoadSettings(settings: moduleSettings) }
    }

    func setOnScreen(_ onScreen: Bool) {
        if !onScreen { latest.processes = [] }
        change { $0.onScreen = onScreen }
    }

    func setAsleep(_ asleep: Bool) {
        change { $0.asleep = asleep }
    }

    private func change(_ edit: (inout MacLoadWorker.Config) -> Void) {
        guard isRunning else { return }
        var next = config
        edit(&next)
        guard next != config else { return }
        config = next
        worker.configure(next)
    }

    /// Worker queue. At most one delivery to main is ever pending.
    private func send(_ readings: MacLoadWorker.Readings, _ generation: Int) {
        guard mailbox.post((generation, readings)) else { return }
        DispatchQueue.main.async { [weak self] in self?.deliver() }
    }

    private func deliver() {
        guard let (sent, readings) = mailbox.take(now: 0), isRunning, sent == generation else { return }
        latest = readings
        if !config.onScreen { latest.processes = [] }
        host?.readings()
    }

    private func send(_ event: MacAlert, _ sent: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, isRunning, sent == generation, config.settings.kinds.contains(event.kind) else { return }
            host?.alert(event)
        }
    }
}
