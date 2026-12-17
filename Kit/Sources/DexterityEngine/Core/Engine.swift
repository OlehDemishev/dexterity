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
    /// A trigger recording ended: exactly once per accepted `startTriggerRecording`. Main thread.
    /// A recorded key combo is a key press (ADR-0015): it goes only here, never to status or logs.
    public var onTriggerRecordingFinished: ((TriggerRecordingOutcome) -> Void)?

    public private(set) var status = EngineStatus()
    public private(set) var settings = AppSettings()
    public private(set) var ruleFile = RuleFile(profile: "default", rules: [])

    public let store: ConfigFolderStore
    /// Internal, not private, so tests can wait for blocks queued on it.
    let inputThread = InputThread()
    private let executor = ActionExecutor()
    /// Internal, not private, so tests can pretend another app is in front.
    let frontApp = FrontAppTracker()
    private let index = Atomic<RuleIndex>(.empty)
    private let paused = Atomic<Bool>(false)
    private let triggerRecording = TriggerRecordingSlot()

    // Approvals (ADR-0034). `gate` is the one check before any rule runs; the input thread only reads it.
    // The store (the keychain) is read on main, at start and on every reload, never on the input thread.
    private let gate = Atomic<ApprovalGate>(ApprovalGate())
    private let approvalStore: RuleApprovalStoring
    private var storedApprovals: RuleApprovals = .loaded([])
    /// Approved by the user while the store could not keep it: lasts until Dexterity quits.
    private var sessionApprovals: Set<RuleFingerprint> = []
    /// The last approval the store refused to write, if any.
    private var approvalWriteProblem: String?

    private let dependencies: EngineDependencies
    /// Internal, not private, so tests can wait for hidutil runs.
    let hidRemaps: HIDRemapController
    private let modules: [DexterityModule]
    private var trackpad: TouchSourceModule? { modules.lazy.compactMap { $0 as? TouchSourceModule }.first }
    private var keyboard: KeyTapModule? { modules.lazy.compactMap { $0 as? KeyTapModule }.first }
    private var moduleSettings: [String: ModuleSettings] = [:]

    private let loginItem: LoginItemControlling
    private let autoEnableLaunchAtLogin: Bool

    private var permissionTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var started = false

    /// The crash from the previous run, found by `crashScan`, until it is marked shown (#10). Main thread.
    private var pendingCrash: CrashLog?
    private var crashScan: CrashReportScan?
    /// Read once, on the first `getProblemReport` (the user asked): it asks the system for names and
    /// versions.
    private lazy var systemInfo = dependencies.systemInfo()

    /// - Parameter autoEnableLaunchAtLogin: turn launch at login on once after the first successful setup.
    ///   The app passes false in Debug builds, so `make run` never registers a build product.
    public convenience init(store: ConfigFolderStore = ConfigFolderStore(), autoEnableLaunchAtLogin: Bool = false) {
        self.init(store: store, dependencies: .live, autoEnableLaunchAtLogin: autoEnableLaunchAtLogin)
    }

    /// Tests inject fake modules, handlers, permissions and the login item here.
    init(store: ConfigFolderStore, dependencies: EngineDependencies, autoEnableLaunchAtLogin: Bool = false) {
        self.store = store
        self.dependencies = dependencies
        self.hidRemaps = HIDRemapController(
            markerURL: store.hidRemapMarkerURL, hidutil: dependencies.hidutil, currentBoot: dependencies.bootSession
        )
        self.modules = dependencies.makeModules()
        self.loginItem = dependencies.loginItem
        self.autoEnableLaunchAtLogin = autoEnableLaunchAtLogin
        self.approvalStore = dependencies.ruleApprovals
    }

    // MARK: - Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        inputThread.startAndWait()
        loadConfiguration()
        // Remaps a crash left on are cleared before the keyboard module applies the configured ones
        // (security audit D5). Queued, never waited for.
        hidRemaps.clearLeftovers()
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
        applyLaunchAtLoginDefault()
        startCrashReportScan()
        refreshStatus()
    }

    public func stop() {
        // End a recording in progress. One the input thread has just finished is still waiting in
        // the slot and is reported below with its own outcome.
        triggerRecording.claim(outcome: .cancelled)
        modules.filter(\.isRunning).forEach { $0.stop() }
        // On Quit the app exits right after this: give hidutil a moment to clear the remaps, or launchd
        // may kill it first (security audit F6). If it does, the marker stays and the next start clears.
        hidRemaps.waitUntilIdle(timeout: HIDRemapController.quitTimeout)
        store.stopWatching()
        crashScan?.cancel()
        crashScan = nil
        permissionTimer?.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        inputThread.cancel()
        started = false
        // Reported last, with the slot closed right here (the input thread is gone): a callback that
        // tries to start a new recording finds no running module and gets `.failed`.
        reportTriggerRecording(closeOnInputThread: false)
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
            // Launch at login can change in System Settings at any time: read it fresh.
            // A read: update the fields, but do not publish (observers may ask for the status).
            updateStatusFields()
            return .status(status)

        case .listRules:
            return .rules(ruleFile.rules)

        case .listModules:
            return .modules(modules.map(info(for:)))

        case .getProblemReport:
            return .problemReport(
                ProblemReport.make(
                    system: systemInfo,
                    modules: modules.filter { moduleSettings[$0.id]?.enabled ?? true }.map(\.id),
                    crashLog: pendingCrash
                ),
                latestTouchRecording: store.latestRecording()?.lastPathComponent
            )

        case .markCrashReportShown(let crashDate):
            markCrashReportShown(crashDate)
            return .ok

        case .listUnreadableRules:
            return .unreadableRules(ruleFile.unreadableRules)

        case .deleteUnreadableRule(let id):
            return deleteUnreadableRule(id)

        case .listSystemGestures:
            // Read now, not cached: the user may have just changed Trackpad settings. Never written.
            return .systemGestures(SystemGestureMap.uses(dependencies.systemPreferences.trackpadPreferences()))

        case .runRule(let name):
            guard let rule = ruleFile.rules.first(where: { $0.name == name }) else {
                return .failed(message: "No rule named “\(name)”")
            }
            guard transport.mayRun(rule) else {
                return .denied(reason: transport == .url
                    ? "Rule “\(name)” is not allowed to run from links"
                    : "\(transport.rawValue) may not run rule “\(name)”: it runs code")
            }
            guard runIfApproved(rule) else {
                return .denied(reason: Loc.format("Rule “%@” waits for your approval in the Rules window.", name, comment: "Error when a rule that waits for approval was asked to run. %@ is the rule's name."))
            }
            return .ok

        case .runActions(let actions):
            executor.run(actions)
            return .ok

        case .upsertRule(let rule):
            return upsertRule(rule, from: transport)

        case .deleteRule(let id):
            let removed = ruleFile.rules.filter { $0.id == id }
            ruleFile.rules.removeAll { $0.id == id }
            if saveRulesAndRebuild() {
                revokeUnlessStillUsed(removed.map(\.fingerprint))
            }
            return .ok

        case .listWaitingRules:
            return .waitingRules(gate.value.waiting(in: ruleFile.rules).map(WaitingRule.init(rule:)))

        case .approveRules(let fingerprints):
            return approveRules(fingerprints)

        case .setRuleEnabled(let id, let enabled):
            guard let i = ruleFile.rules.firstIndex(where: { $0.id == id }) else {
                return .failed(message: Loc.string("No such rule", comment: "Error: the rule to switch on or off is no longer in the rules file."))
            }
            // Never an approval: on or off, the rule does the same thing (ADR-0034).
            ruleFile.rules[i].enabled = enabled
            saveRulesAndRebuild()
            return .ok

        case .setModuleEnabled(let moduleID, let enabled):
            guard let module = modules.first(where: { $0.id == moduleID }) else {
                return .failed(message: Loc.format("No module “%@”", moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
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
            cancelTriggerRecordingIfNothingListens()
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

        case .setLaunchAtLogin(let enabled):
            defer { refreshStatus() }
            let result = setLaunchAtLogin(enabled)
            // The user chose: the first-setup default must never override it later. A failed attempt to
            // turn it on is not a choice, so the default can still apply after setup.
            if !enabled || result == .ok {
                markLaunchAtLoginDefaultApplied()
            }
            return result

        case .startTriggerRecording:
            return startTriggerRecording()

        case .cancelTriggerRecording:
            finishTriggerRecording(.cancelled)
            return .ok
        }
    }

    // MARK: - Crash reports (#10, ADR-0015)

    /// Looks for a crash log of an earlier run that was not offered yet. On the first launch with this
    /// feature (no mark in config.json) the mark is set to now and nothing is looked for: crashes from
    /// before are never brought up.
    private func startCrashReportScan() {
        guard let source = dependencies.crashLogs else { return }
        guard let shownUntil = settings.crashReportsShownUntil else {
            settings.crashReportsShownUntil = Timestamp(dependencies.now())
            store.save(settings)
            return
        }
        // The private words are read on the scan's queue, not at launch on main.
        let readSystemInfo = dependencies.systemInfo
        let scan = CrashReportScan(source: source, after: shownUntil.date,
                                   makeScrubber: { ReportScrubber(privateWords: readSystemInfo().privateWords) },
                                   delays: dependencies.crashScanDelays) { [weak self] log in
            guard let self, self.started else { return }
            self.pendingCrash = log
            self.status.crashReportPending = true
            self.publish()
        }
        crashScan = scan
        scan.start()
    }

    /// Shown once, whether sent or not: the mark moves to the crash's date and never back.
    private func markCrashReportShown(_ requested: Date) {
        // A date in the future would hide every crash until then.
        let date = min(requested, dependencies.now())
        let current = settings.crashReportsShownUntil?.date ?? .distantPast
        if date > current {
            settings.crashReportsShownUntil = Timestamp(date)
            store.save(settings)
        }
        if let crash = pendingCrash, crash.crash.date <= max(date, current) {
            pendingCrash = nil
            status.crashReportPending = false
            publish()
        }
    }

    // MARK: - Trigger recording (#5)

    // Who finishes a recording is decided by `TriggerRecordingSlot.claim`: the first trigger on the
    // input thread, plain Esc, cancel, the timeout, a new recording or `stop`. Exactly one wins and
    // leaves its outcome in the slot; the rest find nothing to claim. After the claim the slot is
    // `closing` until the trackpad's normal recognizers are back on the input thread; until then
    // gestures fire nothing.
    //
    // Reporting happens on main in `reportTriggerRecording`, which takes the outcome from the slot
    // once. A trigger claimed on the input thread queues a report, but every main-thread path that
    // could start or end a recording reports first, so a pending outcome is always delivered before
    // a new recording begins and its cleanup can never disarm the newer one. The queued report then
    // finds nothing and does nothing.

    private func startTriggerRecording() -> CommandResult {
        // Starting again restarts cleanly: the old recording is reported first, as cancelled, or with
        // its own outcome if the input thread already finished it and the report is still queued.
        // Done before the module check, so a failed start still ends the old recording.
        finishTriggerRecording(.cancelled)
        // The report's callback may itself have started a recording. That one stands: beginning
        // another here would drop it without a report.
        if case .recording = triggerRecording.state { return .ok }
        guard trackpad?.isRunning == true || keyboard?.isRunning == true else {
            return .failed(message: Loc.string("Neither the trackpad nor the keyboard module is running", comment: "Error when recording a trigger: both modules that can record are off or lack permissions. See Settings → Modules."))
        }
        let id = triggerRecording.begin()
        trackpad?.setTriggerRecording(true)
        status.recordingTrigger = true
        publish()
        DispatchQueue.main.asyncAfter(deadline: .now() + dependencies.triggerRecordingTimeout) { [weak self] in
            self?.finishTriggerRecording(.timedOut, id: id)
        }
        return .ok
    }

    /// Main thread. Finishes recording `id`, or whichever is in progress, unless someone else did,
    /// and reports whatever outcome is waiting.
    private func finishTriggerRecording(_ outcome: TriggerRecordingOutcome, id: UInt64? = nil) {
        triggerRecording.claim(id, outcome: outcome)
        reportTriggerRecording(closeOnInputThread: true)
    }

    /// Main thread. Reports the finished recording's outcome, if any is waiting: once per recording.
    /// No newer recording can be active here: `begin` only follows a report on main.
    private func reportTriggerRecording(closeOnInputThread: Bool) {
        guard let (id, outcome) = triggerRecording.takeOutcome() else { return }
        trackpad?.setTriggerRecording(false)
        let slot = triggerRecording
        if closeOnInputThread && started {
            // Queued after the trackpad's reconfiguration, so it runs once that is in place.
            inputThread.perform { slot.close(id) }
        } else {
            slot.close(id)
        }
        status.recordingTrigger = false
        publish()
        onTriggerRecordingFinished?(outcome)
    }

    /// A config reload or a module switch left nothing that could record a trigger.
    private func cancelTriggerRecordingIfNothingListens() {
        guard trackpad?.isRunning != true, keyboard?.isRunning != true else { return }
        finishTriggerRecording(.cancelled)
    }

    /// Input thread. nil: not recording, fire as usual. Otherwise whether to swallow the input.
    /// Runs before the pause, exclusion and rule checks: recording works regardless of them.
    private func recordIfRecording(_ trigger: Trigger) -> Bool? {
        switch triggerRecording.state {
        case .idle:
            return nil
        case .closing:
            // Just finished; the trackpad may still be armed for recording. Keys go on as usual.
            return trigger.sourceModuleID == "trackpad" ? false : nil
        case .recording:
            let outcome: TriggerRecordingOutcome
            if case .keyboardShortcut(let combo) = trigger, combo == TriggerRecording.cancelKey {
                outcome = .cancelled
            } else {
                // A tap is recorded without its zone (#19); the rule editor offers the zone. While
                // recording the trackpad arms zoneless taps only, but a tap recognized just before
                // that reconfiguration reached the input thread may still carry one.
                outcome = .recorded(trigger.withoutZone)
            }
            guard triggerRecording.claim(outcome: outcome) != nil else {
                // Lost the race to cancel, the timeout or a new recording: look again.
                return recordIfRecording(trigger)
            }
            DispatchQueue.main.async { [weak self] in
                self?.reportTriggerRecording(closeOnInputThread: true)
            }
            // Swallow the key (the tap also swallows its auto-repeat).
            return true
        }
    }

    // MARK: - Firing (input thread)

    /// Called by modules on the input thread. Must be fast: reads snapshots, queues actions, returns.
    /// A zoned tap falls back to less specific rules inside `RuleIndex.match`, so one tap fires at most
    /// one rule and an unmatched tap is reported once, with the zone it landed in.
    private func fire(_ trigger: Trigger, reportUnmatched: Bool) -> Bool {
        if let recorded = recordIfRecording(trigger) { return recorded }
        if paused.value { return false }
        guard let rule = index.value.match(trigger, frontBundleID: frontApp.bundleID.value) else {
            // A key press that matches no rule is never shown, whatever the module asked (ADR-0015).
            if reportUnmatched, trigger.sourceModuleID != "keyboard" {
                DispatchQueue.main.async { [weak self] in
                    self?.status.lastEvent = trigger.title
                    self?.publish()
                }
            }
            return false
        }
        // The index holds no waiting rule; checked again in case an approval was withdrawn meanwhile. A
        // waiting rule is as if it did not exist: its key press goes on to the app.
        guard runIfApproved(rule) else { return false }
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
        unreadableRulesChanged(saved: false)
        loadApprovals()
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
        cancelTriggerRecordingIfNothingListens()
        updateActionHandlers()
        refreshStatus()
    }

    /// Deletes exactly the unreadable rule `id` names in the file as it is on disk now, or nothing (#26).
    private func deleteUnreadableRule(_ id: UnreadableRuleID) -> CommandResult {
        // An outside edit the watcher has not reloaded yet: saving now would undo it, and the list the
        // user chose from may be out of date. Read the file and let the user look again.
        if store.hasChangedOnDisk(store.ruleFileURL(ruleFile.profile)) {
            reload()
            return .failed(message: Loc.string("The rules file changed on disk, so nothing was deleted. The list now shows the file as it is. Check it and try again.", comment: "Error when deleting a rule that could not be read."))
        }
        guard ruleFile.removeUnreadableRule(id) else {
            return .failed(message: Loc.string("That rule is no longer in the rules file as shown, so nothing was deleted. Check the list and try again.", comment: "Error when deleting a rule that could not be read."))
        }
        guard saveRulesAndRebuild() else {
            // Go back to what the file says: the rule is still in it.
            reload()
            return .failed(message: Loc.string("Could not save the rules file, so nothing was deleted.", comment: "Error when deleting a rule that could not be read."))
        }
        return .ok
    }

    /// False if the file could not be written.
    @discardableResult
    private func saveRulesAndRebuild() -> Bool {
        let saved = store.save(ruleFile)
        unreadableRulesChanged(saved: saved)
        rebuildIndex()
        refreshStatus()
        return saved
    }

    /// Call whenever `ruleFile` was loaded or saved. Unreadable rules are not in `ruleFile.rules`, so no
    /// index and no transport can run them (#21); the status lists them where they are in the file.
    private func unreadableRulesChanged(saved: Bool) {
        if saved {
            // Deleting, adding or moving rules moves them in the file; rules that could not be written
            // back are no longer there.
            ruleFile.unreadableRules = ruleFile.unreadableRulesAsSaved
        }
        status.unreadableRules = ruleFile.unreadableRules.map(\.summary)
    }

    private func rebuildIndex() {
        // Waiting rules are left out: their triggers are not armed and their keys pass through.
        let gate = self.gate.value
        status.waitingRules = gate.waiting(in: ruleFile.rules).count
        let newIndex = RuleIndex(rules: ruleFile.rules.filter(gate.allows), excludedApps: settings.excludedApps)
        index.set(newIndex)
        for module in modules where module.isRunning {
            module.rulesDidChange(newIndex, settings: settings)
        }
    }

    // MARK: - Approvals (ADR-0034)

    /// The only way a saved rule runs, from a trigger or any transport. Any thread: reads the gate only.
    private func runIfApproved(_ rule: Rule) -> Bool {
        guard gate.value.allows(rule) else { return false }
        executor.run(rule.actions)
        return true
    }

    /// Reads the store (main thread). Unreadable: every such rule waits, and the status says why.
    private func loadApprovals() {
        storedApprovals = approvalStore.load()
        if case .unreadable(let reason) = storedApprovals {
            dexLog("Dexterity: rule approvals cannot be read: \(reason)")
        }
        updateGate()
    }

    /// Publishes the approvals to the gate. Call `rebuildIndex` afterwards so the index follows.
    private func updateGate() {
        gate.set(ApprovalGate(stored: storedApprovals, session: sessionApprovals))
        if case .unreadable(let reason) = storedApprovals {
            status.approvalStoreProblem = reason
        } else {
            status.approvalStoreProblem = approvalWriteProblem
        }
    }

    /// Saves a rule. From the Rules window (`ui`) the save approves what it saves, when the user wrote it:
    /// a new rule, or a change to a rule that was allowed to run. It never approves a rule that is waiting
    /// (also when it is switched on or off, renamed or changed in the editor: it stays in the waiting list,
    /// where its full text is shown), a copy of a waiting rule, or a rule whose content did not change.
    /// From any other transport it is saved and waits. The old fingerprint is withdrawn unless another
    /// rule still has it.
    private func upsertRule(_ rule: Rule, from transport: Transport) -> CommandResult {
        let old = ruleFile.rules.first { $0.id == rule.id }
        let gate = self.gate.value
        let waitingBefore = Set(gate.waiting(in: ruleFile.rules).map(\.fingerprint))
        if let i = ruleFile.rules.firstIndex(where: { $0.id == rule.id }) {
            ruleFile.rules[i] = rule
        } else {
            ruleFile.rules.append(rule)
        }
        guard saveRulesAndRebuild() else {
            // Not in the file, so not approved; the copy in memory waits like any other.
            return .failed(message: Loc.string("Could not save the rules file, so the rule was not saved.", comment: "Error when saving a rule."))
        }
        let fingerprint = rule.fingerprint
        let userWroteIt = old.map { $0.fingerprint != fingerprint && gate.allows($0) } ?? true
        if transport == .ui, rule.needsApproval, userWroteIt, !waitingBefore.contains(fingerprint),
           !gate.approved.contains(fingerprint) {
            approve([fingerprint])
        }
        if let old, old.fingerprint != fingerprint {
            revokeUnlessStillUsed([old.fingerprint])
        }
        return .ok
    }

    /// `approveRules` (UI only). Approves the fingerprints that belong to rules that wait now; one that
    /// matches no rule (the rule changed after it was shown) approves nothing.
    private func approveRules(_ values: [String]) -> CommandResult {
        let waiting = Set(gate.value.waiting(in: ruleFile.rules).map(\.fingerprint))
        let requested = values.compactMap(RuleFingerprint.init(storedValue:))
        let matched = requested.filter(waiting.contains)
        let current = Set(ruleFile.rules.map(\.fingerprint))
        let gone = Set(values).count - Set(requested.filter(current.contains).map(\.value)).count
        if !matched.isEmpty { approve(matched) }
        guard gone == 0 else {
            return .failed(message: Loc.format("%lld rules changed after they were shown and still wait. Look at them again.", gone, comment: "After clicking Approve: some rules in the list were changed (by another app or in the file) before the click. Plural."))
        }
        return .ok
    }

    /// Approves on main. If the store cannot keep an approval, it holds until Dexterity quits.
    private func approve(_ fingerprints: [RuleFingerprint]) {
        for fingerprint in fingerprints {
            if storedApprovals.isReadable, case .loaded(var set) = storedApprovals {
                do {
                    try approvalStore.approve(fingerprint)
                    set.insert(fingerprint)
                    storedApprovals = .loaded(set)
                    continue
                } catch {
                    approvalWriteProblem = "\(error)"
                    dexLog("Dexterity: an approval could not be saved: \(error)")
                }
            }
            sessionApprovals.insert(fingerprint)
        }
        updateGate()
        rebuildIndex()
        refreshStatus()
    }

    /// Withdraws approvals of rules that were deleted or changed, unless another rule still does the same.
    /// Rules that disappear from the file by an outside edit keep theirs: nothing here runs then.
    private func revokeUnlessStillUsed(_ fingerprints: [RuleFingerprint]) {
        let inUse = Set(ruleFile.rules.map(\.fingerprint))
        let unused = fingerprints.filter { !inUse.contains($0) }
        guard !unused.isEmpty else { return }
        for fingerprint in unused {
            sessionApprovals.remove(fingerprint)
            guard case .loaded(var set) = storedApprovals, set.contains(fingerprint) else { continue }
            do {
                try approvalStore.revoke(fingerprint)
                set.remove(fingerprint)
                storedApprovals = .loaded(set)
            } catch {
                dexLog("Dexterity: an approval could not be withdrawn: \(error)")
            }
        }
        updateGate()
        rebuildIndex()
        refreshStatus()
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
            hidRemaps: hidRemaps,
            fire: { [weak self] trigger, reportUnmatched in
                self?.fire(trigger, reportUnmatched: reportUnmatched) ?? false
            },
            statusChanged: { [weak self] in
                DispatchQueue.main.async { self?.refreshStatus() }
            }
        )
        if !module.start(context: context) {
            dexLog("Dexterity: module \(module.id) did not start; missing: \(module.missingPermissions.map(\.rawValue))")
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
            self.applyLaunchAtLoginDefault()
            self.refreshStatus()
        }
    }

    // MARK: - Launch at login (issue #8)

    private func setLaunchAtLogin(_ enabled: Bool) -> CommandResult {
        let current = loginItem.state
        do {
            if enabled && !current.isOn {
                try loginItem.register()
            } else if !enabled && current.isOn {
                try loginItem.unregister()
            }
            return .ok
        } catch {
            return .failed(message: Loc.format("Could not change Open at Login: %@", error.localizedDescription, comment: "Error from the Open Dexterity at login switch. %@ is the system's error text."))
        }
    }

    /// Turns launch at login on once, after the first successful setup (LaunchAtLoginDefault).
    private func applyLaunchAtLoginDefault() {
        let decision = LaunchAtLoginDefault.decide(
            alreadyApplied: settings.launchAtLoginDefaultApplied,
            accessibilityGranted: dependencies.isAccessibilityTrusted(),
            autoEnableAllowed: autoEnableLaunchAtLogin,
            current: loginItem.state
        )
        switch decision {
        case .wait:
            return
        case .markApplied:
            markLaunchAtLoginDefaultApplied()
        case .enable:
            // Remembered even if registering fails, so a broken setup does not retry on every launch.
            markLaunchAtLoginDefaultApplied()
            if case .failed(let message) = setLaunchAtLogin(true) {
                dexLog("Dexterity: \(message)")
            }
        }
    }

    private func markLaunchAtLoginDefaultApplied() {
        guard !settings.launchAtLoginDefaultApplied else { return }
        settings.launchAtLoginDefaultApplied = true
        store.save(settings)
    }

    private func refreshStatus() {
        updateStatusFields()
        publish()
    }

    private func updateStatusFields() {
        status.paused = paused.value
        status.accessibilityGranted = dependencies.isAccessibilityTrusted()
        status.trackpadDevices = trackpad?.deviceCount ?? 0
        status.keyboardTapActive = keyboard?.tapActive ?? false
        status.launchAtLogin = loginItem.state
    }

    private func publish() {
        onStatusChange?(status)
    }
}
