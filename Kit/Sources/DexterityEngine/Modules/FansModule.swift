import DexterityCore
import FanContract
import Foundation

/// What the module "Fans" uses from the engine. Main thread.
struct FansHost {
    /// Whether the page that shows the fans is on screen, and whether the Mac or its display sleeps, as the module starts.
    var onScreen: Bool
    var asleep: Bool
    /// Whether the Mac itself sleeps or another user has the screen. A dark display does not end the control.
    var controlAsleep: Bool
    /// A new reading, or none any more. Never called while the module stops.
    var changed: () -> Void
}

/// The module "Fans" (ADR-0065): speeds and temperatures, every 2 s while they are on screen, read on a queue of its own; and,
/// behind a second switch, the control through the root helper, which alone writes to a fan. Off until the user switches it on;
/// with nothing shown and macOS in charge there is no timer and nothing is asked.
final class FansModule: DexterityModule {
    static let moduleID = "fans"
    static let interval: TimeInterval = 2

    let id = FansModule.moduleID
    var title: String { Loc.string("Fans", comment: "Name of the feature that shows the Mac's fan speeds and temperatures: in a tile of the Overview and as a page of the section System.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false
    /// The newest reading, main thread.
    private(set) var latest: FanHardwareReading?

    /// The module option that holds the second switch.
    static let controlKey = "control"

    let queue = DispatchQueue(label: "app.dexterity.fans", qos: .utility)
    private let system: FanReading
    private var timer: DispatchSourceTimer?
    private var timerReads = false
    private var host: FansHost?
    private var onScreen = false
    private var asleep = false
    /// Which run of the reading is current: set on main, read on the queue, so nothing of an earlier one arrives.
    private let generation = Atomic(0)

    private let control: FanControlSystem
    private let now: () -> TimeInterval
    private var controller = FanController()
    private var controlEnabled = false
    private var controlAsleep = false
    private var helper = FanHelperStatus.unavailable
    /// An older helper is replaced once for every run of the app.
    private var replacedHelper = false
    private var replacing = false
    /// Keeps App Nap from delaying the heartbeats while the fans are held: without one for 8 s the helper gives them back.
    private var activity: NSObjectProtocol?

    init(system: FanReading = NoFanReading(), control: FanControlSystem = NoFanControl(),
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.system = system
        self.control = control
        self.now = now
    }

    var isTicking: Bool { timer != nil }

    var controlState: FanControlState {
        FanControlState(enabled: controlEnabled, helper: helper, profile: controller.profile, phase: controller.phase,
                        notice: controller.notice, boost: controller.boosting)
    }

    /// nil: the fans cannot be controlled, and the menu has no card.
    var status: FanStatus? {
        guard isRunning, controlEnabled, helper == .enabled, controller.phase != .needsCheck else { return nil }
        return FanStatus(profile: controller.profile, boost: controller.boosting, presets: controller.presets)
    }

    /// The reading for the window: none while the page is not on screen, also if a curve reads temperatures.
    var shown: FanHardwareReading? { onScreen ? latest : nil }

    private var celsius: Double? { latest?.sensors.first { $0.id == controller.sensorID }?.celsius }

    var presets: [FanPreset] { controller.presets }

    /// The presets, already saved.
    func setPresets(_ presets: [FanPreset]) {
        controller.setPresets(presets)
        pump()
        update()
        host?.changed()
    }

    func start(context: ModuleContext) -> Bool {
        guard let host = context.fans else { return false }
        self.host = host
        onScreen = host.onScreen
        asleep = host.asleep
        controlAsleep = host.controlAsleep
        controlEnabled = context.settings.options[Self.controlKey] == "true"
        helper = control.helperStatus
        controller.setPresets(FanPreset.list(from: context.settings.options[FanPreset.optionKey]))
        isRunning = true
        update()
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        host = nil
        // Closing the connection is enough: the helper hands the fans back itself.
        controller.reset()
        _ = controller.takeDisconnect()
        control.disconnect()
        update()
    }

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {}

    func setOnScreen(_ active: Bool) {
        onScreen = active
        helper = control.helperStatus
        update()
    }

    func setAsleep(_ sleeping: Bool, control controlSleeping: Bool) {
        asleep = sleeping
        if controlSleeping && !controlAsleep {
            controller.reset()
            if controller.takeDisconnect() { control.disconnect() }
        }
        controlAsleep = controlSleeping
        update()
    }

    // MARK: - Control

    /// The user's second switch, already saved. false: macOS did not take the helper.
    func setControl(_ enabled: Bool) -> Bool {
        controlEnabled = enabled
        defer { update(); host?.changed() }
        guard enabled else {
            removeHelper()
            return true
        }
        return registerHelper()
    }

    /// Registers again or opens the page of System Settings where the user allows it.
    func allowHelper() -> Bool {
        guard controlEnabled else { return false }
        defer { update(); host?.changed() }
        if control.helperStatus == .requiresApproval {
            control.openSettings()
            return true
        }
        return registerHelper()
    }

    private func registerHelper() -> Bool {
        helper = control.helperStatus
        guard helper == .notRegistered || helper == .requiresApproval else { return helper == .enabled }
        do {
            try control.register()
        } catch {
            return false
        }
        helper = control.helperStatus
        if helper == .requiresApproval { control.openSettings() }
        return true
    }

    private func removeHelper() {
        let held = controller.holding
        controller.reset()
        _ = controller.takeDisconnect()
        if held { control.disconnect() }
        guard [.enabled, .requiresApproval].contains(control.helperStatus) else { return }
        control.unregister { [weak self] in
            guard let self else { return }
            self.helper = self.control.helperStatus
            self.host?.changed()
        }
    }

    func choose(_ profile: FanProfile) -> Bool {
        guard controlEnabled, helper == .enabled, !controlAsleep else { return false }
        controller.choose(profile)
        pump()
        return controller.profile == profile
    }

    func toggleBoost() -> Bool {
        guard controlEnabled, helper == .enabled, !controlAsleep else { return false }
        let was = controller.boosting
        controller.toggleBoost(now: now())
        pump()
        return controller.boosting != was
    }

    func check() -> Bool {
        guard controlEnabled, helper == .enabled, !controlAsleep else { return false }
        controller.startCheck(now: now())
        pump()
        return controller.holding
    }

    /// Sends what the controller wants said, and shows what changed.
    private func pump() {
        guard isRunning, controlEnabled, !controlAsleep, !replacing else { return }
        helper = control.helperStatus
        guard helper == .enabled else {
            // Removed or not allowed (any more): nothing is held.
            controller.reset()
            _ = controller.takeDisconnect()
            control.disconnect()
            update()
            return
        }
        // While nothing is held, the helper is asked only for the window.
        if controller.holding || onScreen, let request = controller.next(now: now(), celsius: celsius) {
            control.send(request) { [weak self] reply in self?.received(reply) }
        }
        if controller.takeDisconnect() { control.disconnect() }
        update()
        host?.changed()
    }

    private func received(_ reply: CoolingReply?) {
        guard isRunning, controlEnabled, !controlAsleep else { return }
        if let reply {
            controller.receive(reply, now: now())
            if replaceIfOlder(reply) { return }
        } else {
            controller.failed()
        }
        if controller.takeDisconnect() { control.disconnect() }
        // A change of mind is not left to the next tick.
        if controller.owesRelease { pump() } else { update(); host?.changed() }
    }

    /// After an update of the app the helper that is still running is the old one: registered again, once, while macOS has the fans.
    private func replaceIfOlder(_ reply: CoolingReply) -> Bool {
        guard let expected = control.helperBuild, let build = reply.helperBuild, build != expected,
              !replacedHelper, !controller.holding else { return false }
        replacedHelper = true
        replacing = true
        controller.reset()
        control.unregister { [weak self] in
            guard let self else { return }
            self.replacing = false
            if self.isRunning && self.controlEnabled { _ = self.registerHelper() }
            self.host?.changed()
        }
        return true
    }

    private func update() {
        let needed = isRunning && controller.profile.needsTemperature
        let reads = isRunning && (onScreen && !asleep || needed)
        let holds = isRunning && controller.holding
        if holds, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Fan control")
        } else if !holds, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
        if !reads && latest != nil {
            // Shown and forgotten.
            latest = nil
            host?.changed()
        }
        let wanted = reads || holds
        guard wanted != (timer != nil) || reads != timerReads else { return }
        timerReads = reads
        let run = generation.value + 1
        generation.set(run)
        timer?.cancel()
        timer = nil
        guard wanted else { return }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + (reads ? 0 : Self.interval), repeating: Self.interval, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self, system, generation] in
            guard generation.value == run else { return }
            let reading = reads ? system.read() : nil
            DispatchQueue.main.async {
                guard let self, generation.value == run else { return }
                if let reading { self.latest = reading }
                self.pump()
                if reading != nil { self.host?.changed() }
            }
        }
        self.timer = timer
        timer.resume()
    }
}
