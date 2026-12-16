import AppKit
import DexterityCore

/// The Dexterity engine (ADR-0001). Owns configuration, modules, the input thread and action execution.
/// The UI talks to it only through `execute(_:from:)` (ADR-0003), so the engine can later move into a
/// separate process behind XPC without changing the UI.
///
/// Threading (ADR-0006):
/// - `start`, `stop`, `execute` and all callbacks run on the main thread;
/// - triggers fire on the input thread and only read atomic snapshots;
/// - actions run on the actions queue.
public final class Engine {
    /// Status changed. Main thread.
    public var onStatusChange: ((EngineStatus) -> Void)?
    /// A rule fired (for the HUD). Main thread.
    public var onRuleFired: ((Rule) -> Void)?
    /// An action asked to show text. Main thread.
    public var onShowHUD: ((String) -> Void)?

    public private(set) var status = EngineStatus()
    public private(set) var settings = AppSettings()
    public private(set) var ruleFile = RuleFile(profile: "default", rules: [])

    public let store: ConfigFolderStore
    private let inputThread = InputThread()
    private let executor = ActionExecutor()
    private let frontApp = FrontAppTracker()
    private let index = Atomic<RuleIndex>(.empty)
    private let paused = Atomic<Bool>(false)

    private let dependencies: EngineDependencies
    private let modules: [DexterityModule]
    private var trackpad: TouchSourceModule? { modules.lazy.compactMap { $0 as? TouchSourceModule }.first }
    private var keyboard: KeyTapModule? { modules.lazy.compactMap { $0 as? KeyTapModule }.first }
    private var moduleSettings: [String: ModuleSettings] = [:]

    private var permissionTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var started = false

    public convenience init(store: ConfigFolderStore = ConfigFolderStore()) {
        self.init(store: store, dependencies: .live)
    }

    /// Tests inject fake modules, handlers and permissions here.
    init(store: ConfigFolderStore, dependencies: EngineDependencies) {
        self.store = store
        self.dependencies = dependencies
        self.modules = dependencies.makeModules()
    }

    // MARK: - Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        inputThread.startAndWait()
        loadConfiguration()
        startEnabledModules()
        rebuildIndex()
        updateActionHandlers()

        store.watch { [weak self] in
            self?.reload()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.trackpad?.restartDevices()
        }
        if !dependencies.isAccessibilityTrusted() {
            dependencies.requestAccessibility()
            pollPermissions()
        }
        refreshStatus()
    }

    public func stop() {
        modules.filter(\.isRunning).forEach { $0.stop() }
        store.stopWatching()
        permissionTimer?.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        inputThread.cancel()
        started = false
    }

    // MARK: - Commands (ADR-0003, ADR-0016)

    /// Executes a command. Call on the main thread.
    /// `confirmed` is true when the transport has already shown `summary` to the user and got a yes.
    @discardableResult
    public func execute(_ command: Command, from transport: Transport, confirmed: Bool = false) -> CommandResult {
        switch transport.decision(for: command) {
        case .deny:
            return .denied(reason: "\(transport.rawValue) may not: \(command.summary)")
        case .confirm where !confirmed:
            return .needsConfirmation(summary: command.summary)
        default:
            break
        }

        switch command {
        case .getStatus:
            return .status(status)

        case .listRules:
            return .rules(ruleFile.rules)

        case .listModules:
            return .modules(modules.map(info(for:)))

        case .runRule(let name):
            guard let rule = ruleFile.rules.first(where: { $0.name == name }) else {
                return .failed(message: "No rule named “\(name)”")
            }
            guard transport.mayRun(rule) else {
                return .denied(reason: transport == .url
                    ? "Rule “\(name)” is not allowed to run from links"
                    : "\(transport.rawValue) may not run rule “\(name)”: it runs code")
            }
            executor.run(rule.actions)
            return .ok

        case .runActions(let actions):
            executor.run(actions)
            return .ok

        case .upsertRule(let rule):
            if let i = ruleFile.rules.firstIndex(where: { $0.id == rule.id }) {
                ruleFile.rules[i] = rule
            } else {
                ruleFile.rules.append(rule)
            }
            saveRulesAndRebuild()
            return .ok

        case .deleteRule(let id):
            ruleFile.rules.removeAll { $0.id == id }
            saveRulesAndRebuild()
            return .ok

        case .setRuleEnabled(let id, let enabled):
            guard let i = ruleFile.rules.firstIndex(where: { $0.id == id }) else {
                return .failed(message: "No such rule")
            }
            ruleFile.rules[i].enabled = enabled
            saveRulesAndRebuild()
            return .ok

        case .setModuleEnabled(let moduleID, let enabled):
            guard let module = modules.first(where: { $0.id == moduleID }) else {
                return .failed(message: "No module “\(moduleID)”")
            }
            var settings = moduleSettings[moduleID] ?? ModuleSettings()
            settings.enabled = enabled
            moduleSettings[moduleID] = settings
            store.save(settings, id: moduleID)
            if enabled && !module.isRunning {
                startModule(module)
                module.rulesDidChange(index.value, settings: self.settings)
            } else if !enabled && module.isRunning {
                module.stop()
            }
            updateActionHandlers()
            refreshStatus()
            return .ok

        case .updateGestureSettings(let gestures):
            settings.gestures = gestures
            store.save(settings)
            rebuildIndex()
            return .ok

        case .setPaused(let value):
            paused.set(value)
            refreshStatus()
            return .ok

        case .reloadConfig:
            reload()
            return .ok

        case .startTouchRecording(let label):
            guard let trackpad else { return .failed(message: "No touch module") }
            trackpad.startRecording(label: label)
            status.recordingTouches = true
            publish()
            return .ok

        case .stopTouchRecording:
            status.recordingTouches = false
            publish()
            guard let recording = trackpad?.stopRecording() else {
                return .failed(message: "Nothing was recorded")
            }
            do {
                let url = try store.saveRecording(recording)
                return .recordingSaved(path: url.path)
            } catch {
                return .failed(message: error.localizedDescription)
            }
        }
    }

    // MARK: - Firing (input thread)

    /// Called by modules on the input thread. Must be fast: reads snapshots, queues actions, returns.
    private func fire(_ trigger: Trigger, reportUnmatched: Bool) -> Bool {
        if paused.value { return false }
        guard let rule = index.value.match(trigger, frontBundleID: frontApp.bundleID.value) else {
            if reportUnmatched {
                DispatchQueue.main.async { [weak self] in
                    self?.status.lastEvent = trigger.title
                    self?.publish()
                }
            }
            return false
        }
        executor.run(rule.actions)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status.lastEvent = "\(trigger.title) → \(rule.name)"
            self.publish()
            if self.settings.showHUD { self.onRuleFired?(rule) }
        }
        return true
    }

    // MARK: - Configuration

    private func loadConfiguration() {
        store.beginLoad()
        settings = store.loadSettings()
        ruleFile = store.loadRules(profile: settings.activeProfile)
        for module in modules {
            moduleSettings[module.id] = store.loadModuleSettings(id: module.id)
        }
        status.configError = store.errors.isEmpty ? nil : store.errors.joined(separator: "\n")
    }

    private func reload() {
        loadConfiguration()
        // Start or stop modules whose enabled flag changed in the files.
        for module in modules {
            let enabled = moduleSettings[module.id]?.enabled ?? true
            if enabled && !module.isRunning { startModule(module) }
            if !enabled && module.isRunning { module.stop() }
        }
        rebuildIndex()
        updateActionHandlers()
        refreshStatus()
    }

    private func saveRulesAndRebuild() {
        store.save(ruleFile)
        rebuildIndex()
        refreshStatus()
    }

    private func rebuildIndex() {
        let newIndex = RuleIndex(rules: ruleFile.rules, excludedApps: settings.excludedApps)
        index.set(newIndex)
        for module in modules where module.isRunning {
            module.rulesDidChange(newIndex, settings: settings)
        }
    }

    // MARK: - Modules

    private func startEnabledModules() {
        for module in modules where (moduleSettings[module.id]?.enabled ?? true) {
            startModule(module)
        }
    }

    private func startModule(_ module: DexterityModule) {
        let context = ModuleContext(
            inputThread: inputThread,
            settings: moduleSettings[module.id] ?? ModuleSettings(),
            fire: { [weak self] trigger, reportUnmatched in
                self?.fire(trigger, reportUnmatched: reportUnmatched) ?? false
            },
            statusChanged: { [weak self] in
                DispatchQueue.main.async { self?.refreshStatus() }
            }
        )
        if !module.start(context: context) {
            NSLog("Dexterity: module \(module.id) did not start; missing: \(module.missingPermissions.map(\.rawValue))")
        }
    }

    private func updateActionHandlers() {
        var handlers = dependencies.makeActionHandlers { [weak self] text in self?.onShowHUD?(text) }
        for module in modules where module.isRunning {
            handlers += module.actionHandlers
        }
        executor.setHandlers(handlers)
    }

    private func info(for module: DexterityModule) -> ModuleInfo {
        ModuleInfo(
            id: module.id,
            title: module.title,
            enabled: moduleSettings[module.id]?.enabled ?? true,
            running: module.isRunning,
            missingPermissions: module.missingPermissions.map(\.rawValue)
        )
    }

    // MARK: - Status

    private func pollPermissions() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            guard self.dependencies.isAccessibilityTrusted() else { return }
            timer.invalidate()
            // Start the modules that were waiting for Accessibility.
            for module in self.modules where !module.isRunning && (self.moduleSettings[module.id]?.enabled ?? true) {
                self.startModule(module)
            }
            self.rebuildIndex()
            self.updateActionHandlers()
            self.refreshStatus()
        }
    }

    private func refreshStatus() {
        status.paused = paused.value
        status.accessibilityGranted = dependencies.isAccessibilityTrusted()
        status.trackpadDevices = trackpad?.deviceCount ?? 0
        status.keyboardTapActive = keyboard?.tapActive ?? false
        publish()
    }

    private func publish() {
        onStatusChange?(status)
    }
}
