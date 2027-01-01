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
    /// A slide changed a level, or found it cannot (#65): for the indicator. Main thread, newest only.
    public var onLevelIndicator: ((LevelIndicator) -> Void)?
    /// The panel of a window switch (#88, ADR-0044): its newest state, `closed` after every end. Main thread,
    /// coalesced. The windows' titles are in it: show them, never store or log them.
    public var onWindowSwitch: ((WindowSwitchPanelState) -> Void)?
    /// The user wants the switcher's windows drawn. Main thread.
    public var showsSwitcherPictures: Bool { windowSettings().switcherPictures }
    /// The leader hint (#107, ADR-0052): what can follow the leader, `closed` after every end. Main thread, newest only, with a
    /// number that only grows: drop a state older than the last one shown. Rule names only; never stored or logged.
    public var onSequenceHint: ((SequenceHintState) -> Void)? {
        get { sequenceHintFeed.onHint }
        set { sequenceHintFeed.onHint = newValue }
    }
    private let sequenceHintFeed = SequenceHintFeed()
    /// The sign of a layer switched on by a tap (#114), newest only, on main.
    public var onLayerSign: ((LayerSignState) -> Void)? {
        get { layerSignFeed.onSign }
        set { layerSignFeed.onSign = newValue }
    }
    private let layerSignFeed = LayerSignFeed()
    /// What the hint of the protection from ⌘Q and ⌘W says (ADR-0060), newest only, on main.
    public var onQuitHint: ((QuitHintState) -> Void)? {
        get { quitHintFeed.onHint }
        set { quitHintFeed.onHint = newValue }
    }
    private let quitHintFeed = QuitHintFeed()
    /// The keys that type q and w with ⌘ in the layout in use. Written on main, read by the input thread.
    private let protectedKeys = Atomic(ProtectedKeys.ansi)
    /// What `watchInputMethods` was last asked for on account of typing.
    private var typingNeedsInputSource = false
    /// A trigger recording ended: exactly once per accepted `startTriggerRecording`. Main thread.
    /// A recorded key combo is a key press (ADR-0015): it goes only here, never to status or logs.
    public var onTriggerRecordingFinished: ((TriggerRecordingOutcome) -> Void)?
    /// The touch visualizer's newest update (#54, ADR-0037): fingers, device, what was recognized and why
    /// not. Main thread, at most one per screen refresh, only between `setTouchVisualizer(active: true)`
    /// and `false`. Never stored or logged (ADR-0015).
    public var onTouchVisualizer: ((TouchVisualizerUpdate) -> Void)?
    /// What happens while a new shape is being recorded (ADR-0046): each drawing, each touch that was none, and the end,
    /// exactly once per accepted `startShapeRecording`. Main thread. A drawing goes only here: never stored, logged or
    /// put in a status (ADR-0015).
    public var onShapeRecording: ((ShapeRecordingEvent) -> Void)?

    /// The sign of a macro being recorded (#114, ADR-0061 part 2): show it on every screen, or close it. Main thread.
    /// Return where it is shown, or nil if it cannot be: a recording starts only after that, and without a handler it never
    /// does.
    public var onMacroSign: ((MacroSignState) -> MacroSignShown?)?
    /// A rule asks for a utility's window (ADR-0075). Main thread.
    public var onUtility: ((Utility) -> Void)?
    /// What a recording of a macro made: once for every accepted `startMacroRecording` that was not cancelled, discarded
    /// or ended by Quit. Main thread. It holds what the user typed: it goes only here, never to a status or a log (ADR-0015).
    public var onMacroRecording: ((MacroRecordingFinished) -> Void)?

    /// The "Show snippets" panel (ADR-0054 point 9): open with the snippets it may insert, or closed. Main thread. The
    /// texts go to the app's own panel only. Without a handler the panel never opens.
    public var onSnippetMenu: ((SnippetMenuState) -> Void)?

    /// The label with the layout's short name (ADR-0055 point 6): show it, or take it away. Main thread. Only for the app's own
    /// panel; never stored or logged.
    public var onLayoutLabel: ((LayoutLabelState) -> Void)?
    /// The panel of menu shortcuts (#113, ADR-0057): what to draw. Main thread. Titles go to the panel only.
    public var onMenuShortcuts: ((MenuPanelState) -> Void)?
    /// Where a window dragged to an edge would go, in Cocoa coordinates; nil takes the picture away (ADR-0066). Main thread.
    public var onSnapPreview: ((CGRect?) -> Void)?

    /// The windows of the cleaning lock (#112, ADR-0060): show them, or close them. Main thread. Return whether they are
    /// shown: the lock takes hold only after that, and without a handler it never starts.
    public var onCleaningScreen: ((CleaningScreenState) -> Bool)?

    /// The question before the Trash is emptied (#172): show it (again: bring it to the front) or close it. Main thread.
    /// Return whether it is shown: without a handler nothing happens. Only `confirmEmptyTrash` with its number empties.
    public var onTrashQuestion: ((TrashQuestionState) -> Bool)?
    /// What a quick action that a rule asked for has to say (#172). Main thread. It may name disks: on screen only.
    public var onQuickNotice: ((QuickNotice) -> Void)?

    public private(set) var status = EngineStatus()
    public private(set) var settings = AppSettings()
    public private(set) var ruleFile = RuleFile(profile: "default", rules: [])
    /// The user's own shapes as shapes.json holds them, unreadable ones too (ADR-0046). Main thread.
    public private(set) var shapeFile = ShapeFile()
    /// The known drawn shapes: the ready-made ones and the own ones in use. The modules have the same value.
    public private(set) var shapes = ShapeLibrary.readyMade
    private var shapesRevision = 0
    /// The snippets as snippets.json holds them (ADR-0054). Main thread.
    public private(set) var snippetFile = SnippetFile()
    private(set) var snippetPrints = SnippetFingerprints()
    private var snippetsRevision = 0
    /// The open panel: the app in front when it opened, and what each listed snippet did then. Main thread.
    private var snippetMenu: (session: Int, front: String, prints: [String: RuleFingerprint])?
    private var snippetSessions = 0
    /// A snippet picked in the panel whose text was not sent on its way yet; the keyboard module holds the user's keys.
    private var picked: PickedSnippet?

    private struct PickedSnippet {
        let session: Int
        let id: String
        let shown: RuleFingerprint
        let front: String
        let cancels: Int
        /// The panel was taken away and the release is on its way.
        var left = false
    }
    /// While set, keys typed belong to the panel: no abbreviation, no shortcut rule, nothing waits. Any thread.
    private let snippetMenuOpen = Atomic(false)
    /// Raised by everything that ends the panel from outside; a snippet picked before it is not inserted.
    private let snippetCancels = Counter()
    private let clipboard: SnippetClipboard
    /// Counts the texts asked for (`TypingEnvironment.prepare`); only the newest is prepared. Main thread.
    private var preparations = 0
    private let inputMethods: InputMethodWatching
    private var watchesInputMethods = false
    /// The action "Switch keyboard layout" (#110, ADR-0055), and the layout selected before the present one while a rule needs it.
    /// Main thread.
    let layoutSwitcher: LayoutSwitcher
    /// An input method is selected (nothing typed is matched), and how often the input source changed.
    private let inputSource = Atomic(InputSource(composes: false, layout: nil))
    private let inputSourceChanges = Counter()
    /// Grows with every rule that runs: it may move the cursor or change the text, so what was typed counts no more.
    private let ruleRuns = Counter()
    /// Apps where Dexterity does nothing, as the input thread reads them.
    private let excludedApps = Atomic<Set<String>>([])
    /// Counts up when the user's key remaps or the keyboards read last change (#103). Main thread.
    private var keyRemapsRevision = 0
    /// The keyboards `refreshKeyboards` read last, by vendor and product; nil until it has, or if hidutil failed.
    private var keyboardChoices: [KeyboardChoice]?
    /// What the unreadable shapes were when the revision last moved: a change to them alone is a change too.
    private var shapesUnreadableSeen: [UnreadableShape] = []
    private var shapesUnusedSeen = 0
    /// A new shape is being recorded: no rule runs meanwhile, as in a gesture check step. Main thread.
    private var recordingShape = false
    /// Each recording has a number; a result that carries another one is from a recording that ended, and is dropped.
    private var recordingNumber = 0
    /// The drawing being made, from the input thread to main, newest only (ADR-0046). Never kept.
    let shapeLiveFeed: ShapeLiveFeed

    public let store: ConfigFolderStore
    /// Internal, not private, so tests can wait for blocks queued on it.
    let inputThread = InputThread()
    private let executor = ActionExecutor()
    /// The variables of rules (#108, ADR-0053): read on the input thread together with the app in front, written on the thread that
    /// decided a rule and from main. Memory only.
    let variables: VariableStore
    /// Quit has begun: a sequence of keys in the action queue posts no more.
    private let quitting = Atomic(false)
    /// Internal, not private, so tests can pretend another app is in front.
    let frontApp: FrontAppTracker
    /// Grows whenever the app in front or a variable changes (#132).
    private let contextChanges: ContextChanges
    private let index = Atomic<RuleIndex>(.empty)
    /// No rule runs: the user's Pause, or a gesture check step that holds rules back. What the input thread reads.
    private let paused = Atomic<Bool>(false)
    /// The user's own Pause (the menu, `setPaused`): what the status shows. Main thread.
    private var userPaused = false
    private let triggerRecording = TriggerRecordingSlot()
    /// Records macros (#114, ADR-0061). Internal for tests.
    private(set) lazy var macroRecording: MacroRecordingController = makeMacroRecording()
    /// Its listen-only tap for clicks. Input thread.
    private let macroPointer: MacroPointerTapping
    /// The recording that tap was made for, so that a late end of an older one leaves it alone. Input thread.
    private var macroPointerNumber = 0
    /// The recording that ended and is about to be handed over. Main thread. A cancel, a new start and Quit clear it.
    private var macroToDeliver: Int?
    /// The recording that holds rules back, from its start until main has tidied it up. Main thread.
    private var recordingMacroNumber: Int?
    /// The same for any thread: no rule runs while a macro is recorded.
    private let recordingMacro = Atomic(false)
    /// Plays macros (#114, ADR-0061): the only owner that posts their keys and clicks. Internal for tests.
    private(set) lazy var macros: MacroRunner = makeMacroRunner()
    /// Follows continuous gestures and holds the pointer meanwhile (ADR-0036). Internal for tests.
    let slider: Slider
    /// The Command key of the app switcher (#90). Only the slider presses it; the engine starts and settles it.
    let appKeys: AppSwitcherKeys
    /// The keyboard module is being stopped: no switch of apps may begin (#90). Read on the input thread.
    private let keyTapStopping = Atomic(false)
    private var sleepObservers: [NSObjectProtocol] = []

    // Touch visualizer (#54, ADR-0037). Main thread, except the feed, which the input thread posts to.
    /// Internal, not private, so tests can count what was posted.
    let touchFeed: TouchVisualizerFeed
    /// The window asked for it.
    private var touchVisualizerWanted = false
    /// The visualizer waits while any of these holds (each has its own end: a Mac that wakes with its
    /// screens off, or screens that wake while another user is in front, still wait).
    private var systemAsleep = false
    private var screensAsleep = false
    private var sessionInactive = false
    /// Any of the three above, for the input thread: no tap waits for a second one meanwhile (#55).
    private let asleep = Atomic<Bool>(false)
    /// The trackpad module holds the feed now.
    private(set) var touchVisualizerActive = false
    /// Why the last gesture only the check recognized has no rule, by session: worked out once.
    private var unarmedReason: (session: Int, reason: UnarmedReason)?

    // Gesture check (#79, ADR-0045). Main thread.
    /// A step of the check holds every rule back. Never the user's Pause: ending the check puts back exactly
    /// what the user has chosen, whatever he chose meanwhile.
    private var gestureCheckHoldsRules = false
    /// The cleaning lock (#112, ADR-0060): no rule runs while it does, whether or not the mouse is locked. Never the user's
    /// Pause. Main thread.
    private var cleaningHoldsRules = false
    /// The lock itself. Any thread.
    let cleaning: CleaningLockController
    /// Its tap for the trackpad and mouse. Input thread.
    private let cleaningPointer: CleaningPointerTapping
    /// What the visualizer's check arms on top of the rules for the step.
    private var gestureCheckArm: Set<Trigger> = []
    /// The run whose folder the touch recording under way is saved in, if any.
    private var touchRecordingRun: String?

    // Approvals (ADR-0034). `gate` is the one check before any rule runs; the input thread only reads it.
    // The store (the keychain) is read on main, at start and on every reload, never on the input thread.
    /// The approvals the input thread reads (internal: a test takes an approval away without a rebuilt index, the second line of defence).
    let gate = Atomic<ApprovalGate>(ApprovalGate())
    private let approvalStore: RuleApprovalStoring
    private var storedApprovals: RuleApprovals = .loaded([])
    /// Approved by the user while the store could not keep it: lasts until Dexterity quits.
    private var sessionApprovals: Set<RuleFingerprint> = []
    /// Fingerprints whose latest write or withdrawal is in the writer's queue (#109). Main thread.
    private var underWay: [RuleFingerprint: (approve: Bool, ticket: Int)] = [:]
    private var approvalTickets = 0
    private let approvalWriter: ApprovalWriter
    /// Up to this many approvals are written at once on main, as ever; more go to the writer's queue.
    static let approvalsWrittenAtOnce = 20
    /// How long Quit waits for the writer: approvals 1 s in all (one not written is asked again), revocations up to 5 s
    /// (one not written leaves an approval of something deleted or changed).
    static let approvalQuitLimit: TimeInterval = 1
    static let revocationQuitLimit: TimeInterval = 5
    /// The last approval the store refused to write, if any.
    private var approvalWriteProblem: String?

    private let dependencies: EngineDependencies
    /// Internal, not private, so tests can wait for hidutil runs.
    let hidRemaps: HIDRemapController
    let pointerSpeed: PointerSpeedController
    private var pointerWanted = PointerSettings()
    private var pointerCount: Int?
    private var pointerArrivals = 0
    private let modules: [DexterityModule]
    private var trackpad: TouchSourceModule? { modules.lazy.compactMap { $0 as? TouchSourceModule }.first }
    private var keyboard: KeyTapModule? { modules.lazy.compactMap { $0 as? KeyTapModule }.first }
    private var layoutsModule: LayoutsModule? { modules.lazy.compactMap { $0 as? LayoutsModule }.first }
    private var menuModule: MenuShortcutsModule? { modules.lazy.compactMap { $0 as? MenuShortcutsModule }.first }
    /// Who looks at the keyboard's events (#113): handed to the keyboard module, again each time it starts. Main thread.
    private var keyObserver: KeyObserving?
    private var keepAwakeModule: KeepAwakeModule? { modules.lazy.compactMap { $0 as? KeepAwakeModule }.first }
    /// Counts up whenever anything of "Keep Awake" changes (#172). Main thread.
    private var keepAwakeRevision = 0
    private var macLoadModule: MacLoadModule? { modules.lazy.compactMap { $0 as? MacLoadModule }.first }
    /// Counts up whenever the settings of "Mac load" change (#172). Never a reading. Main thread.
    private var macLoadRevision = 0
    private var fansModule: FansModule? { modules.lazy.compactMap { $0 as? FansModule }.first }
    private var fansOnScreen = false
    private var lastFanStatus: FanStatus?
    /// A new reading of the fans, or none any more (`FansModule`). Main thread.
    public var onFans: ((FansState) -> Void)?
    private var quickActionsModule: QuickActionsModule? { modules.lazy.compactMap { $0 as? QuickActionsModule }.first }
    /// Counts up whenever anything of "Quick actions" changes (#172). Main thread.
    private var quickActionsRevision = 0
    private let quickActions: QuickActionsRunner
    /// The menu's section "Mac" is on screen. Main thread.
    private var macSectionOnScreen = false
    /// A reading of "Mac load" (#172), newest only, and a notification it asks for. Main thread. Only while the module runs.
    public var onMacLoad: ((MacLoadState) -> Void)?
    public var onMacAlert: ((MacAlert) -> Void)?
    /// Whether the module is switched on: the user's choice, else the module's own default.
    private func isEnabled(_ module: DexterityModule) -> Bool { moduleSettings[module.id]?.enabled ?? module.enabledByDefault }
    /// Modules switched off whose choice could not be saved: off until the app quits, also after a reload.
    private var offForSession: Set<String> = []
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
        let contextChanges = ContextChanges()
        self.contextChanges = contextChanges
        self.variables = VariableStore(changes: contextChanges)
        self.frontApp = FrontAppTracker(changes: contextChanges, follows: dependencies.followsFrontApp)
        self.dependencies = dependencies
        self.hidRemaps = HIDRemapController(
            markerURL: store.hidRemapMarkerURL, hidutil: dependencies.hidutil, currentBoot: dependencies.bootSession,
            productNames: dependencies.keyboardProductNames
        )
        self.pointerSpeed = PointerSpeedController(markerURL: store.pointerMarkerURL, hid: dependencies.pointerHID,
                                                   currentBoot: dependencies.bootSession)
        self.modules = dependencies.makeModules()
        self.loginItem = dependencies.loginItem
        self.autoEnableLaunchAtLogin = autoEnableLaunchAtLogin
        self.approvalStore = dependencies.ruleApprovals
        self.approvalWriter = ApprovalWriter(store: dependencies.ruleApprovals)
        self.clipboard = SnippetClipboard(dependencies.clipboard)
        self.inputMethods = dependencies.inputMethods
        self.layoutSwitcher = LayoutSwitcher(dependencies.keyboardLayouts)
        let appKeys = AppSwitcherKeys(
            backend: dependencies.switcherKeys, markerURL: store.appSwitcherMarkerURL,
            isAccessibilityTrusted: dependencies.isAccessibilityTrusted, timing: dependencies.sliderTiming,
            now: dependencies.monotonicNow)
        self.appKeys = appKeys
        self.cleaning = CleaningLockController(environment: CleaningLockController.Environment(
            now: dependencies.monotonicNow, secureInputIsOn: dependencies.secureInputIsOn,
            isAccessibilityTrusted: dependencies.isAccessibilityTrusted, watchInterval: dependencies.cleaningWatchInterval))
        self.cleaningPointer = dependencies.cleaningPointer
        self.macroPointer = dependencies.macroPointer
        self.quickActions = QuickActionsRunner(
            system: dependencies.quickActions,
            protected: [Bundle.main.bundleURL, store.root].map { $0.resolvingSymlinksInPath().path })
        // The key tap is what ends a switch of apps when the user types: no tap, no switch. Read on the input thread,
        // where the tap is started and stopped.
        let tapModules = modules.compactMap { $0 as? KeyTapModule }
        let stopping = keyTapStopping
        self.slider = Slider(pointer: dependencies.pointer, levels: dependencies.levels,
                                  windows: dependencies.windows,
                                  isAccessibilityTrusted: dependencies.isAccessibilityTrusted,
                                  timing: dependencies.sliderTiming,
                                  now: dependencies.monotonicNow,
                                  keys: appKeys,
                                  keyTapRunning: { tapModules.contains { $0.tapActive } && !stopping.value })
        touchFeed = TouchVisualizerFeed(now: dependencies.monotonicNow)
        shapeLiveFeed = ShapeLiveFeed(now: dependencies.monotonicNow)
        slider.onIndicator = { [weak self] indicator in self?.onLevelIndicator?(indicator) }
        slider.onWindowSwitch = { [weak self] state in self?.onWindowSwitch?(state) }
        slider.onStep = { [weak self] in self?.playStepHaptic() }
        // Keys are free the moment the lock ends; main only tidies up after it, when it gets to it.
        cleaning.onEnded = { [weak self] _ in DispatchQueue.main.async { self?.finishCleaning() } }
        touchFeed.onUpdate = { [weak self] update in self?.deliverTouchUpdate(update) }
        // Made now, on main: the input thread uses it later.
        _ = macroRecording
        macros.onStopped = { [weak self] reason in DispatchQueue.main.async { self?.macroStopped(reason) } }
        executor.playMacro = { [weak self] macro, rest, ticket in
            // Not waited for: what stops a macro meanwhile is in the ticket.
            DispatchQueue.main.async { self?.startMacro(macro, rest: rest, ticket: ticket) }
        }
        executor.keySender = dependencies.keySender
        let stopFlags = (paused: paused, asleep: asleep, tapStopping: keyTapStopping, quitting: quitting)
        executor.shouldStopKeys = { stopFlags.paused.value || stopFlags.asleep.value || stopFlags.tapStopping.value || stopFlags.quitting.value }
        shapeLiveFeed.onUpdate = { [weak self] value in self?.shapeLiveArrived(value) }
        // From the hidutil queue to main, never waiting: Quit waits for that queue on main (#67).
        hidRemaps.onProblem = { [weak self] problem in
            DispatchQueue.main.async { self?.setKeyRemapProblem(problem) }
        }
    }

    // MARK: - Lifecycle

    public func start() {
        approvalWriter.report = { [weak self] batch in self?.approvalsWritten(batch) }
        guard !started else { return }
        started = true
        quitting.set(false)
        // Variables live in memory only: all are off after a start (ADR-0053 point 8).
        variables.clear()
        inputThread.startAndWait()
        // Dexterity's own windows and menus, for clicks (#56): main publishes, the input thread reads.
        let ownUI = self.ownUI
        dependencies.ownUI.start { ownUI.set($0) }
        // Trackpad settings change in System Settings: read them again when it stops being in front (#56).
        quickActions.changed = { [weak self] in self?.quickActionsDidChange() }
        quickActions.announce = { [weak self] notice in self?.onQuickNotice?(notice) }
        quickActions.question = { [weak self] state in self?.onTrashQuestion?(state) ?? false }
        frontApp.onChange = { [weak self] old, new in
            guard new != old else { return }
            // The panel inserts into the app it was opened over: another app ends it (ADR-0054 point 9).
            self?.closeSnippetMenu()
            self?.closeMenuShortcuts()
            self?.layoutsModule?.appCameToFront(new)
            self?.keyboard?.frontAppChanged()
            guard old == Self.systemSettingsBundleID else { return }
            self?.refreshStatus()
        }
        loadConfiguration()
        // Remaps a crash left on are cleared before the keyboard module applies the configured ones
        // (security audit D5). Queued, never waited for.
        hidRemaps.clearLeftovers()
        pointerSpeed.restore()
        pointerSpeed.onApplied = { [weak self] count in
            DispatchQueue.main.async { self?.pointerCount = count }
        }
        dependencies.pointerDevices.onArrival = { [weak self] in self?.pointerDeviceArrived() }
        // The same for a Command key a crash left down (#90).
        appKeys.clearLeftovers()
        startEnabledModules()
        rebuildIndex()
        updateActionHandlers()
        updateTouchVisualizer()

        store.watch { [weak self] in
            self?.reload()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.trackpad?.restartDevices()
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.displaysChanged() }
        // A slide never outlives the screen or the session: sleep, display sleep, a switch to another user.
        // The touch visualizer stops reading too, until that same condition ends (#54).
        let center = NSWorkspace.shared.notificationCenter
        let conditions: [(start: Notification.Name, end: Notification.Name, lockEnd: CleaningEnd, set: (Engine, Bool) -> Void)] = [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, .sleep, { $0.systemAsleep = $1 }),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, .screensSleep,
             { $0.screensAsleep = $1 }),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
             .sessionInactive, { $0.sessionInactive = $1 })
        ]
        for condition in conditions {
            sleepObservers.append(center.addObserver(forName: condition.start, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.endMacroRecording(.asleep)
                self.macros.stop(.asleep)
                self.endCleaning(condition.lockEnd)
                self.slider.endAll()
                self.quickActions.closeQuestion()
                // A drawing being recorded is not carried over a sleep (ADR-0046).
                self.endShapeRecording()
                condition.set(self, true)
                self.macLoadModule?.setAsleep(self.macAsleep)
                self.fansModule?.setAsleep(self.macAsleep, control: self.systemAsleep || self.sessionInactive)
                // A tap waiting for a second one never fires after sleep (#55). The flag first: from now on no
                // tap begins to wait, and the drop, queued after it, takes the one that may just have begun.
                self.asleep.set(true)
                self.closeSnippetMenu()
                self.closeMenuShortcuts()
                self.trackpad?.dropWaitingTaps()
                // Keys held back or held down by the key engine do not outlive sleep either (ADR-0048).
                self.keyboard?.endKeys()
                self.layoutsModule?.hold()
                self.updateTouchVisualizer()
            })
            sleepObservers.append(center.addObserver(forName: condition.end, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                condition.set(self, false)
                self.macLoadModule?.setAsleep(self.macAsleep)
                self.fansModule?.setAsleep(self.macAsleep, control: self.systemAsleep || self.sessionInactive)
                self.asleep.set(self.systemAsleep || self.screensAsleep || self.sessionInactive)
                self.updateTouchVisualizer()
            })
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
        // No sequence of keys posts another key from here on.
        quitting.set(true)
        // Nor does a macro. Nothing waits for its pauses.
        macros.close()
        endMacroRecording(.quit)
        macroToDeliver = nil
        endCleaning(.quit)
        quickActions.close()
        closeSnippetMenu()
        closeMenuShortcuts()
        displayChange?.cancel()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let screenEdges { inputThread.performSync { screenEdges.stop() } }
        screenEdges = nil
        systemEvents?.watch([:])
        systemEvents = nil
        watchedEvents = [:]
        if let buttons { inputThread.performSync { buttons.stop() } }
        buttons = nil
        if let scrollTap { inputThread.performSync { scrollTap.onPress?(); scrollTap.stop() } }
        scrollTap = nil
        windowDrag?.close()
        windowDrag = nil
        // Only a switcher that was made has a panel of its own to take away.
        if let switcher {
            switcher.configure(.off)
            onWindowSwitch?(.closed)
        }
        switcher = nil
        edgeSnap?.configure(enabled: false)
        edgeSnap = nil
        onSnapPreview?(nil)
        // End a recording in progress. One the input thread has just finished is still waiting in
        // the slot and is reported below with its own outcome.
        triggerRecording.claim(outcome: .cancelled)
        endShapeRecording()
        // The pointer is released before Quit goes on (ADR-0036), and no slide begins after that.
        slider.close()
        slider.waitForPointer()
        // The Command key of the app switcher is let go before Quit goes on (#90), for half a second at most.
        slider.waitForKeys()
        touchVisualizerWanted = false
        macSectionOnScreen = false
        fansOnScreen = false
        updateTouchVisualizer()
        // The gesture check ends with the window (#79): nothing is held back or armed after Quit.
        endGestureCheck()
        // Brightness keys a drain may still be pressing stop at the slide's end (ADR-0038): wait for that.
        slider.waitForLevels()
        slider.waitForWindows()
        modules.filter(\.isRunning).forEach { $0.stop() }
        // What a snippet was pasted over comes back before Quit.
        clipboard.restoreNow()
        // Approvals still being written get a moment more (#109). What is not written then waits for approval after the
        // next start: fail closed. Revocations are written first (`ApprovalWriter.finish`).
        let unwritten = approvalWriter.finish(within: Self.approvalQuitLimit, revocations: Self.revocationQuitLimit)
        if unwritten > 0 { dexLog("Dexterity: \(unwritten) approval changes were not written before Quit") }
        watchInputMethods(false)
        layoutSwitcher.watch(false)
        // A click tap kept for a swallowed press's up goes now: the input thread is about to end (#56).
        trackpad?.releaseMouseTap()
        dependencies.ownUI.stop()
        // On Quit the app exits right after this: give hidutil a moment to clear the remaps, or launchd
        // may kill it first (security audit F6). If it does, the marker stays and the next start clears.
        hidRemaps.waitUntilIdle(timeout: HIDRemapController.quitTimeout)
        // The mice were given their old values back when the module stopped, above.
        updatePointerSpeed()
        pointerSpeed.waitUntilIdle(timeout: PointerSpeedController.quitTimeout)
        store.stopWatching()
        crashScan?.cancel()
        crashScan = nil
        permissionTimer?.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        sleepObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        sleepObservers = []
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

        // A save ends a recording of a macro, whatever it saves (ADR-0061): when in doubt, it ends.
        if recordingMacroNumber != nil, Self.isSave(command) {
            if case .setModuleEnabled(let id, false) = command, id == keyboard?.id { endMacroRecording(.keyboardStopped) }
            endMacroRecording(.changed)
        }

        switch command {
        case .startMacroRecording(let origin, let room):
            return startMacroRecording(origin: origin, room: room)

        case .stopMacroRecording(let number):
            if number == recordingMacroNumber { endMacroRecording(.stopped) }
            return .ok

        case .cancelMacroRecording(let number):
            if number == recordingMacroNumber { endMacroRecording(.dismissed) } else { macroRecording.forget(number) }
            if number == macroToDeliver { macroToDeliver = nil }
            return .ok

        case .getMacroRecording:
            return .macroRecording(macroRecording.progress())

        case .getStatus:
            // Launch at login can change in System Settings at any time: read it fresh.
            // A read: update the fields, but do not publish (observers may ask for the status).
            updateStatusFields()
            return .status(status)

        case .listRules:
            return .rules(ruleFile.rules)

        case .listSnippets:
            let gate = self.gate.value
            return .snippets(SnippetList(snippets: snippetFile.snippets,
                                         waiting: waitingSnippets(gate).map {
                                             WaitingSnippet(snippet: $0, fingerprint: snippetPrints.of($0))
                                         },
                                         unreadable: snippetFile.unreadable.count, unused: snippetFile.unusedCount))

        case .saveSnippet(let snippet, let basedOn):
            return saveSnippet(snippet, basedOn: basedOn)

        case .deleteSnippet(let id):
            return deleteSnippet(id)

        case .setSnippetEnabled(let id, let enabled):
            return setSnippetEnabled(id, enabled: enabled)

        case .approveSnippets(let fingerprints):
            return approveSnippets(fingerprints)

        case .importSnippets(let snippets):
            return importSnippets(snippets)

        case .insertSnippetFromMenu(let id, let session, let afterClicks):
            return insertFromMenu(id, session: session, afterClicks: afterClicks)

        case .closeSnippetMenu(let session):
            // The panel was dismissed: after a choice made with the mouse, that takes the choice back.
            if snippetMenu?.session == session { closeSnippetMenu() }
            return .ok

        case .getVariables:
            return .variables(variables.snapshot().active.map { ActiveVariable(name: $0.name, value: $0.value) })

        case .turnAllVariablesOff:
            if variables.clear() { variablesDidChange() }
            return .ok

        case .listModules:
            return .modules(modules.map(info(for:)))

        case .getProblemReport:
            return .problemReport(
                ProblemReport.make(
                    system: systemInfo,
                    modules: modules.filter(isEnabled).map(\.id),
                    crashLog: pendingCrash
                ),
                latestTouchRecording: store.latestRecording()?.lastPathComponent
            )

        case .markCrashReportShown(let crashDate):
            return markCrashReportShown(crashDate) ? .ok : .failed(message: Self.settingsNotSavedMessage)

        case .listUnreadableRules:
            return .unreadableRules(ruleFile.unreadableRules)

        case .deleteUnreadableRule(let id):
            return deleteUnreadableRule(id)

        case .listSystemGestures:
            // Read now, not cached: the user may have just changed Trackpad settings. Never written. The
            // status (Force Click, clicks without the button) is read again with them.
            refreshStatus()
            return .systemGestures(SystemGestureMap.uses(dependencies.systemPreferences.trackpadPreferences()))

        case .listShortcuts:
            // Read now, not cached: the user may have just changed Keyboard settings. Never written.
            let preferences = dependencies.systemPreferences.values(domain: SystemShortcutMap.domain, keys: [SystemShortcutMap.key])
            return .shortcuts(ShortcutSheet.rows(
                rules: ruleFile.rules,
                waiting: Set(self.gate.value.waiting(in: ruleFile.rules).map(\.id)),
                system: SystemShortcutMap.parse(preferences?[SystemShortcutMap.key], macOSMajor: dependencies.macOSMajorVersion()),
                snippets: snippetFile.snippets
            ))

        case .listSystemLevels:
            // Read now: the output or the displays may have changed. Nothing is written.
            return .systemLevels(SystemLevel.allCases.map { SystemLevelInfo(level: $0, reading: dependencies.levels.read($0)) })

        case .getFunctionKeys:
            let key = "com.apple.keyboard.fnState"
            let value = dependencies.systemPreferences.values(domain: SystemGestureMap.globalDomain, keys: [key])?[key]
            // Absent is macOS's default: the keys do what is printed on them.
            return .functionKeys(standard: value == .number(1))

        case .requestAccessibility:
            dependencies.requestAccessibility()
            // Watched again also after it was taken back while Dexterity runs.
            if !dependencies.isAccessibilityTrusted() { pollPermissions() }
            refreshStatus()
            return .ok

        case .getKeepAwake:
            return .keepAwake(keepAwakeState())

        case .saveKeepAwake(let settings):
            return saveKeepAwake(settings)

        case .holdAwake(let duration):
            return changeHold { $0.holdAwake(duration) }

        case .releaseAwake:
            return changeHold { $0.releaseHold() }

        case .getFans:
            return .fans(fansState())

        case .setFansOnScreen(let active):
            fansOnScreen = active
            fansModule?.setOnScreen(active)
            return .ok

        case .setFanControl(let enabled):
            return setFanControl(enabled)

        case .setFanProfile(let profile):
            return fansModule?.choose(profile) == true ? .ok : fanFailure

        case .saveFanPresets(let presets):
            return saveFanPresets(presets)

        case .getWindowSettings:
            return .windowSettings(windowSettings(), macOSTiles: dependencies.macOSTilesByDrag())

        case .saveWindowSettings(let settings):
            return saveWindowSettings(settings)

        case .getScrollSettings:
            return .scrollSettings(scrollSettings.value)

        case .saveScrollSettings(let settings):
            return saveScrollSettings(settings)
        case .getPointerSettings:
            let settings = moduleSettings[MouseModule.moduleID].map(PointerSettings.init(settings:)) ?? PointerSettings()
            return .pointerSettings(settings, mice: pointerWanted.changesSomething ? pointerCount : nil)
        case .savePointerSettings(let settings):
            return savePointerSettings(settings)

        case .getWindowLayouts:
            return .windowLayouts(windowLayouts())

        case .saveWindowLayout(let name):
            return saveWindowLayout(name)

        case .deleteWindowLayout(let name):
            return writeWindowLayouts(windowLayouts().filter { $0.name != name })

        case .setWindowLayoutAutomatic(let name, let on):
            var layouts = windowLayouts()
            for index in layouts.indices where layouts[index].name == name { layouts[index].automatic = on }
            return writeWindowLayouts(layouts)

        case .setWindowLayoutOpensApps(let name, let on):
            var layouts = windowLayouts()
            for index in layouts.indices where layouts[index].name == name { layouts[index].opens = on ? true : nil }
            return writeWindowLayouts(layouts)

        case .restoreWindowLayout(let name):
            restoreWindowLayout(name)
            return .ok

        case .toggleFanBoost:
            return fansModule?.toggleBoost() == true ? .ok : fanFailure

        case .checkFans:
            return fansModule?.check() == true ? .ok : fanFailure

        case .allowFanHelper:
            return fansModule?.allowHelper() == true ? .ok : fanFailure

        case .getMacLoad:
            return .macLoad(macLoadState())

        case .saveMacLoad(let settings):
            return saveMacLoad(settings)

        case .setMacSectionOnScreen(let active):
            macSectionOnScreen = active
            macLoadModule?.setOnScreen(active)
            return .ok

        case .getMicrophone:
            return .microphone(microphoneState())

        case .saveMicrophone(let settings):
            return saveMicrophone(settings)

        case .getRadialMenu:
            return .radialMenu(radialMenuState())

        case .saveRadialMenu(let settings):
            return saveRadialMenu(settings)

        case .runRadialItem(let id):
            return runRadialItem(id)

        case .getAppVolumes:
            return .appVolumes(appVolumeState())

        case .setAppVolume(let bundleID, let app):
            return saveAppVolume(app, for: bundleID)

        case .getQuickActions:
            return .quickActions(quickActionsState())

        case .saveQuickActions(let settings):
            return saveQuickActions(settings)

        case .performQuickAction(let action):
            performQuickAction(action)
            return .ok

        case .dismissQuickNotice:
            quickActions.dismissMessage()
            return .ok

        case .confirmEmptyTrash(let question):
            guard quickActions.confirm(question) else {
                return .failed(message: Loc.string("The question about the Trash is no longer open, so nothing was emptied.", comment: "Error when the button that empties the Trash was pressed after the question had been closed. Use macOS's name for the Trash."))
            }
            return .ok

        case .cancelEmptyTrash(let question):
            quickActions.cancel(question)
            return .ok

        case .listKeyboardLayouts:
            return .keyboardLayouts(layoutSwitcher.layouts())

        case .getLayoutSettings:
            return .layoutSettings(layoutState())

        case .saveLayoutSettings(let settings):
            return saveLayoutSettings(settings)

        case .getMenuShortcutsSettings:
            return .menuShortcutsSettings(menuShortcutsState())

        case .saveMenuShortcutsSettings(let settings):
            return saveMenuShortcutsSettings(settings)

        case .runRule(let name):
            if recordingMacro.value { return .failed(message: Self.recordingMessage) }
            // Outside the app a switched-off rule does not hide a switched-on one of the same name.
            let named = ruleFile.rules.filter { $0.name == name }
            guard let rule = (transport == .ui ? nil : named.first(where: \.enabled)) ?? named.first else {
                return .failed(message: "No rule named “\(name)”")
            }
            // Off means off outside the app (ADR-0056).
            guard transport == .ui || rule.enabled else {
                return .denied(reason: Loc.format("Rule “%@” is switched off.", name, comment: "Error when a rule that is switched off was asked to run by name from outside the app (a link, a script, the command line, an AI agent). %@ is the rule's name."))
            }
            guard !rule.trigger.isContinuous else {
                return .failed(message: Loc.format("Rule “%@” follows a finger on the trackpad and cannot be run by name.", name, comment: "Error when a rule with an edge slide was asked to run by name (a link, a script). %@ is the rule's name."))
            }
            guard rule.isWellFormed else {
                return .failed(message: DraftProblem.levelNeedsContinuousTrigger.message)
            }
            guard transport.mayRun(rule) else {
                return .denied(reason: transport == .url
                    ? "Rule “\(name)” is not allowed to run from links"
                    : "\(transport.rawValue) may not run rule “\(name)”: it runs code")
            }
            // Permission first; then, while paused or asleep, a rule that would press keys, change variables or only switch the
            // layout does nothing and does not say ok.
            if gate.value.allows(rule, fingerprint: rule.fingerprint), paused.value || asleep.value,
               rule.actions.contains(where: { $0.isKeySequence || $0.changesVariable || $0.isQuickAction })
                || !rule.actions.isEmpty && rule.actions.allSatisfy(\.isLayoutSwitch) {
                return .failed(message: Self.pausedMessage)
            }
            guard runIfApproved(rule, fingerprint: rule.fingerprint) else {
                return .denied(reason: Loc.format("Rule “%@” waits for your approval in the Rules window.", name, comment: "Error when a rule that waits for approval was asked to run. %@ is the rule's name."))
            }
            return .ok

        case .runActions(let actions):
            if recordingMacro.value { return .failed(message: Self.recordingMessage) }
            // A macro plays only as a saved rule that was approved: the one door is `runIfApproved` (ADR-0061).
            guard !actions.contains(where: \.isMacro) else {
                return .failed(message: Loc.string("A macro plays only from a saved rule.", comment: "Error when a script or the command line asks to play a macro that is not part of a saved rule."))
            }
            guard actions.allSatisfy(\.canBeStored) else {
                return .failed(message: Self.cannotBeStoredMessage(actions))
            }
            if paused.value || asleep.value, actions.contains(where: { $0.isKeySequence || $0.changesVariable || $0.isLayoutSwitch || $0.isQuickAction }) {
                return .failed(message: Self.pausedMessage)
            }
            runActions(actions)
            return .ok

        case .upsertRule(let rule, let basedOn):
            return upsertRule(rule, basedOn: basedOn, from: transport)

        case .importRules(let rules):
            return importRules(rules)

        case .deleteRule(let id):
            // Ids are unique once read (`Rule.withUniqueIDs`): this is the one rule the window showed.
            let before = ruleFile.rules
            let removed = before.filter { $0.id == id }
            ruleFile.rules.removeAll { $0.id == id }
            guard saveRules() else {
                rollBack(to: before)
                return .failed(message: Loc.string("Could not save the rules file, so nothing was deleted.", comment: "Error when deleting a rule."))
            }
            revokeUnlessStillUsed(removed.map(\.fingerprint))
            publishRules()
            return .ok

        case .listWaitingRules:
            return .waitingRules(gate.value.waitingEntries(in: ruleFile.rules))

        case .approveRules(let fingerprints):
            return approveRules(fingerprints)

        case .setRuleEnabled(let id, let enabled):
            guard let i = ruleFile.rules.firstIndex(where: { $0.id == id }) else {
                return .failed(message: Loc.string("No such rule", comment: "Error: the rule to switch on or off is no longer in the rules file."))
            }
            // Never an approval: on or off, the rule does the same thing (ADR-0034).
            let before = ruleFile.rules
            ruleFile.rules[i].enabled = enabled
            guard saveRules() else {
                rollBack(to: before)
                return .failed(message: Loc.string("Could not save the rules file, so the rule was not changed.", comment: "Error when switching a rule on or off."))
            }
            publishRules()
            return .ok

        case .setModuleEnabled(let moduleID, let enabled):
            guard let module = modules.first(where: { $0.id == moduleID }) else {
                return .failed(message: Loc.format("No module “%@”", moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
            }
            var settings = moduleSettings[moduleID] ?? ModuleSettings()
            settings.enabled = enabled
            let saved = store.save(settings, id: moduleID)
            // Switching off is obeyed even so, for this session: the user wants the module to stop. Switching on is not.
            guard saved || !enabled else {
                return .failed(message: Loc.string("Could not save the module's settings, so nothing was changed.", comment: "Error when switching a module on or off and its settings file cannot be written."))
            }
            if saved { offForSession.remove(moduleID) } else { offForSession.insert(moduleID) }
            moduleSettings[moduleID] = settings
            if enabled && !module.isRunning {
                startModule(module)
                module.rulesDidChange(index.value, settings: self.settings)
            } else if !enabled && module.isRunning {
                stopModule(module)
            }
            forgetHoldIfSwitchedOff()
            updateTouchVisualizer()
            cancelTriggerRecordingIfNothingListens()
            endShapeRecordingIfNothingListens()
            updateActionHandlers()
            updateInputWatch()
            updateLayoutWatch()
            refreshStatus()
            guard saved else {
                return .failed(message: Loc.string("The module is switched off now, but the choice could not be saved: it will be on again after Dexterity is restarted.", comment: "Error when a module is switched off and its settings file cannot be written."))
            }
            return .ok

        case .updateGestureSettings(let gestures):
            var changed = settings
            changed.gestures = gestures
            guard store.save(changed) else { return .failed(message: Self.settingsNotSavedMessage) }
            settings = changed
            rebuildIndex()
            return .ok

        case .setPaused(let value):
            // Resuming when nothing is paused changes nothing (no clear of the variables, no new flags).
            if !value, !userPaused { return .ok }
            userPaused = value
            if value { endMacroRecording(.paused) }
            if value { macros.stop(.paused) }
            if value { endCleaning(.pause) }
            if value { layoutsModule?.hold() }
            // Pause ends a recording of a shape (ADR-0046).
            if value { endShapeRecording() }
            // The user's Pause, and only it (ADR-0053 point 8), turns every variable off, going in and coming out. Going in: the flag
            // first, then the clear, and `runActions` looks at the flag under the store's lock, so a rule decided just before cannot
            // set one afterwards. Coming out: cleared while still held, so whatever happened meanwhile (a rule run by name) is gone.
            // A step of the gesture check or a drawing being recorded hold the rules back too but keep the variables.
            if !value, variables.clear() { variablesDidChange() }
            applyPause(paused: value)
            if value, variables.clear() { variablesDidChange() }
            return .ok

        case .reloadConfig:
            reload()
            return .ok

        case .startTouchRecording(let label, let checkRun):
            guard let trackpad else { return .failed(message: "No touch module") }
            // A run's folder has a name `GestureCheckRunName` makes, or there is none (#79).
            if let checkRun, !GestureCheckRunName.isValid(checkRun) { return .failed(message: "Not a gesture check run") }
            endMacroRecording(.otherRecording)
            touchRecordingRun = checkRun
            trackpad.startRecording(label: label)
            status.recordingTouches = true
            publish()
            return .ok

        case .stopTouchRecording:
            status.recordingTouches = false
            publish()
            let run = touchRecordingRun
            touchRecordingRun = nil
            guard let recording = trackpad?.stopRecording() else {
                return .failed(message: "Nothing was recorded")
            }
            do {
                if let run {
                    // A step of the gesture check nobody touched in leaves no empty file (#79).
                    guard !recording.frames.isEmpty else { return .ok }
                    return .recordingSaved(path: try store.saveGestureCheckRecording(recording, run: run).path)
                }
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

        case .listShapes:
            return .shapes(ShapeList(library: shapes, unreadable: shapeFile.unreadable.count, unused: shapeFile.unusedCount))

        case .listKeyRemaps:
            let list = keyRemapList()
            return .keyRemaps(KeyRemapState(remaps: list.remaps, unreadable: list.unreadable.count, keyboards: keyboardChoices,
                                            moduleRunning: modules.first { $0.id == Self.keyboardModuleID }?.isRunning ?? false))

        case .refreshKeyboards:
            hidRemaps.listKeyboards { [weak self] choices in
                DispatchQueue.main.async { self?.keyboardsRead(choices) }
            }
            return .ok

        case .saveKeyRemaps(let remaps):
            return saveKeyRemaps(remaps)

        case .getHyperSuper:
            return .hyperSuper(hyperSuperState())

        case .saveHyperSuper(let settings):
            return saveHyperSuper(settings)

        case .getKeyPresses:
            return .keyPresses(keyPressState())

        case .saveKeyPresses(let settings):
            return saveKeyPresses(settings)

        case .getQuitProtection:
            return .quitProtection(quitProtectionState())

        case .saveQuitProtection(let settings):
            return saveQuitProtection(settings)

        case .getCleaningLock:
            // The window asks while it is up, so this is also its clock.
            return .cleaningLock(cleaningState())

        case .saveCleaningLock(let settings):
            return saveCleaningLock(settings)

        case .startCleaningLock:
            return startCleaningLock()

        case .endCleaningLock:
            endCleaning(.button)
            return .ok

        case .getLayers:
            return .layers(layerState())

        case .saveLayers(let settings):
            return saveLayers(settings)

        case .startShapeRecording:
            return startShapeRecording()

        case .cancelShapeRecording:
            endShapeRecording()
            return .ok

        case .saveShape(let shape):
            return saveShape(shape)

        case .deleteShape(let id):
            return deleteShape(id)

        case .setTouchVisualizer(let active):
            guard trackpad != nil else { return .failed(message: "No touch module") }
            touchVisualizerWanted = active
            updateTouchVisualizer()
            // The gesture check lives in the window: closed, it ends, whatever the window did or did not say (#79).
            if !active { endGestureCheck() }
            return .ok

        case .setGestureCheck(let arm, let holdRules):
            guard trackpad != nil else { return .failed(message: "No touch module") }
            if arm.isEmpty && !holdRules {
                endGestureCheck()
                return .ok
            }
            guard touchVisualizerWanted else { return .failed(message: "The Touch Visualizer is not open") }
            setGestureCheck(arm: Set(arm.filter { GestureKind($0) != nil }), holdRules: holdRules)
            return .ok

        case .saveGestureCheck(let run, var results):
            results.run = run
            results.environment = GestureCheckEnvironment.make(
                devices: trackpad?.devices ?? [], settings: settings.gestures,
                preferences: dependencies.systemPreferences.trackpadPreferences())
            do {
                return .gestureCheckSaved(folder: try store.saveGestureCheck(results, run: run).path)
            } catch {
                return .failed(message: error.localizedDescription)
            }
        }
    }

    /// Said when config.json could not be written: the old settings stay.
    static var settingsNotSavedMessage: String {
        Loc.string("Could not save the settings, so nothing was changed.", comment: "Error when a general setting is changed and config.json cannot be written.")
    }

    /// Said when keys or variables were asked for while Dexterity is paused or the Mac sleeps: nothing was done.
    static var pausedMessage: String {
        Loc.string("Dexterity is paused or the Mac is asleep, so nothing was done.", comment: "Error when keys were to be pressed or variables changed (by a rule run by name, a link or a script) while Pause is on or the Mac sleeps: nothing was pressed or changed.")
    }

    // MARK: - Pause and the gesture check (#79, ADR-0045)

    /// Main thread. Rules run unless the user paused or a step of the gesture check holds them back. `paused`:
    /// this call pauses (the user's Pause, or the check beginning to hold rules): a slide under way ends and a tap
    /// waiting for a second one is dropped (#55), as Pause always did. The flag first: from then on no tap begins
    /// to wait, and the drop, queued after it, takes the one that may just have begun.
    private func applyPause(paused pausing: Bool) {
        paused.set(userPaused || gestureCheckHoldsRules || recordingShape || cleaningHoldsRules || recordingMacroNumber != nil)
        if pausing {
            quickActions.closeQuestion()
            macros.stop(.paused)
            closeSnippetMenu()
            closeMenuShortcuts()
            slider.endAll()
            trackpad?.dropWaitingTaps()
            keyboard?.endKeys()
        }
        refreshStatus()
    }

    /// Main thread. A step of the gesture check: what the visualizer's check arms on top of the rules, and
    /// whether rules are held back. Only the visualizer's check sees `arm` (`TouchSourceModule.setCheckTriggers`).
    private func setGestureCheck(arm: Set<Trigger>, holdRules: Bool) {
        if arm != gestureCheckArm {
            gestureCheckArm = arm
            trackpad?.setCheckTriggers(arm)
        }
        if holdRules || !arm.isEmpty { endMacroRecording(.gestureCheck) }
        guard holdRules != gestureCheckHoldsRules else { return }
        let pausing = holdRules && !userPaused
        gestureCheckHoldsRules = holdRules
        applyPause(paused: pausing)
    }

    /// Main thread. The gesture check is over (ended, the window closed, Quit): nothing armed for it, and rules
    /// run again unless the user paused.
    private func endGestureCheck() {
        setGestureCheck(arm: [], holdRules: false)
    }

    // MARK: - The cleaning lock (#112, ADR-0060)

    private func cleaningSettings() -> CleaningLockSettings {
        CleaningLockSettings(settings: moduleSettings[Self.keyboardModuleID] ?? ModuleSettings())
    }

    private func cleaningState() -> CleaningLockState {
        CleaningLockState(settings: cleaningSettings(),
                          moduleRunning: modules.first { $0.id == Self.keyboardModuleID }?.isRunning ?? false,
                          running: cleaning.progress())
    }

    /// Writes the option. It is read at each start of a lock, so nothing is restarted; a lock under way with other settings ends.
    private func saveCleaningLock(_ asked: CleaningLockSettings) -> CommandResult {
        let requested = asked.normalized
        let id = Self.keyboardModuleID
        let url = store.modulesDirectory.appendingPathComponent("\(id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard settings file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving key remaps."))
        }
        var settings = moduleSettings[id] ?? ModuleSettings()
        let changed = cleaningSettings() != requested
        requested.write(into: &settings)
        guard CleaningLockSettings(settings: settings) == requested, store.save(settings, id: id) else {
            return .failed(message: Loc.string("Could not save the cleaning lock settings.", comment: "Error when saving the settings of the lock for cleaning the keyboard."))
        }
        moduleSettings[id] = settings
        if changed { endCleaning(.settingsChanged) }
        keyRemapsRevision += 1
        refreshStatus()
        return .ok
    }

    /// The order matters: every refusal first, then the windows, then everything under way ends, and only then does the lock take
    /// hold. Main thread.
    private func startCleaningLock() -> CommandResult {
        if cleaning.isLocked { return .ok }
        // One that just ended and was not tidied up yet.
        finishCleaning()
        guard started, !quitting.value else { return .failed(message: Self.pausedMessage) }
        if userPaused || asleep.value { return refuseCleaning(Self.pausedMessage) }
        if dependencies.secureInputIsOn() {
            return refuseCleaning(Loc.string("A password field has the keyboard, so nothing was locked.", comment: "Error when the lock for cleaning the keyboard cannot start because a password field (Secure Input) is active."))
        }
        guard let keyboard, keyboard.isRunning, keyboard.tapActive, dependencies.isAccessibilityTrusted() else {
            return refuseCleaning(Loc.string("The keyboard module is not running, so nothing was locked.", comment: "Error when the lock for cleaning the keyboard cannot start because the keyboard module is off or lacks a permission."))
        }
        let settings = cleaningSettings()
        endMacroRecording(.cleaning)
        finishTriggerRecording(.cancelled)
        endShapeRecording()
        // Input thread. The pointer's tap may fail before the lock takes hold, when there is nothing to end yet.
        let pointerFailed = Atomic(false)
        if settings.locksPointer {
            let tap = cleaningPointer, lock = cleaning
            let made = inputThread.performSync { () -> Bool in
                tap.onEvent = { [weak lock] event in lock?.swallows(event) ?? false }
                tap.onDisabled = { [weak lock] in
                    pointerFailed.set(true)
                    lock?.tapFailed()
                }
                return tap.start(on: CFRunLoopGetCurrent())
            }
            guard made else {
                return refuseCleaning(Loc.string("The trackpad and mouse could not be locked, so nothing was locked.", comment: "Error when the lock for cleaning cannot start because the trackpad and mouse cannot be locked."))
            }
        }
        // The windows first, so nobody is locked out before seeing why.
        guard onCleaningScreen?(.open(CleaningScreenInfo(screen: settings.screen, locksPointer: settings.locksPointer,
                                                            duration: settings.duration))) == true else {
            removeCleaningTaps()
            _ = onCleaningScreen?(.closed)
            return refuseCleaning(Loc.string("The cleaning window could not be shown, so nothing was locked.", comment: "Error when the lock for cleaning the keyboard cannot start because its window cannot be shown."))
        }
        cleaningHoldsRules = true
        macros.stop(.cleaning)
        // Ends the snippets panel, slides and the app switcher, waiting taps and drawings, the keys the engine holds, sequences,
        // the protection and a snippet insertion.
        applyPause(paused: true)
        let lock = cleaning
        guard keyboard.beginCleaning(lock, begin: {
            lock.begin(duration: settings.duration, locksPointer: settings.locksPointer)
            if pointerFailed.value { lock.tapFailed() }
        }) else {
            finishCleaning()
            return refuseCleaning(Loc.string("The keyboard module is not running, so nothing was locked.", comment: "Error when the lock for cleaning the keyboard cannot start because the keyboard module is off or lacks a permission."))
        }
        return .ok
    }

    private func refuseCleaning(_ message: String) -> CommandResult {
        onShowHUD?(message)
        return .failed(message: message)
    }

    /// Every end from main comes here. Safe to call at any time.
    private func endCleaning(_ reason: CleaningEnd) {
        cleaning.end(reason)
        finishCleaning()
    }

    /// The lock is over: the rules run again (unless the user paused), its tap and windows go. Once per lock.
    private func finishCleaning() {
        guard cleaningHoldsRules, !cleaning.isLocked else { return }
        cleaningHoldsRules = false
        removeCleaningTaps()
        applyPause(paused: false)
        // Fingers that rest on the trackpad from wiping it must not become a gesture now.
        trackpad?.dropWaitingTaps()
        _ = onCleaningScreen?(.closed)
    }

    private func removeCleaningTaps() {
        let tap = cleaningPointer
        inputThread.perform { tap.stop() }
        keyboard?.retireCleaning()
    }

    // MARK: - Recording a macro (#114, ADR-0061 part 2, points 1 to 3)

    private static var recordingMessage: String {
        Loc.string("A macro is being recorded, so nothing was run.", comment: "Error when a script, a link or the app asks to run a rule while Dexterity is recording a macro.")
    }

    /// The commands that write a file or change what runs.
    private static func isSave(_ command: Command) -> Bool {
        switch command {
        case .upsertRule, .importRules, .deleteRule, .setRuleEnabled, .setModuleEnabled, .updateGestureSettings, .reloadConfig,
             .deleteUnreadableRule, .approveRules, .saveShape, .deleteShape, .saveKeyRemaps, .saveHyperSuper, .saveKeyPresses,
             .saveLayers, .saveQuitProtection, .saveLayoutSettings, .saveMenuShortcutsSettings, .saveCleaningLock, .saveKeepAwake, .saveMacLoad, .saveQuickActions, .saveSnippet, .deleteSnippet,
             .setSnippetEnabled, .approveSnippets, .importSnippets:
            return true
        default:
            return false
        }
    }

    private func makeMacroRecording() -> MacroRecordingController {
        let frontApp = self.frontApp, excluded = excludedApps, ownUI = self.ownUI
        let dependencies = self.dependencies
        let recording = MacroRecordingController(environment: MacroRecordingController.Environment(
            now: dependencies.monotonicNow, secureInputIsOn: dependencies.secureInputIsOn,
            isAccessibilityTrusted: dependencies.isAccessibilityTrusted, frontApp: { frontApp.bundleID.value },
            ownBundleID: ownBundleID, excludedApps: { excluded.value }, ownUI: { ownUI.value },
            windowOrigin: { dependencies.macroSystem.windowOrigin(bundleID: $0) },
            watchInterval: dependencies.recordingWatchInterval))
        recording.onEnded = { [weak self] number, reason in self?.macroRecordingEnded(number, reason) }
        return recording
    }

    /// Every refusal first, then the tap for clicks, then the sign, and only then is anything taken down. Main thread.
    private func startMacroRecording(origin: MacroOrigin, room: Int) -> CommandResult {
        // Starting again restarts cleanly: the one before is forgotten.
        endMacroRecording(.dismissed)
        macroToDeliver = nil
        func refuse(_ message: String) -> CommandResult { .failed(message: message) }
        guard started, !quitting.value, !userPaused, !asleep.value, !gestureCheckHoldsRules, !cleaning.isLocked else {
            return refuse(Self.pausedMessage)
        }
        if dependencies.secureInputIsOn() {
            return refuse(Loc.string("A password field has the keyboard, so nothing was recorded.", comment: "Error when recording a macro cannot start because a password field (Secure Input) is active."))
        }
        let notRunning = Loc.string("The keyboard module is not running, so nothing was recorded.", comment: "Error when recording a macro cannot start because the keyboard module is off or lacks a permission.")
        guard let keyboard, keyboard.isRunning, keyboard.tapActive, dependencies.isAccessibilityTrusted() else {
            return refuse(notRunning)
        }
        guard room >= 1 else {
            return refuse(Loc.string("The macro is full, so nothing was recorded.", comment: "Error when recording a macro cannot start because the macro already has 200 steps."))
        }
        guard !slider.isBusy else {
            return refuse(Loc.string("Another gesture is under way, so nothing was recorded.", comment: "Error when recording a macro cannot start because a slide is still changing a level or switching windows."))
        }
        finishTriggerRecording(.cancelled)
        endShapeRecording()
        closeSnippetMenu()
        macros.stop(.recording)
        let deaf = Loc.string("Clicks could not be listened to, so nothing was recorded.", comment: "Error when recording a macro cannot start because Dexterity cannot hear the mouse clicks.")
        let tap = macroPointer, recorder = macroRecording
        let number = recorder.nextNumber
        // macOS disabled the tap before the recording began: it would be deaf to clicks.
        let lost = Atomic(false)
        let made = inputThread.performSync { () -> Bool in
            self.macroPointerNumber = number
            tap.onEvent = { [weak recorder] type, event in recorder?.pointer(type, event) }
            tap.onMediaKey = { [weak recorder] isRepeat in recorder?.mediaKey(isRepeat: isRepeat) }
            tap.onDisabled = { [weak recorder] in
                lost.set(true)
                recorder?.end(.tapFailed)
            }
            return tap.start(on: CFRunLoopGetCurrent())
        }
        guard made else {
            removeMacroPointer()
            return refuse(deaf)
        }
        // No sign, no recording.
        guard let sign = onMacroSign?(.open(number: number)) else {
            removeMacroPointer()
            _ = onMacroSign?(.closed)
            return refuse(Loc.string("The recording sign could not be shown, so nothing was recorded.", comment: "Error when recording a macro cannot start because the small window that says it records cannot be shown."))
        }
        recordingMacroNumber = number
        recordingMacro.set(true)
        // Ends the snippets panel, slides and the app switcher, waiting taps and drawings, the keys the engine holds,
        // sequences, the protection and a snippet insertion.
        applyPause(paused: true)
        recorder.begin(origin: origin, room: room, sign: sign)
        guard keyboard.beginRecording(recorder) else {
            endMacroRecording(.dismissed)
            return refuse(notRunning)
        }
        guard !lost.value else {
            endMacroRecording(.dismissed)
            return refuse(deaf)
        }
        return .macroRecordingStarted(number: number)
    }

    /// Every end from main comes here. Safe to call at any time, also when none is under way.
    private func endMacroRecording(_ reason: MacroRecordingEnd) {
        guard let number = recordingMacroNumber else { return }
        macroRecording.end(reason)
        finishMacroRecording(number, reason)
    }

    /// From any thread, once for each recording, whoever ended it. The tap for clicks goes at once, from the input thread:
    /// not even a main thread that hangs keeps it (the key tap asks the recording itself, which says no from now on).
    private func macroRecordingEnded(_ number: Int, _ reason: MacroRecordingEnd) {
        inputThread.perform { [weak self] in
            // Another recording may have begun before this ran: its tap is not this one's to take.
            guard let self, self.macroPointerNumber == number else { return }
            self.macroPointer.stop()
        }
        DispatchQueue.main.async { [weak self] in self?.finishMacroRecording(number, reason) }
    }

    /// Main thread, once per recording: the rules run again (unless the user paused), the taps and the sign go, and what
    /// was recorded is handed over, or forgotten.
    private func finishMacroRecording(_ number: Int, _ reason: MacroRecordingEnd) {
        guard recordingMacroNumber == number else { return }
        recordingMacroNumber = nil
        recordingMacro.set(false)
        removeMacroPointer()
        keyboard?.endRecording()
        _ = onMacroSign?(.closed)
        applyPause(paused: false)
        // Fingers that rest on the trackpad must not become a gesture now.
        trackpad?.dropWaitingTaps()
        guard reason != .dismissed, reason != .quit else { return macroRecording.forget(number) }
        macroToDeliver = number
        macroRecording.take(number) { [weak self] recording in
            guard let self, self.macroToDeliver == number else { return }
            self.macroToDeliver = nil
            self.onMacroRecording?(MacroRecordingFinished(number: number, recording: recording))
        }
    }

    private func removeMacroPointer() {
        let tap = macroPointer
        inputThread.performSync {
            tap.stop()
            tap.onEvent = nil
            tap.onMediaKey = nil
            tap.onDisabled = nil
        }
    }

    // MARK: - Macros (#114, ADR-0061 part 2)

    private func makeMacroRunner() -> MacroRunner {
        var environment = MacroRunner.Environment(now: dependencies.monotonicNow, frontApp: { nil }, blocked: { .quit })
        environment.frontApp = { [weak self] in self?.frontApp.bundleID.value }
        environment.blocked = { [weak self] in
            guard let self else { return .quit }
            return self.macroBlocker()
        }
        return MacroRunner(system: dependencies.macroSystem, environment: environment, timing: dependencies.macroTiming)
    }

    /// Why nothing of a macro may be posted now. Any thread: snapshots only. When in doubt, a reason.
    private func macroBlocker() -> MacroStop? {
        if quitting.value { return .quit }
        if cleaning.isLocked { return .cleaning }
        if asleep.value { return .asleep }
        if triggerRecording.state != .idle || recordingMacro.value { return .recording }
        if paused.value { return .paused }
        if keyTapStopping.value { return .keyboardStopped }
        if dependencies.secureInputIsOn() { return .secureInput }
        if !dependencies.isAccessibilityTrusted() { return .noPermission }
        if snippetMenuOpen.value || ownUI.value.menusOpen > 0 { return .ownWindow }
        if let front = frontApp.bundleID.value {
            if front == ownBundleID { return .ownWindow }
            if excludedApps.value.contains(front) { return .otherApp }
        }
        return nil
    }

    /// Main thread, from the actions queue that waits.
    private func startMacro(_ macro: Macro, rest: [Action], ticket: MacroTicket) {
        guard started, !quitting.value else { return }
        if let reason = macroBlocker() { return macroStopped(reason) }
        guard let keyboard, keyboard.isRunning, keyboard.tapActive else { return macroStopped(.keyboardStopped) }
        guard !slider.isBusy else { return macroStopped(.slide) }
        closeMenuShortcuts()
        switch macros.begin(macro, ticket: ticket) {
        case .busy:
            status.lastEvent = Loc.string("A macro is already playing, so nothing was started.", comment: "Menu status line: a rule wanted to play a macro while another one was still playing.")
            publish()
        case .refused(let reason):
            macroStopped(reason)
        case .run(let run):
            guard keyboard.beginMacro() else { return macros.stop(.snippet) }
            let began = macros.ticket()
            macros.play(run) { [weak self] in
                DispatchQueue.main.async { self?.macroFinished(rest: rest, began: began) }
            }
        }
    }

    /// Main thread. It got to its end: the rest of the rule's actions run.
    private func macroFinished(rest: [Action], began: MacroTicket) {
        endMacroWatch()
        guard started, !quitting.value, !rest.isEmpty else { return }
        // Something that would have stopped it came right after its last step: the rest is dropped too.
        if let reason = macroBlocker() { return macroStopped(reason) }
        let now = macros.ticket()
        guard now.stops == began.stops, now.presses == began.presses else { return }
        executor.run(rest, ticket: now)
    }

    /// Main thread. Why, never what was typed or where.
    private func macroStopped(_ reason: MacroStop) {
        endMacroWatch()
        if let message = reason.message { onShowHUD?(message) }
    }

    private func endMacroWatch() {
        // What was typed before the macro counts no more: it moved the cursor or changed the text.
        ruleRuns.increment()
        if !macros.isPlaying { keyboard?.endMacro() }
    }

    // MARK: - Crash reports (#10, ADR-0015)

    /// Looks for a crash log of an earlier run that was not offered yet. On the first launch with this
    /// feature (no mark in config.json) the mark is set to now and nothing is looked for: crashes from
    /// before are never brought up.
    private func startCrashReportScan() {
        guard let source = dependencies.crashLogs else { return }
        guard let shownUntil = settings.crashReportsShownUntil else {
            var changed = settings
            changed.crashReportsShownUntil = Timestamp(dependencies.now())
            if store.save(changed) { settings = changed }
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
    /// False if the mark could not be saved: it is then as it was, and the reminder is hidden for this run only.
    private func markCrashReportShown(_ requested: Date) -> Bool {
        var saved = true
        // A date in the future would hide every crash until then.
        let date = min(requested, dependencies.now())
        let current = settings.crashReportsShownUntil?.date ?? .distantPast
        if date > current {
            var changed = settings
            changed.crashReportsShownUntil = Timestamp(date)
            saved = store.save(changed)
            if saved { settings = changed }
        }
        if let crash = pendingCrash, crash.crash.date <= max(date, current) {
            pendingCrash = nil
            status.crashReportPending = false
            publish()
        }
        return saved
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
        endMacroRecording(.otherRecording)
        macros.stop(.recording)
        finishTriggerRecording(.cancelled)
        endShapeRecording()
        closeSnippetMenu()
        closeMenuShortcuts()
        if cleaning.isLocked { return .failed(message: Self.pausedMessage) }
        // The report's callback may itself have started a recording. That one stands: beginning
        // another here would drop it without a report.
        if case .recording = triggerRecording.state { return .ok }
        guard trackpad?.isRunning == true || keyboard?.isRunning == true else {
            return .failed(message: Loc.string("Neither the trackpad nor the keyboard module is running", comment: "Error when recording a trigger: both modules that can record are off or lack permissions. See the tiles of the Overview."))
        }
        let id = triggerRecording.begin()
        trackpad?.setTriggerRecording(true)
        keyboard?.endProtection()
        keyboard?.endMouseKeys()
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
        // Clicks are never recorded (#56): the user clicks to get around the Rules window while it records.
        // A click fires nothing meanwhile.
        if trigger.isClick {
            if case .idle = triggerRecording.state { return nil }
            return false
        }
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

    /// The one value every lookup of a rule takes (ADR-0053 point 4): the app in front and the variables, read once. Any thread.
    private func ruleContext() -> RuleContext {
        RuleContext(frontBundleID: frontApp.bundleID.value, variables: variables.snapshot())
    }

    /// Called by modules on the input thread. Must be fast: reads snapshots, queues actions, returns.
    /// A zoned tap falls back to less specific rules inside `RuleIndex.match`, so one tap fires at most
    /// one rule and an unmatched tap is reported once, with the zone it landed in.
    private func fire(_ trigger: Trigger, reportUnmatched: Bool) -> Bool {
        fire(trigger, reportUnmatched: reportUnmatched, explain: false).accepted
    }

    /// `fire`, with what came of it (#54). `explain`: work out why no rule matched (the touch visualizer is
    /// open); otherwise that case is `.unexplained` and costs nothing more than before.
    private func fire(_ trigger: Trigger, reportUnmatched: Bool, explain: Bool) -> Fired {
        // A key typed while Dexterity holds Command for the app switcher cancels the switch and goes no further: it
        // already carries Command, and the open switcher acts on some keys itself (#90, ADR-0044). Before anything else
        // looks at it, and nothing about it is kept.
        if case .keyboardShortcut = trigger, slider.swallowTypedKey() {
            return Fired(accepted: true, outcome: .unexplained)
        }
        // Escape while a window switch is open cancels it and goes no further (ADR-0044). Only whether the key is
        // Escape is looked at, and only to cancel: no key is stored, logged or shown (ADR-0015).
        if case .keyboardShortcut(let combo) = trigger, combo == Self.escape, slider.cancelWindowSwitchOnEscape() {
            return Fired(accepted: true, outcome: .unexplained)
        }
        if let recorded = recordIfRecording(trigger) { return Fired(accepted: recorded, outcome: .recordedAsTrigger) }
        if paused.value { return Fired(accepted: false, outcome: .paused) }
        // A hold fires when its timer runs out, not at something the user did (#57, ADR-0043): never while the Mac,
        // its screens or the session sleep. The module drops resting fingers then too; this covers a timer that
        // ran out between the flag and the drop.
        if trigger.isHold, asleep.value { return Fired(accepted: false, outcome: .unexplained) }
        let index = self.index.value
        let context = ruleContext()
        let match = index.match(trigger, in: context)
        // Keys typed while the snippets panel is open are the panel's (ADR-0054 point 9): only the shortcut of "Show
        // snippets" itself is taken, which closes it.
        if let match, trigger.sourceModuleID == "keyboard", snippetMenuOpen.value, !match.actions.contains(.showSnippets) {
            return Fired(accepted: false, outcome: .unexplained)
        }
        guard let rule = match else {
            // A key press that matches no rule is never shown, whatever the module asked (ADR-0015).
            if reportUnmatched, trigger.sourceModuleID != "keyboard" {
                DispatchQueue.main.async { [weak self] in
                    self?.status.lastEvent = trigger.title
                    self?.publish()
                }
            }
            return Fired(accepted: false, outcome: explain ? index.unmatched(trigger, in: context) : .unexplained)
        }
        // The index holds no waiting rule; checked again in case an approval was withdrawn meanwhile. A
        // waiting rule is as if it did not exist: its key press goes on to the app.
        // The fingerprint comes from the index, worked out on main: no hashing here (ADR-0006).
        guard runIfApproved(rule, fingerprint: index.fingerprint(of: rule)) else {
            return Fired(accepted: false, outcome: .waitsForApproval(rule: rule.name))
        }
        playRuleHaptic(for: trigger)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status.lastEvent = Self.eventText(trigger, rule)
            self.publish()
            if self.settings.showHUD { self.onRuleFired?(rule) }
        }
        return Fired(accepted: true, outcome: .ran(rule: rule.name))
    }

    /// Why actions that came from outside cannot be saved or run (`Action.canBeStored`).
    private static func cannotBeStoredMessage(_ actions: [Action]) -> String {
        if actions.contains(where: { $0.isLayoutSwitch && !$0.canBeStored }) {
            return Loc.string("A keyboard layout's identifier must have 1 to 255 characters. Nothing was saved or run.", comment: "Error when a rule or a list of actions comes from a script or the command line with a Switch keyboard layout action whose layout (input source) identifier is empty or too long.")
        }
        if actions.contains(where: { $0.isMacro && !$0.canBeStored }) {
            return Loc.string("A macro needs 1 to 200 steps, pauses of at most 30 seconds, and at most 10 minutes of pauses in all. Nothing was saved or run.", comment: "Error when a rule comes from a script or the command line with a macro that is out of its limits.")
        }
        return Loc.string("A variable's name or value must have 1 to 40 characters, and Press several keys 1 to 32 keys. Nothing was saved or run.", comment: "Error when a rule or a list of actions comes from a script or the command line with a variable name or value that is empty or too long, or with the action Press several keys holding no keys or more than 32.")
    }

    /// What the menu says happened. A rule that switches layouts is not named: which layouts are used is never in the status
    /// (ADR-0055 point 9), and a rule's name may well be a layout's.
    private static func eventText(_ trigger: Trigger, _ rule: Rule) -> String {
        rule.actions.contains(where: \.isLayoutSwitch) ? trigger.title : "\(trigger.title) → \(rule.name)"
    }

    /// The user's choice of haptic feedback, as the input thread reads it (ADR-0047). Set on every rebuild of the index.
    private let hapticMode = Atomic(HapticFeedbackMode.off)

    /// A tap of the trackpad for a rule that really ran (ADR-0047): called only after `runIfApproved` said yes, for a
    /// trigger of the trackpad that is no click (a click already has its own feel). The one place rules play it.
    private func playRuleHaptic(for trigger: Trigger) {
        guard hapticMode.value.playsForRules, trigger.sourceModuleID == "trackpad", !trigger.isClick else { return }
        dependencies.haptics.play()
    }

    /// A step of a slide: another window, or a level at its end (`Slider.onStep`). Only with "rules and steps".
    private func playStepHaptic() {
        guard hapticMode.value.playsForSteps else { return }
        dependencies.haptics.play()
    }

    /// Called by the trackpad module on the input thread when a continuous gesture would begin (ADR-0036).
    /// Every check happens here, once: trigger recording, pause, excluded apps and the app filter, the
    /// approval gate (in `runIfApproved`). Nothing is checked per frame.
    /// The Escape key with no modifier.
    private static let escape = KeyCombo(key: "escape", modifiers: [])

    private func beginContinuous(_ trigger: Trigger, device: Int?) -> Bool {
        beginContinuous(trigger, device: device, explain: false).accepted
    }

    /// `beginContinuous`, with what came of it (#54); `explain` as in `fire`.
    private func beginContinuous(_ trigger: Trigger, device: Int?, explain: Bool) -> Fired {
        if let recorded = recordIfRecording(trigger) { return Fired(accepted: recorded, outcome: .recordedAsTrigger) }
        if paused.value { return Fired(accepted: false, outcome: .paused) }
        let index = self.index.value
        // The conditions are read once, here, at the start of the slide (ADR-0053 point 4).
        let context = ruleContext()
        guard let rule = index.match(trigger, in: context) else {
            return Fired(accepted: false, outcome: explain ? index.unmatched(trigger, in: context) : .unexplained)
        }
        let fingerprint = index.fingerprint(of: rule)
        guard runIfApproved(rule, fingerprint: fingerprint, slideOn: .some(device)) else {
            guard explain else { return Fired(accepted: false, outcome: .unexplained) }
            return Fired(accepted: false, outcome: gate.value.allows(rule, fingerprint: fingerprint)
                ? .slideNotStarted : .waitsForApproval(rule: rule.name))
        }
        playRuleHaptic(for: trigger)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status.lastEvent = Self.eventText(trigger, rule)
            self.publish()
        }
        var switchesWindows = false
        if case .windows? = rule.followedTarget { switchesWindows = true }
        return Fired(accepted: true, outcome: .ran(rule: rule.name), switchesWindows: switchesWindows)
    }

    /// Called by the key engine's tap callback and timer on the input thread (ADR-0048): whether a typed key may wait. Fails
    /// open: not paused, not asleep, no trigger being recorded, Dexterity not in front (its own windows are typed in), the app
    /// switcher not holding Command (`swallowsKey` keeps priority there), the keyboard module not stopping. Snapshots only.
    private func keysMayWait() -> Bool {
        if paused.value || asleep.value || keyTapStopping.value || snippetMenuOpen.value { return false }
        if triggerRecording.state != .idle { return false }
        let front = frontApp.bundleID.value
        if front == nil || front == ownBundleID { return false }
        return !appKeys.isHolding
    }

    /// Called by the protection from ⌘Q and ⌘W on the input thread (ADR-0060): the app in front, or nil where nothing may be
    /// kept back: unknown, Dexterity (its own windows), an excluded app, paused, asleep, recording a trigger, the snippets panel,
    /// the key tap stopping, the app switcher holding Command. Snapshots only.
    private func protectedApp() -> String? {
        if paused.value || asleep.value || keyTapStopping.value || quitting.value || snippetMenuOpen.value { return nil }
        if triggerRecording.state != .idle || appKeys.isHolding { return nil }
        guard let front = frontApp.bundleID.value, front != ownBundleID, !excludedApps.value.contains(front) else { return nil }
        return front
    }

    /// Called by the key engine on the input thread once for each event or timer tick (#106, ADR-0051): one snapshot of pause,
    /// sleep, recording, the rules, the app in front and the approvals. `canFire` says whether a rule would run a trigger under
    /// it; `fire` runs that same rule from the same snapshot, so a key is taken for a rule only if the rule then runs. What
    /// is left is the operating system's own lag between the focus moving and the notification reaching the snapshot.
    private func keyTriggerSession() -> KeyEngine.KeyTriggerSession {
        let blocked = paused.value || asleep.value || triggerRecording.state != .idle
        let index = self.index.value
        // The app in front and the variables, once for this event: `canFire`, `fire` and the leader hint all read this one value.
        let context = ruleContext()
        let gate = self.gate.value
        let menuOpen = snippetMenuOpen.value
        func resolved(_ trigger: Trigger) -> Rule? {
            guard !blocked, let rule = index.match(trigger, in: context),
                  !menuOpen || rule.actions.contains(.showSnippets),
                  gate.allows(rule, fingerprint: index.fingerprint(of: rule)) else { return nil }
            return rule
        }
        var session = KeyEngine.KeyTriggerSession(
            canFire: { resolved($0) != nil },
            fire: { [weak self] trigger in
                guard let self, let rule = resolved(trigger),
                      self.runIfApproved(rule, fingerprint: index.fingerprint(of: rule), gate: gate) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    // Nothing about typing reaches the status (ADR-0054): not even that an abbreviation was typed.
                    if trigger.typedParts == nil {
                        self.status.lastEvent = Self.eventText(trigger, rule)
                        self.publish()
                    }
                    if self.settings.showHUD { self.onRuleFired?(rule) }
                }
            })
        session.ruleName = { resolved($0)?.name }
        return session
    }

    /// Called by the trackpad module on the input thread as a touch begins (#132, GestureArbiter rule 16): the rules and
    /// one snapshot of the app in front and the variables, or nil when no rule of a gesture has conditions or an app
    /// filter (then every armed gesture is read, and an excluded app is refused when one fires, as ever). Decides only
    /// what is armed for the touch: `fire`, `beginContinuous` and the others ask again.
    private func touchRules() -> TouchRules? {
        touchRulesAsked.set(touchRulesAsked.value + 1)
        let index = self.index.value
        guard index.limitsGestures else { return nil }
        // The number first: a change between the two reads makes the next frame ask again.
        let generation = contextChanges.value
        return TouchRules(index: index, context: ruleContext(), paused: paused.value, changes: contextChanges,
                          generation: generation)
    }

    /// How often a touch has asked (tests: once per touch, never per frame). Written on the input thread only.
    let touchRulesAsked = Atomic(0)

    /// Called by the trackpad module on the input thread when a tap would wait for a second one (#55,
    /// GestureArbiter rule 9): only while nothing holds Dexterity back and a double-tap rule applies in the app
    /// in front, so a rule limited to one app does not slow single taps in the others. Snapshots only.
    private func mayWaitForDoubleTap(_ trigger: Trigger) -> Bool {
        if paused.value || asleep.value { return false }
        return index.value.match(trigger, in: ruleContext()) != nil
    }

    /// Called by the trackpad module on the input thread when a button goes down with fingers pressing on the
    /// trackpad (#56, ADR-0040). Decides once, now, whether the click goes on, and fails open: it is kept back
    /// only if every check says yes, otherwise it goes on and its rule (if any) fires at the up like any
    /// trigger. Kept back means: not recording a trigger, not paused or asleep, a rule matches in the app in
    /// front (excluded apps and app filters, `RuleIndex.match`), it is approved, it asks to keep the click back
    /// and may (`Rule.suppressesNormalClick`: the one-finger limit), Dexterity is not in front, and the pointer
    /// is not over one of Dexterity's own windows or menus. Then the rule runs here, at the down.
    private func clickDown(_ trigger: Trigger, windows: ClickWindows, explain: Bool) -> ClickDecision {
        if triggerRecording.state != .idle { return ClickDecision(plan: .pass, outcome: .unexplained) }  // never recorded
        if paused.value { return ClickDecision(plan: .pass, outcome: .paused) }
        if asleep.value { return ClickDecision(plan: .pass, outcome: .unexplained) }
        let index = self.index.value
        let context = ruleContext()
        let front = context.frontBundleID
        guard let rule = index.match(trigger, in: context) else {
            return ClickDecision(plan: .pass, outcome: explain ? index.unmatched(trigger, in: context) : .unexplained)
        }
        let fingerprint = index.fingerprint(of: rule)
        guard gate.value.allows(rule, fingerprint: fingerprint) else {
            return ClickDecision(plan: .pass, outcome: .waitsForApproval(rule: rule.name))
        }
        // Not with System Settings in front either: the settings read below change there, and are read again
        // only when it stops being in front (the click that leaves it arrives while it still is).
        guard rule.suppressesNormalClick, front == nil || front != ownBundleID,
              front != Self.systemSettingsBundleID,
              !ownUI.value.covers(windows),
              clicksWithoutTheButton.value.isEmpty else {
            // The click goes on; the rule fires at the up through `fire`, which checks everything again.
            return ClickDecision(plan: .passAndFireAtUp, outcome: .unexplained)
        }
        // A click kept back never gets into macOS's count of clicks, which a macro that plays watches (ADR-0061). Before the
        // rule runs: the rule's own macro is measured from after this click.
        macros.userPressed()
        guard runIfApproved(rule, fingerprint: fingerprint) else {
            return ClickDecision(plan: .pass, outcome: .waitsForApproval(rule: rule.name))
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status.lastEvent = Self.eventText(trigger, rule)
            self.publish()
            if self.settings.showHUD { self.onRuleFired?(rule) }
        }
        return ClickDecision(plan: .swallowed, outcome: .ranInsteadOfClick(rule: rule.name))
    }

    /// System Settings (and System Preferences before it).
    static let systemSettingsBundleID = "com.apple.systempreferences"

    /// Dexterity's own bundle id: a click is never kept back while Dexterity is in front (#56).
    private let ownBundleID = Bundle.main.bundleIdentifier
    /// Dexterity's own windows and open menus, published by main (`OwnUIWatching`), read by the input thread
    /// at a click's down (#56).
    let ownUI = Atomic(OwnUISnapshot())
    /// The macOS settings on that make button-downs from touches alone (`SystemGestureMap.clicksWithoutTheButton`):
    /// while any is, no click is kept back (ADR-0040). Set on main with each status refresh, read at a down.
    let clicksWithoutTheButton = Atomic<[ButtonlessClickSetting]>([])

    // MARK: - Own shapes (ADR-0046)

    /// Main thread. The known shapes follow `shapeFile`; every module that has a use for them is told when they change.
    /// The same shapes change nothing.
    private func rebuildShapes() {
        let library = ShapeLibrary(own: shapeFile.shapes)
        let libraryChanged = library != shapes
        // The editor shows how many shapes cannot be read and how many are not used: a change to those alone moves the
        // revision too, though no module has anything new to learn.
        let countsChanged = shapeFile.unreadable != shapesUnreadableSeen || shapeFile.unusedCount != shapesUnusedSeen
        guard libraryChanged || countsChanged else { return }
        shapesUnreadableSeen = shapeFile.unreadable
        shapesUnusedSeen = shapeFile.unusedCount
        shapesRevision += 1
        guard libraryChanged else { return }
        shapes = library
        for module in modules { module.shapesDidChange(library) }
    }

    /// Main thread. Recording a drawing: nothing runs meanwhile, every click goes on, and the trackpad module reports each
    /// drawing. Only while the sheet that asked for it is open.
    private func startShapeRecording() -> CommandResult {
        // Starting again restarts cleanly.
        endShapeRecording()
        finishTriggerRecording(.cancelled)
        if cleaning.isLocked { return .failed(message: Self.pausedMessage) }
        guard let trackpad, trackpad.isRunning else {
            return .failed(message: Loc.string("The trackpad module is not running", comment: "Error when recording a drawing for a new shape: the module that reads the trackpad is off or lacks a permission. See the tiles of the Overview."))
        }
        endMacroRecording(.otherRecording)
        macros.stop(.recording)
        recordingShape = true
        recordingNumber += 1
        trackpad.setShapeRecording(recordingNumber)
        // The flag first: from then on no tap begins to wait, and the drop queued after it takes the one that may have.
        applyPause(paused: true)
        return .ok
    }

    /// Main thread. Every way the recording ends comes here: cancel, a saved shape, Pause, sleep, Quit, a module that
    /// stopped, a new trigger recording. The rules run again (unless the user paused) and the end is reported once.
    private func endShapeRecording() {
        guard recordingShape else { return }
        recordingShape = false
        trackpad?.setShapeRecording(nil)
        shapeLiveFeed.clear()
        applyPause(paused: false)
        onShapeRecording?(.ended)
    }

    private func endShapeRecordingIfNothingListens() {
        if recordingShape, trackpad?.isRunning != true { endShapeRecording() }
    }

    /// Main thread. A drawing, or a touch that was none, from the input thread: only while recording goes on.
    private func shapeWasRecorded(_ result: ShapeCaptureResult, number: Int) {
        guard recordingShape, number == recordingNumber else { return }
        switch result {
        case .drawn(let points): onShapeRecording?(.drawn(points))
        case .rejected(let miss): onShapeRecording?(.rejected(miss))
        }
    }

    /// Main thread. The drawing so far (or its end), only for the recording that is on.
    private func shapeLiveArrived(_ value: ShapeLiveFeed.Value) {
        guard recordingShape, value.number == recordingNumber else { return }
        onShapeRecording?(.live(value.live))
    }

    /// Main thread. The file was changed on disk and not reloaded yet (the watcher waits): saving over it would undo the
    /// change, and the list the user chose from may be out of date. Reads the file and lets the user look again.
    private func shapesChangedOnDisk() -> Bool {
        guard store.hasChangedOnDisk(store.shapesURL) else { return false }
        reload()
        return true
    }

    /// Writes shapes.json and makes the shapes follow it; false, with the file as it was, if it could not be written.
    private func commitShapes(_ file: ShapeFile) -> Bool {
        guard store.save(file) else { return false }
        shapeFile = file
        rebuildShapes()
        refreshStatus()
        return true
    }

    // MARK: - Snippets (ADR-0054)

    /// Main thread. The file was changed on disk and not reloaded yet: saving over it would undo the change.
    private func snippetsChangedOnDisk() -> Bool {
        guard store.hasChangedOnDisk(store.snippetsURL) else { return false }
        reload()
        return true
    }

    private static var snippetsChangedMessage: String {
        Loc.string("The snippets file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving or deleting a snippet (a text that typing an abbreviation inserts).")
    }

    /// Writes snippets.json; false, with everything as it was, if it could not be written.
    private func writeSnippets(_ file: SnippetFile) -> Bool {
        guard store.save(file) else { return false }
        snippetFile = file
        snippetsRevision += 1
        snippetPrints.keep(only: file.snippets)
        return true
    }

    private static var snippetsNotSavedMessage: String {
        Loc.string("Could not save the snippets file, so nothing was changed. The file holds at most 10 MB.", comment: "Error when saving, deleting or importing snippets.")
    }

    private func saveSnippet(_ snippet: Snippet, basedOn: String?) -> CommandResult {
        var snippet = snippet
        snippet.name = OwnShape.clean(name: snippet.name)
        snippet.abbreviation = Abbreviation.canonical(snippet.abbreviation)
        if let problem = snippet.problem { return .failed(message: problem.message) }
        guard !snippetsChangedOnDisk() else { return .failed(message: Self.snippetsChangedMessage) }
        var file = snippetFile
        let old = file.snippets.first { $0.id == snippet.id }
        if let index = file.snippets.firstIndex(where: { $0.id == snippet.id }) {
            file.snippets[index] = snippet
        } else {
            guard file.snippets.count < SnippetLimits.maxSnippets else { return .failed(message: Self.tooManySnippetsMessage) }
            file.snippets.append(snippet)
        }
        let before = snippetFile.snippets
        let gate = self.gate.value
        guard writeSnippets(file) else { return .failed(message: Self.snippetsNotSavedMessage) }
        defer { publishRules() }
        let oldPrint = old.map { snippetPrints.of($0) }
        let fingerprint = snippetPrints.of(snippet)
        if !gate.approved.contains(fingerprint), userWrote(snippet, basedOn: basedOn, old: old, in: before, gate: gate) {
            approve([fingerprint])
        }
        if let oldPrint, oldPrint != fingerprint { revokeUnlessStillUsed([oldPrint]) }
        return .ok
    }

    /// The same rule as for a rule's save (`userWrote`): nothing that came from outside is approved by a save.
    private func userWrote(_ snippet: Snippet, basedOn: String?, old: Snippet?, in snippets: [Snippet], gate: ApprovalGate) -> Bool {
        let fingerprint = snippetPrints.of(snippet)
        guard !snippets.contains(where: { snippetPrints.of($0) == fingerprint && !gate.allows(fingerprint) }) else { return false }
        guard let basedOn else { return old == nil }
        guard let source = snippets.first(where: { snippetPrints.of($0).value == basedOn }),
              gate.allows(snippetPrints.of(source)) else { return false }
        if let old { return old.fingerprint.value == basedOn }
        return true
    }

    private static var noSuchSnippetMessage: String {
        Loc.string("No such snippet", comment: "Error: the snippet to change or delete is no longer in the snippets file.")
    }

    private static var tooManySnippetsMessage: String {
        Loc.format("Dexterity uses at most %lld snippets. Delete some first.", SnippetLimits.maxSnippets, comment: "Error when saving or importing snippets. %lld is a number (5000).")
    }

    private func deleteSnippet(_ id: String) -> CommandResult {
        guard !snippetsChangedOnDisk() else { return .failed(message: Self.snippetsChangedMessage) }
        var file = snippetFile
        let removed = file.snippets.filter { $0.id == id }
        guard !removed.isEmpty else { return .failed(message: Self.noSuchSnippetMessage) }
        file.snippets.removeAll { $0.id == id }
        guard writeSnippets(file) else { return .failed(message: Self.snippetsNotSavedMessage) }
        revokeUnlessStillUsed(removed.map { $0.fingerprint })
        publishRules()
        return .ok
    }

    private func setSnippetEnabled(_ id: String, enabled: Bool) -> CommandResult {
        guard !snippetsChangedOnDisk() else { return .failed(message: Self.snippetsChangedMessage) }
        var file = snippetFile
        guard let index = file.snippets.firstIndex(where: { $0.id == id }) else { return .failed(message: Self.noSuchSnippetMessage) }
        // Never an approval: on or off, the snippet does the same thing.
        file.snippets[index].enabled = enabled
        guard writeSnippets(file) else { return .failed(message: Self.snippetsNotSavedMessage) }
        publishRules()
        return .ok
    }

    private func approveSnippets(_ values: [String]) -> CommandResult {
        let waiting = Set(waitingSnippets(gate.value).map { snippetPrints.of($0) })
        let shown = Set(values)
        let matched = Set(shown.compactMap(RuleFingerprint.init(storedValue:))).filter(waiting.contains)
        if !matched.isEmpty {
            approve(Array(matched))
            snippetsRevision += 1
            publishRules()
        }
        let changed = shown.count - matched.count
        guard changed == 0 else {
            return .failed(message: Loc.format("%lld snippets changed after they were shown and still wait. Look at them again.", changed, comment: "After clicking Approve: some snippets in the list were changed (by another app or in the file) before the click. Plural."))
        }
        return .ok
    }

    private func importSnippets(_ imported: [Snippet]) -> CommandResult {
        guard imported.count <= SnippetLimits.maxSnippets else { return .failed(message: Self.tooManySnippetsMessage) }
        if let problem = imported.lazy.compactMap(\.problem).first { return .failed(message: problem.message) }
        guard !snippetsChangedOnDisk() else { return .failed(message: Self.snippetsChangedMessage) }
        var file = snippetFile
        var places = Dictionary(file.snippets.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var replaced: [RuleFingerprint] = []
        for snippet in imported {
            if let index = places[snippet.id] {
                replaced.append(snippetPrints.of(file.snippets[index]))
                file.snippets[index] = snippet
            } else {
                places[snippet.id] = file.snippets.count
                file.snippets.append(snippet)
            }
        }
        guard file.snippets.count <= SnippetLimits.maxSnippets else { return .failed(message: Self.tooManySnippetsMessage) }
        guard writeSnippets(file) else { return .failed(message: Self.snippetsNotSavedMessage) }
        let gate = self.gate.value
        approve(imported.map { snippetPrints.of($0) }.filter { !gate.approved.contains($0) })
        revokeUnlessStillUsed(replaced)
        publishRules()
        return .ok
    }

    private func waitingSnippets(_ gate: ApprovalGate) -> [Snippet] {
        snippetFile.used.filter { !gate.allows(snippetPrints.of($0)) }
    }

    // MARK: - The "Show snippets" panel (ADR-0054 point 9)

    /// Why a text cannot go into `front` now: nil if it can. Main thread.
    private func snippetRefusal(front: String?) -> SnippetRefusal? {
        guard let front, front != ownBundleID, !excludedApps.value.contains(front),
              !paused.value, !asleep.value, triggerRecording.state == .idle,
              keyboard?.isRunning == true, keyboard?.tapActive == true, !appKeys.isHolding else { return .notInserted }
        return dependencies.secureInputIsOn() ? .secureInput : nil
    }

    /// The snippets the panel lists in `front`: on, approved, meant for that app. Main thread.
    private func menuSnippets(front: String) -> [Snippet] {
        let gate = self.gate.value
        return snippetFile.used.filter { $0.enabled && $0.appliesToApp(front) && gate.allows(snippetPrints.of($0)) }
    }

    /// The action "Show snippets". A second one closes the panel. Main thread.
    private func showSnippetMenu() {
        if snippetMenu != nil { return closeSnippetMenu() }
        guard started, let onSnippetMenu else { return }
        // A choice still on its way is given up: there is one panel and one insertion.
        dropPickedSnippet()
        let front = frontApp.bundleID.value
        if let refusal = snippetRefusal(front: front) {
            // Paused or asleep, rules do nothing and say nothing.
            if !paused.value, !asleep.value {
                let excluded = front.map { $0 == ownBundleID || excludedApps.value.contains($0) } ?? false
                onShowHUD?((excluded ? SnippetRefusal.notHere : refusal).message)
            }
            return
        }
        guard let front else { return }
        let listed = menuSnippets(front: front)
        snippetSessions += 1
        let prints = Dictionary(listed.map { ($0.id, snippetPrints.of($0)) }, uniquingKeysWith: { first, _ in first })
        snippetMenu = (snippetSessions, front, prints)
        snippetMenuOpen.set(true)
        // One panel at a time.
        closeMenuShortcuts()
        macros.stop(.ownWindow)
        // What was typed before the panel counts no more.
        ruleRuns.increment()
        // What Hyper, a tap-hold key or a layer holds down is let go now, not at the next key: the panel takes the keyboard
        // and no modifier or mapped key may stay with it or with the app under it (ADR-0048).
        keyboard?.endKeys()
        onSnippetMenu(.open(session: snippetSessions, entries: listed.map(SnippetMenuEntry.init)))
    }

    /// Every end of the panel comes here. `cancel`: it was ended from outside or dismissed, so a snippet just picked is not
    /// inserted either. Main thread.
    private func closeSnippetMenu(cancel: Bool = true) {
        if cancel {
            snippetCancels.increment()
            dropPickedSnippet()
        }
        guard snippetMenu != nil else { return }
        snippetMenu = nil
        snippetMenuOpen.set(false)
        ruleRuns.increment()
        onSnippetMenu?(.closed)
    }

    private func dropPickedSnippet() {
        guard picked != nil else { return }
        picked = nil
        keyboard?.dropSnippet()
        if started { onShowHUD?(SnippetRefusal.notInserted.message) }
    }

    /// The user picked a snippet in the panel. The insertion begins now, and with it the user's keys are held; the text goes
    /// the way an abbreviation's does, after the panel is gone and the keyboard is back at the app. Everything is asked now,
    /// again then, and the approval once more as the text goes.
    private func insertFromMenu(_ id: String, session: Int, afterClicks: TimeInterval) -> CommandResult {
        guard picked == nil, let menu = snippetMenu, menu.session == session, let shown = menu.prints[id] else {
            return .failed(message: SnippetRefusal.notInserted.message)
        }
        let choice = PickedSnippet(session: session, id: id, shown: shown, front: menu.front, cancels: snippetCancels.value)
        let panelStays = min(max(afterClicks, 0), 2)
        var refusal = snippetRefusal(front: menu.front)
        if refusal == nil, frontApp.bundleID.value == menu.front, var snippet = insertable(choice) {
            // An input method composes what is typed, and would compose the typed text too: paste it.
            if inputMethods.composesNow() { snippet.insert = .paste }
            let gate = self.gate, counter = snippetCancels
            let allowed = { counter.value == choice.cancels && gate.value.allows(shown) }
            let keyTyped: (Bool) -> Void = { [weak self] escape in
                DispatchQueue.main.async { self?.pickedKeyTyped(escape: escape, session: session) }
            }
            if keyboard?.insertSnippet(snippet, front: menu.front, panelStays: panelStays, keyTyped: keyTyped,
                                       allowed: allowed) != true {
                refusal = .notInserted
            }
        } else if refusal == nil {
            refusal = .notInserted
        }
        if let refusal {
            closeSnippetMenu(cancel: false)
            onShowHUD?(refusal.message)
            return .failed(message: refusal.message)
        }
        picked = choice
        if panelStays > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + panelStays) { [weak self] in
                if self?.picked?.session == session { self?.leavePanel() }
            }
        } else {
            leavePanel()
        }
        return .ok
    }

    /// A key was taken after the choice. Escape takes the choice back; any other means no second click is coming, so the
    /// panel goes now.
    private func pickedKeyTyped(escape: Bool, session: Int) {
        guard picked?.session == session else { return }
        if escape {
            closeSnippetMenu()
        } else {
            leavePanel()
        }
    }

    /// Still there, on, meant for this app, approved, and doing what the panel showed. Main thread.
    private func insertable(_ choice: PickedSnippet) -> Snippet? {
        menuSnippets(front: choice.front).first { $0.id == choice.id && snippetPrints.of($0) == choice.shown }
    }

    /// The panel of the picked snippet goes; a moment later, when the keyboard is back at the app, the text may go.
    private func leavePanel() {
        guard picked?.left == false else { return }
        picked?.left = true
        closeSnippetMenu(cancel: false)
        keyboard?.snippetPanelClosed()
        let session = picked?.session
        DispatchQueue.main.asyncAfter(deadline: .now() + dependencies.snippetMenuDelay) { [weak self] in
            self?.releasePickedSnippet(session: session)
        }
    }

    private func releasePickedSnippet(session: Int?) {
        guard started, let choice = picked, choice.session == session else { return }
        picked = nil
        var refusal = snippetRefusal(front: choice.front)
        if snippetCancels.value != choice.cancels || frontApp.bundleID.value != choice.front { refusal = .notInserted }
        if refusal == nil, insertable(choice) == nil { refusal = .notInserted }
        guard let refusal else {
            keyboard?.releaseSnippet()
            return
        }
        keyboard?.dropSnippet()
        onShowHUD?(refusal.message)
    }

    // MARK: - Abbreviations (ADR-0054)

    /// Any thread: what matching and inserting needs. Snapshots only.
    private func typingEnvironment() -> TypingEnvironment {
        var environment = TypingEnvironment()
        environment.mayMatch = { [weak self] in
            guard let self, self.keysMayWait() else { return false }
            return !self.excludedApps.value.contains(self.frontApp.bundleID.value ?? "")
        }
        environment.frontApp = { [weak self] in self?.frontApp.bundleID.value }
        let activations = frontApp.activations, ruleRuns = self.ruleRuns, sources = inputSourceChanges
        environment.generation = { activations.value &+ ruleRuns.value &+ sources.value }
        environment.inputMethodIsOn = { [inputSource] in inputSource.value.composes }
        environment.translate = { [inputSource] code, flags in
            inputSource.value.layout.map { KeyboardLayout.characters(layout: $0, code: code, flags: flags) }
        }
        environment.session = { [weak self] in self?.keyTriggerSession() ?? KeyEngine.KeyTriggerSession() }
        let clipboard = self.clipboard, input = inputThread
        environment.prepare = { [weak self] snippet, wanted, done in
            DispatchQueue.main.async {
                self?.preparations += 1
                let number = self?.preparations
                // The end of the paste before came first on this queue, so the wait is known here.
                DispatchQueue.main.asyncAfter(deadline: .now() + clipboard.waitBeforePut) {
                    // Two waits can end in either order: an insertion given up meanwhile must not take the clipboard.
                    let plan = self?.preparations == number && wanted.value ? self?.prepare(snippet) : nil
                    input.perform { done(plan) }
                }
            }
        }
        environment.pasteEnded = { token, posted in
            DispatchQueue.main.async { clipboard.end(token, posted: posted) }
        }
        environment.pasteStands = { token in clipboard.stands(token) }
        environment.refused = { [weak self] refusal in
            DispatchQueue.main.async { self?.onShowHUD?(refusal.message) }
        }
        return environment
    }

    /// Main thread: the text with its variables, on the clipboard if it is pasted.
    private func prepare(_ snippet: Snippet) -> SnippetPlan? {
        guard let rendered = SnippetTemplate.render(snippet.text, date: Date(), locale: Loc.locale,
                                                    clipboard: { self.clipboard.userText() }) else {
            onShowHUD?(SnippetRefusal.tooLong.message)
            return nil
        }
        if SnippetTemplate.isTyped(rendered.text, insert: snippet.insert) {
            return SnippetPlan(how: .type(rendered.text), cursorMoves: rendered.cursorMoves)
        }
        guard let token = clipboard.put(rendered.text) else {
            onShowHUD?(SnippetRefusal.clipboardTooLarge.message)
            return nil
        }
        return SnippetPlan(how: .paste(keyCode: clipboard.pasteKeyCode(), token: token), cursorMoves: rendered.cursorMoves)
    }

    // MARK: - Keyboard layouts (#110, ADR-0055)

    /// "Previous" needs the changes of the input source: watched only while a rule that is on asks for it and the module of its
    /// trigger runs. Main thread.
    private func updateLayoutWatch() {
        let needed = index.value.rules.contains { rule in
            rule.enabled && rule.isWellFormed && rule.actions.contains(.switchLayout(target: .previous))
                && modules.contains { $0.id == rule.trigger.sourceModuleID && $0.isRunning }
        }
        layoutSwitcher.watch(needed)
    }

    /// What the module "Keyboard layouts" may use. Main thread.
    private func layoutsHost() -> LayoutsHost {
        var host = LayoutsHost()
        host.layouts = { [weak self] in self?.layoutSwitcher.layouts() ?? [] }
        host.current = { [weak self] in self?.layoutSwitcher.currentID() }
        host.select = { [weak self] id in self?.layoutSwitcher.perform(.chosen(id: id)) { _ in } }
        host.follow = { [weak self] changed in self?.layoutSwitcher.follow(changed) }
        host.frontApp = { [weak self] in self?.frontApp.bundleID.value }
        host.maySwitch = { [weak self] app in
            guard let self, !self.quitting.value, !self.paused.value, !self.asleep.value, app != self.ownBundleID,
                  !self.excludedApps.value.contains(app) else { return false }
            return !self.dependencies.secureInputIsOn()
        }
        host.mayShowLabel = { [weak self] in
            guard let self, !self.quitting.value, !self.paused.value, !self.asleep.value else { return false }
            return !self.excludedApps.value.contains(self.frontApp.bundleID.value ?? "")
        }
        host.mayAskCaret = { [weak self] in
            guard let self, self.dependencies.isAccessibilityTrusted(), !self.dependencies.secureInputIsOn(),
                  self.snippetMenu == nil else { return false }
            let front = self.frontApp.bundleID.value
            return front == nil || front != self.ownBundleID
        }
        host.label = { [weak self] state in self?.onLayoutLabel?(state) }
        return host
    }

    private func layoutState() -> LayoutSettingsState {
        let module = moduleSettings[LayoutsModule.moduleID]
        let settings = LayoutModuleSettings(settings: module ?? ModuleSettings())
        let layouts = layoutSwitcher.layouts()
        return LayoutSettingsState(settings: settings, problems: settings.problems(available: Set(layouts.map(\.id))),
                                   layouts: layouts, enabled: layoutsModule.map(isEnabled) ?? false)
    }

    /// Writes the settings into the module's own file. A running module takes them as they are: what it remembers stays.
    private func saveLayoutSettings(_ asked: LayoutModuleSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the keyboard layout settings.", comment: "Error when saving the settings of keyboard layouts per app."))
        guard let module = layoutsModule else {
            return .failed(message: Loc.format("No module “%@”", LayoutsModule.moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard layout settings file changed on disk, so nothing was saved. The settings now show the file as it is. Check it and try again.", comment: "Error when saving the settings of keyboard layouts per app."))
        }
        // Saving never switches the module on.
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard LayoutModuleSettings(settings: settings) == asked, store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.update(settings)
        return .ok
    }

    /// The action "Switch keyboard layout". Fail open (ADR-0055 point 7): nothing is switched while Dexterity is paused or the
    /// Mac sleeps, while Secure Input is on (the user is told), or while one of Dexterity's own windows is in front. Main thread.
    private func switchLayout(_ target: KeyboardLayoutTarget) {
        guard !quitting.value, !paused.value, !asleep.value else { return }
        if let front = frontApp.bundleID.value, front == ownBundleID { return }
        guard !dependencies.secureInputIsOn() else {
            onShowHUD?(Loc.string("The keyboard layout is not switched while macOS protects the keyboard (Secure Input).", comment: "Short on-screen notice: a rule wanted to switch the keyboard layout (input source), but macOS has Secure Input on, for example in a password field. Secure Input is the macOS term."))
            return
        }
        layoutSwitcher.perform(target) { [weak self] problem in self?.onShowHUD?(problem.message) }
    }

    /// Main thread. The input source is watched only while abbreviations are armed, or the protection needs to know which keys type q and w.
    private func updateInputWatch() {
        let protects = QuitProtectionSettings(settings: moduleSettings[Self.keyboardModuleID] ?? ModuleSettings()).isOn
            && modules.contains { $0.id == Self.keyboardModuleID && $0.isRunning }
        watchInputMethods(typingNeedsInputSource || protects)
        updateProtectedKeys()
    }

    private func updateProtectedKeys() {
        guard let layout = inputSource.value.layout else {
            protectedKeys.set(.ansi)
            return
        }
        protectedKeys.set(ProtectedKeys { [dependencies] in dependencies.commandCharacter(layout, $0) })
    }

    private func watchInputMethods(_ wanted: Bool) {
        guard wanted != watchesInputMethods else { return }
        watchesInputMethods = wanted
        if wanted {
            inputMethods.start { [weak self] source in
                guard let self else { return }
                self.inputSource.set(source)
                self.updateProtectedKeys()
                self.inputSourceChanges.increment()
            }
        } else {
            inputMethods.stop()
            inputSource.set(InputSource(composes: false, layout: nil))
        }
    }

    // MARK: - Menu shortcuts (#113, ADR-0057)

    /// What the module "Menu shortcuts" may use. Main thread.
    private func menuShortcutsHost() -> MenuShortcutsHost {
        var host = MenuShortcutsHost()
        host.observe = { [weak self] observer in
            self?.keyObserver = observer
            self?.keyboard?.observeKeys(observer)
        }
        host.mayShow = { [weak self] app, byHold in
            guard let self, !self.quitting.value, !self.paused.value, !self.asleep.value, self.triggerRecording.state == .idle,
                  self.snippetMenu == nil, !self.dependencies.secureInputIsOn() else { return false }
            guard let app else { return true }
            return app != self.ownBundleID && !(byHold && self.excludedApps.value.contains(app))
        }
        host.panel = { [weak self] state in self?.onMenuShortcuts?(state) }
        host.nothingToShow = { [weak self] in
            self?.onShowHUD?(Loc.string("There are no menu shortcuts to show here.", comment: "Short on-screen notice: the action Show menu shortcuts found nothing, because the app in front has no menus that can be read or is Dexterity itself."))
        }
        return host
    }

    /// The only way anything outside the module takes the panel away. Safe at any time.
    private func closeMenuShortcuts() {
        // The pictures of the Dock go at the same ends.
        dockPreviews?.close()
        menuModule?.controller.end()
    }

    /// The action "Show menu shortcuts". Main thread.
    private func showMenuShortcuts() {
        guard !quitting.value, !paused.value, !asleep.value else { return }
        guard let module = menuModule, module.isRunning else {
            onShowHUD?(Loc.string("Menu shortcuts are switched off. Switch them on in the Keyboard section.", comment: "Short on-screen notice: a rule wanted to show the menu shortcuts, but that feature is off."))
            return
        }
        module.controller.action()
    }

    private func menuShortcutsState() -> MenuShortcutsSettingsState {
        let module = moduleSettings[MenuShortcutsModule.moduleID]
        return MenuShortcutsSettingsState(settings: MenuShortcutsSettings(settings: module ?? ModuleSettings()),
                                          enabled: menuModule.map(isEnabled) ?? false, keyboardRunning: keyboard?.isRunning == true)
    }

    /// Writes the settings into the module's own file. A running module takes them as they are.
    private func saveMenuShortcutsSettings(_ asked: MenuShortcutsSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the menu shortcut settings.", comment: "Error when saving the settings of the feature Menu shortcuts."))
        guard let module = menuModule else {
            return .failed(message: Loc.format("No module “%@”", MenuShortcutsModule.moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The menu shortcut settings file changed on disk, so nothing was saved. The settings now show the file as it is. Check it and try again.", comment: "Error when saving the settings of the feature Menu shortcuts."))
        }
        // Saving never switches the module on.
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard MenuShortcutsSettings(settings: settings) == asked, store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.update(settings)
        return .ok
    }

    // MARK: - Key remaps (#103)

    private static let keyboardModuleID = "keyboard"

    private func keyRemapList() -> KeyRemapList {
        KeyRemapList(settings: moduleSettings[Self.keyboardModuleID] ?? ModuleSettings())
    }

    /// Main thread: the keyboards hidutil lists, as `refreshKeyboards` asked.
    private func keyboardsRead(_ choices: [KeyboardChoice]?) {
        guard choices != keyboardChoices else { return }
        keyboardChoices = choices
        keyRemapsRevision += 1
        refreshStatus()
    }

    /// Writes the remaps into the keyboard module's settings and applies them by starting the module again. The entries in
    /// the file that cannot be read are written back as they were.
    private func saveKeyRemaps(_ remaps: [KeyRemap]) -> CommandResult {
        // Every id once, so a row is changed or deleted alone whatever the sender made.
        let remaps = KeyRemapList.withUniqueIDs(remaps)
        if let problem = KeyRemapList.firstProblem(in: remaps) {
            return .failed(message: problem.message)
        }
        guard let module = modules.first(where: { $0.id == Self.keyboardModuleID }) else {
            return .failed(message: Loc.format("No module “%@”", Self.keyboardModuleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard settings file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving key remaps."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings()
        var list = KeyRemapList(settings: settings)
        list.remaps = remaps
        list.write(into: &settings)
        guard list == KeyRemapList(settings: settings) else {
            return .failed(message: Loc.string("Could not save the key remaps.", comment: "Error when saving key remaps."))
        }
        guard store.save(settings, id: module.id) else {
            return .failed(message: Loc.string("Could not save the key remaps.", comment: "Error when saving key remaps."))
        }
        moduleSettings[module.id] = settings
        // What the file says now is what was chosen, also a module switched off for this session only.
        offForSession.remove(module.id)
        keyRemapsRevision += 1
        // The module reads its settings at start: stopping it clears the old remaps, starting it applies the new ones.
        if module.isRunning {
            stopModule(module)
            startModule(module)
            module.rulesDidChange(index.value, settings: self.settings)
            updateActionHandlers()
        }
        refreshStatus()
        return .ok
    }

    // MARK: - Hyper and Super (#105)

    private func hyperSuperState() -> HyperSuperState {
        let settings = HyperSuperSettings(settings: moduleSettings[Self.keyboardModuleID] ?? ModuleSettings())
        return HyperSuperState(settings: settings, problems: settings.problems(remaps: keyRemapList().active),
                               moduleRunning: modules.first { $0.id == Self.keyboardModuleID }?.isRunning ?? false)
    }

    /// Writes Hyper and Super into the keyboard module's settings and applies them by starting the module again: stopping it lets
    /// go of every key it holds and clears Dexterity's hidutil entries, starting it makes the new ones. A setting with a problem is
    /// saved as it is (and shown); it simply stays off.
    private func saveHyperSuper(_ asked: HyperSuperSettings) -> CommandResult {
        let requested = asked.normalized
        guard let module = modules.first(where: { $0.id == Self.keyboardModuleID }) else {
            return .failed(message: Loc.format("No module “%@”", Self.keyboardModuleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard settings file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving key remaps."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings()
        requested.write(into: &settings)
        guard HyperSuperSettings(settings: settings) == requested else {
            return .failed(message: Loc.string("Could not save the Hyper and Super settings.", comment: "Error when saving the Hyper and Super key settings."))
        }
        guard store.save(settings, id: module.id) else {
            return .failed(message: Loc.string("Could not save the Hyper and Super settings.", comment: "Error when saving the Hyper and Super key settings."))
        }
        moduleSettings[module.id] = settings
        // What the file says now is what was chosen, also a module switched off for this session only.
        offForSession.remove(module.id)
        keyRemapsRevision += 1
        if module.isRunning {
            stopModule(module)
            startModule(module)
            module.rulesDidChange(index.value, settings: self.settings)
            updateActionHandlers()
        }
        refreshStatus()
        return .ok
    }

    // MARK: - Tap-hold keys and key timing (#106)

    private func keyPressState() -> KeyPressState {
        let module = moduleSettings[Self.keyboardModuleID] ?? ModuleSettings()
        let settings = KeyPressSettings(settings: module)
        let holders = keyHolderCodes(module)
        return KeyPressState(settings: settings, problems: settings.problems(remaps: keyRemapList().active, holders: hyperSuperHolders(module)),
                             moduleRunning: modules.first { $0.id == Self.keyboardModuleID }?.isRunning ?? false,
                             sequenceProblems: KeyPressSettings.sequenceProblems(rules: index.value.rules, keyHolders: holders),
                             keyHolders: holders.sorted())
    }

    /// The keys that Hyper, Super, a tap-hold key or a layer uses now and that work: a plain leader of a sequence cannot be one (#107).
    private func keyHolderCodes(_ module: ModuleSettings) -> Set<UInt16> {
        let remaps = keyRemapList().active
        let holders = hyperSuperHolders(module)
        let tapHold = tapHoldCodes(module)
        var codes = Set(holders).union(tapHold)
        for layer in LayerSettings(settings: module).effective(remaps: remaps, holders: holders, tapHold: tapHold).layers {
            if let code = LayerSettings.holderCode(for: layer.key) { codes.insert(code) }
        }
        return codes
    }

    /// The key codes Hyper and Super use now (the ones that are on and work).
    private func hyperSuperHolders(_ module: ModuleSettings) -> [UInt16] {
        let effective = HyperSuperSettings(settings: module).effective(remaps: keyRemapList().active)
        var codes: [UInt16] = []
        if effective.hyper.enabled { codes.append(effective.hyper.key.eventCode) }
        if effective.super.enabled { codes.append(effective.super.key.eventCode) }
        return codes
    }

    /// Writes the tap-hold keys and times into the keyboard module's settings and applies them by starting the module again:
    /// stopping it lets go of every key it holds (as for Hyper and Super).
    private func saveKeyPresses(_ asked: KeyPressSettings) -> CommandResult {
        let requested = asked.normalized
        guard let module = modules.first(where: { $0.id == Self.keyboardModuleID }) else {
            return .failed(message: Loc.format("No module “%@”", Self.keyboardModuleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard settings file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving key remaps."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings()
        requested.write(into: &settings)
        guard KeyPressSettings(settings: settings) == requested else {
            return .failed(message: Loc.string("Could not save the tap-hold key settings.", comment: "Error when saving the tap-hold key settings."))
        }
        guard store.save(settings, id: module.id) else {
            return .failed(message: Loc.string("Could not save the tap-hold key settings.", comment: "Error when saving the tap-hold key settings."))
        }
        moduleSettings[module.id] = settings
        // What the file says now is what was chosen, also a module switched off for this session only.
        offForSession.remove(module.id)
        keyRemapsRevision += 1
        if module.isRunning {
            stopModule(module)
            startModule(module)
            module.rulesDidChange(index.value, settings: self.settings)
            updateActionHandlers()
        }
        refreshStatus()
        return .ok
    }

    // MARK: - Protection from ⌘Q and ⌘W (#112, ADR-0060)

    private func quitProtectionState() -> QuitProtectionState {
        let settings = QuitProtectionSettings(settings: moduleSettings[Self.keyboardModuleID] ?? ModuleSettings())
        return QuitProtectionState(settings: settings, problems: settings.problems,
                                   moduleRunning: modules.first { $0.id == Self.keyboardModuleID }?.isRunning ?? false)
    }

    /// Writes the option and applies it by starting the module again, which forgets whatever the protection waited for.
    private func saveQuitProtection(_ asked: QuitProtectionSettings) -> CommandResult {
        let requested = asked.normalized
        guard let module = modules.first(where: { $0.id == Self.keyboardModuleID }) else {
            return .failed(message: Loc.format("No module “%@”", Self.keyboardModuleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard settings file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving key remaps."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings()
        requested.write(into: &settings)
        guard QuitProtectionSettings(settings: settings) == requested, store.save(settings, id: module.id) else {
            return .failed(message: Loc.string("Could not save the quit and close protection settings.", comment: "Error when saving the protection from ⌘Q and ⌘W."))
        }
        moduleSettings[module.id] = settings
        offForSession.remove(module.id)
        keyRemapsRevision += 1
        if module.isRunning {
            stopModule(module)
            startModule(module)
            module.rulesDidChange(index.value, settings: self.settings)
            updateActionHandlers()
        }
        updateInputWatch()
        refreshStatus()
        return .ok
    }

    // MARK: - Keep awake (#172, ADR-0062)

    private func keepAwakeState() -> KeepAwakeState {
        guard let module = keepAwakeModule else { return KeepAwakeState() }
        if module.isRunning { return module.state }
        return KeepAwakeState(enabled: isEnabled(module),
                              settings: KeepAwakeSettings(settings: moduleSettings[module.id] ?? ModuleSettings()),
                              hasBattery: module.hasBattery)
    }

    private static var keepAwakeOffMessage: String {
        Loc.string("Keep Awake is off. Switch it on in Dexterity’s window, under System.", comment: "Short on-screen notice and error: a rule or a command asked to keep the Mac awake while the feature is switched off. “Keep Awake” is the feature's name, “System” is a section of Dexterity's own window.")
    }

    private static var keepAwakeRefusedMessage: String {
        Loc.string("macOS refused to keep the Mac awake.", comment: "Error and short on-screen notice: macOS did not accept the request that stops the Mac from going to sleep.")
    }

    /// A hold by hand set or ended. Dexterity's Pause does not matter (ADR-0062 point 4).
    private func changeHold(_ change: (KeepAwakeModule) -> Void) -> CommandResult {
        guard let module = keepAwakeModule, module.isRunning else { return .failed(message: Self.keepAwakeOffMessage) }
        change(module)
        refreshStatus()
        return module.holdIsRefused ? .failed(message: Self.keepAwakeRefusedMessage) : .ok
    }

    /// The action "Keep awake". Main thread.
    private func performKeepAwake(_ request: KeepAwakeRequest) {
        guard !quitting.value else { return }
        if case .failed(let message) = changeHold({ $0.perform(request) }) { onShowHUD?(message) }
    }

    /// A module that is switched off keeps no hold for later: switching it on again must not surprise with a Mac that stays awake.
    private func forgetHoldIfSwitchedOff() {
        guard let module = keepAwakeModule, !isEnabled(module) else { return }
        KeepAwakeHoldStore(url: store.keepAwakeHoldURL).save(nil)
    }

    /// Writes the settings into the module's own file. A running module takes them without letting go of what still holds.
    private func saveKeepAwake(_ asked: KeepAwakeSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the Keep Awake settings.", comment: "Error when saving the settings of the feature Keep Awake."))
        guard let module = keepAwakeModule else {
            return .failed(message: Loc.format("No module “%@”", KeepAwakeModule.moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The Keep Awake settings file changed on disk, so nothing was saved. The settings now show the file as it is. Check it and try again.", comment: "Error when saving the settings of the feature Keep Awake."))
        }
        // Saving never switches the module on.
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard KeepAwakeSettings(settings: settings) == asked, store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.update(settings)
        keepAwakeRevision += 1
        refreshStatus()
        return .ok
    }

    // MARK: - Mac load (#172, ADR-0062)

    /// Nobody sees a reading: asleep, or another user's session is on the screen.
    private var macAsleep: Bool { systemAsleep || screensAsleep || sessionInactive }

    private func fansState() -> FansState {
        guard let module = fansModule else { return FansState() }
        return FansState(enabled: isEnabled(module), reading: module.shown, control: module.controlState,
                         presets: FanPreset.list(from: moduleSettings[module.id]?.options[FanPreset.optionKey]))
    }

    private func saveFanPresets(_ asked: [FanPreset]) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the fan profiles.", comment: "Error when saving the user's own fan profiles."))
        guard let module = fansModule, asked.count <= FanPreset.maxPresets else { return failed }
        let presets = asked.compactMap(\.cleaned)
        guard presets.count == asked.count, Set(presets.map(\.id)).count == presets.count else { return failed }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        settings.options[FanPreset.optionKey] = FanPreset.text(of: presets)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.setPresets(presets)
        onFans?(fansState())
        return .ok
    }

    private var windowsModule: WindowsModule? { modules.lazy.compactMap { $0 as? WindowsModule }.first }

    private func windowSettings() -> WindowSettings {
        moduleSettings["windows"].map(WindowSettings.init(settings:)) ?? WindowSettings()
    }

    private func saveWindowSettings(_ asked: WindowSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the window settings.", comment: "Error when saving the settings of the feature Windows."))
        guard let module = windowsModule else { return failed }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        // macOS is asked for Screen Recording at the moment the pictures are switched on, never before.
        let old = windowSettings()
        let asksForPictures = (asked.dockPreviews && !old.dockPreviews || asked.switcherPictures && !old.switcherPictures)
            && !dependencies.dockPreviews.allowed
        moduleSettings[module.id] = settings
        module.update(asked)
        updateDockPreviews()
        if asksForPictures { dependencies.dockPreviews.requestAccess() }
        refreshStatus()
        return .ok
    }

    /// An action of a rule. Without control of the fans it does nothing.
    private func performFanCommand(_ command: SystemCommand) {
        guard !quitting.value, !paused.value, !asleep.value, let module = fansModule else { return }
        switch command {
        case .fanBoost: _ = module.toggleBoost()
        case .fansMacOS: _ = module.choose(.system)
        case .fansSilent: _ = module.choose(.silent)
        case .fansAdaptive: _ = module.choose(.adaptive)
        case .fansTurbo: _ = module.choose(.turbo)
        default: break
        }
    }

    private var fanFailure: CommandResult {
        .failed(message: Loc.string("The fans cannot be controlled right now.", comment: "Error when choosing a fan profile."))
    }

    private func setFanControl(_ enabled: Bool) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not switch fan control. Nothing about the fans was changed.", comment: "Error when switching the control of the fans on or off."))
        guard let module = fansModule else { return failed }
        // Saving never switches the module on.
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        settings.options[FansModule.controlKey] = enabled ? "true" : nil
        // Switching off removes the helper even when the file cannot be written.
        let saved = store.save(settings, id: module.id)
        if saved { moduleSettings[module.id] = settings }
        if !saved && enabled { return failed }
        guard module.setControl(enabled), saved else { return failed }
        return .ok
    }

    private func macLoadState() -> MacLoadState {
        guard let module = macLoadModule else { return MacLoadState() }
        if module.isRunning {
            return MacLoadState(enabled: true, settings: module.settings, snapshot: module.latest.snapshot,
                                processes: module.latest.processes)
        }
        return MacLoadState(enabled: isEnabled(module),
                            settings: MacLoadSettings(settings: moduleSettings[module.id] ?? ModuleSettings()))
    }

    private func macLoadHost() -> MacLoadHost {
        MacLoadHost(onScreen: macSectionOnScreen, asleep: macAsleep, readings: { [weak self] in
            guard let self else { return }
            self.onMacLoad?(self.macLoadState())
        }, alert: { [weak self] alert in
            self?.onMacAlert?(alert)
        })
    }

    /// Writes the settings into the module's own file. Saving never switches the module on.
    private func saveMacLoad(_ asked: MacLoadSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the Mac load settings.", comment: "Error when saving the settings of the feature that shows how busy the Mac is."))
        guard let module = macLoadModule else {
            return .failed(message: Loc.format("No module “%@”", MacLoadModule.moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The Mac load settings file changed on disk, so nothing was saved. The settings now show the file as it is. Check it and try again.", comment: "Error when saving the settings of the feature that shows how busy the Mac is."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard MacLoadSettings(settings: settings) == asked, store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.update(settings)
        macLoadRevision += 1
        refreshStatus()
        return .ok
    }

    // MARK: - Quick actions (#172, ADR-0062)

    private var microphoneModule: MicrophoneModule? { modules.lazy.compactMap { $0 as? MicrophoneModule }.first }

    /// True while the sign "the microphone is off" should be on screen.
    public var onMicrophoneSign: ((Bool) -> Void)? {
        didSet { microphoneModule?.onSign = onMicrophoneSign }
    }

    private func microphoneState() -> MicrophoneState {
        guard let module = microphoneModule else { return MicrophoneState() }
        return MicrophoneState(enabled: isEnabled(module),
                               settings: MicrophoneSettings(settings: moduleSettings[module.id] ?? ModuleSettings()))
    }

    private func saveMicrophone(_ microphone: MicrophoneSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the microphone settings.", comment: "Error when saving the settings of the feature Microphone."))
        guard let module = microphoneModule else { return failed }
        if store.hasChangedOnDisk(store.modulesDirectory.appendingPathComponent("\(module.id).json")) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        microphone.write(into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.apply(microphone)
        return .ok
    }

    private var radialMenuModule: RadialMenuModule? { modules.lazy.compactMap { $0 as? RadialMenuModule }.first }

    /// The rules to show around the pointer, clockwise from the top.
    public var onRadialMenu: (([RadialMenuItem]) -> Void)?

    private var radialMenuSettings: RadialMenuSettings {
        RadialMenuSettings(settings: moduleSettings[RadialMenuModule.moduleID] ?? ModuleSettings())
    }

    /// The rules a click may run: saved, on, and not one that follows a finger.
    private var radialMenuChoices: [RadialMenuItem] {
        ruleFile.rules.filter { $0.enabled && $0.isWellFormed && !$0.trigger.isContinuous }
            .map { RadialMenuItem(id: $0.id, name: $0.name) }
    }

    private func radialMenuState() -> RadialMenuState {
        guard let module = radialMenuModule else { return RadialMenuState() }
        return RadialMenuState(enabled: isEnabled(module), settings: radialMenuSettings, choices: radialMenuChoices)
    }

    private func saveRadialMenu(_ menu: RadialMenuSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the radial menu.", comment: "Error when saving the settings of the feature Radial menu."))
        guard let module = radialMenuModule else { return failed }
        if store.hasChangedOnDisk(store.modulesDirectory.appendingPathComponent("\(module.id).json")) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        menu.write(into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        return .ok
    }

    private func showRadialMenu() {
        guard radialMenuModule?.isRunning == true, !paused.value, !asleep.value else { return }
        let choices = radialMenuChoices
        let items = radialMenuSettings.rules.compactMap { id in choices.first { $0.id == id } }
        guard !items.isEmpty else { return }
        onRadialMenu?(items)
    }

    private func runRadialItem(_ id: UUID) -> CommandResult {
        guard radialMenuChoices.contains(where: { $0.id == id }), !paused.value, !asleep.value,
              !recordingMacro.value, let rule = ruleFile.rules.first(where: { $0.id == id }),
              runIfApproved(rule, fingerprint: rule.fingerprint) else {
            return .failed(message: Loc.string("This rule cannot run now.", comment: "Error when a rule chosen in the radial menu did not run."))
        }
        return .ok
    }

    private var appVolumeModule: AppVolumeModule? { modules.lazy.compactMap { $0 as? AppVolumeModule }.first }

    private func appVolumeState() -> AppVolumeState {
        guard let module = appVolumeModule else { return AppVolumeState() }
        return module.state(enabled: isEnabled(module),
                            settings: AppVolumeSettings(settings: moduleSettings[module.id] ?? ModuleSettings()))
    }

    /// Writes the module's own file. Saving never switches the module on.
    private func saveAppVolume(_ app: AppVolumeSettings.App, for bundleID: String) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the app volume settings.", comment: "Error when saving the settings of the feature App volume."))
        guard let module = appVolumeModule, !bundleID.isEmpty else { return failed }
        if store.hasChangedOnDisk(store.modulesDirectory.appendingPathComponent("\(module.id).json")) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        var volumes = AppVolumeSettings(settings: settings)
        volumes.set(app, for: bundleID)
        volumes.write(into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        module.apply(volumes)
        return .ok
    }

    private func quickActionsState() -> QuickActionsState {
        guard let module = quickActionsModule else { return QuickActionsState() }
        return QuickActionsState(enabled: isEnabled(module),
                                 settings: QuickActionsSettings(settings: moduleSettings[module.id] ?? ModuleSettings()),
                                 running: quickActions.running, notice: quickActions.message)
    }

    private func quickActionsDidChange() {
        quickActionsRevision += 1
        refreshStatus()
    }

    /// A button of the menu: the user's own click, so it works while paused.
    private func performQuickAction(_ action: QuickAction) {
        guard !quitting.value else { return }
        switch action {
        // Nobody sees a question that opens as the Mac goes to sleep, and it would still be open after it.
        case .emptyTrash where asleep.value: return
        // What rules run already (ADR-0062 point 6), by the same handler.
        case .lockScreen, .displayOff: executor.run([.system(command: action.command)])
        case .darkMode, .ejectDisks, .emptyTrash: quickActions.perform(action, fromRule: false)
        }
    }

    /// An action of a rule. Main thread. It may have waited behind other actions: nothing happens once Dexterity is paused or
    /// the Mac sleeps.
    private func performQuickRule(_ command: SystemCommand) {
        guard !quitting.value, !paused.value, !asleep.value, !recordingMacro.value,
              let action = QuickAction.allCases.first(where: { $0.command == command }) else { return }
        quickActions.perform(action, fromRule: true)
    }

    /// Writes the settings into the module's own file. Saving never switches the module on.
    private func saveQuickActions(_ asked: QuickActionsSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the quick actions settings.", comment: "Error when saving the settings of the feature Quick actions."))
        guard let module = quickActionsModule else {
            return .failed(message: Loc.format("No module “%@”", QuickActionsModule.moduleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The quick actions settings file changed on disk, so nothing was saved. The settings now show the file as it is. Check it and try again.", comment: "Error when saving the settings of the feature Quick actions."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard QuickActionsSettings(settings: settings) == asked, store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        quickActionsDidChange()
        return .ok
    }

    // MARK: - Layers (#107)

    private func layerState() -> LayerState {
        let module = moduleSettings[Self.keyboardModuleID] ?? ModuleSettings()
        let settings = LayerSettings(settings: module)
        return LayerState(settings: settings, problems: settings.problems(remaps: keyRemapList().active, holders: hyperSuperHolders(module),
                                                                          tapHold: tapHoldCodes(module)),
                          moduleRunning: modules.first { $0.id == Self.keyboardModuleID }?.isRunning ?? false)
    }

    /// The key codes of the tap-hold keys that work now.
    private func tapHoldCodes(_ module: ModuleSettings) -> [UInt16] {
        KeyPressSettings(settings: module).effective(remaps: keyRemapList().active, holders: hyperSuperHolders(module))
            .tapHold.compactMap { KeyCodes.code(for: $0.key) }
    }

    /// Writes the layers into the keyboard module's settings and applies them by starting the module again: stopping it lets go of
    /// every key it holds, mapped keys included (as for Hyper, Super and tap-hold).
    private func saveLayers(_ asked: LayerSettings) -> CommandResult {
        let requested = asked.normalized
        guard let module = modules.first(where: { $0.id == Self.keyboardModuleID }) else {
            return .failed(message: Loc.format("No module “%@”", Self.keyboardModuleID, comment: "Error: there is no module with this id. %@ is an id such as “trackpad”."))
        }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return .failed(message: Loc.string("The keyboard settings file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving key remaps."))
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings()
        requested.write(into: &settings)
        guard LayerSettings(settings: settings) == requested else {
            return .failed(message: Loc.string("Could not save the layer settings.", comment: "Error when saving the layers."))
        }
        guard store.save(settings, id: module.id) else {
            return .failed(message: Loc.string("Could not save the layer settings.", comment: "Error when saving the layers."))
        }
        moduleSettings[module.id] = settings
        // What the file says now is what was chosen, also a module switched off for this session only.
        offForSession.remove(module.id)
        keyRemapsRevision += 1
        if module.isRunning {
            stopModule(module)
            startModule(module)
            module.rulesDidChange(index.value, settings: self.settings)
            updateActionHandlers()
        }
        refreshStatus()
        return .ok
    }

    private func saveShape(_ shape: OwnShape) -> CommandResult {
        var shape = shape
        shape.name = OwnShape.clean(name: shape.name)
        guard shape.problem == nil else {
            return .failed(message: Loc.string("This shape cannot be saved: it needs a name and one to three drawings.", comment: "Error when saving a drawn shape."))
        }
        guard !shapesChangedOnDisk() else {
            return .failed(message: Loc.string("The shapes file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving or deleting a drawn shape."))
        }
        var file = shapeFile
        if let index = file.shapes.firstIndex(where: { $0.id == shape.id }) {
            file.shapes[index] = shape
        } else {
            guard file.shapes.count < ShapeLibrary.maxOwnShapes else {
                return .failed(message: Loc.format("Dexterity uses at most %lld shapes of your own. Delete one first.", ShapeLibrary.maxOwnShapes, comment: "Error when saving a new drawn shape: the most own shapes are in use already. %lld is a number (24)."))
            }
            file.shapes.append(shape)
        }
        guard commitShapes(file) else {
            return .failed(message: Loc.string("Could not save the shapes file, so the shape was not saved.", comment: "Error when saving a drawn shape."))
        }
        // A saved shape ends the recording that made it (ADR-0046).
        endShapeRecording()
        return .ok
    }

    private func deleteShape(_ id: String) -> CommandResult {
        guard !shapesChangedOnDisk() else {
            return .failed(message: Loc.string("The shapes file changed on disk, so nothing was saved. The list now shows the file as it is. Check it and try again.", comment: "Error when saving or deleting a drawn shape."))
        }
        guard shapeFile.shapes.contains(where: { $0.id == id }) else {
            return .failed(message: Loc.string("No such shape", comment: "Error: the drawn shape to delete is no longer in the shapes file."))
        }
        var file = shapeFile
        file.shapes.removeAll { $0.id == id }
        guard commitShapes(file) else {
            return .failed(message: Loc.string("Could not save the shapes file, so nothing was deleted.", comment: "Error when deleting a drawn shape."))
        }
        return .ok
    }

    // MARK: - Touch visualizer (#54, ADR-0037)

    /// Hands the feed to the trackpad module while the window wants it, the module runs and the Mac is
    /// awake; takes it back otherwise. Main thread. Call after anything that changes one of those.
    private func updateTouchVisualizer() {
        let awake = !systemAsleep && !screensAsleep && !sessionInactive
        let active = touchVisualizerWanted && awake && started && trackpad?.isRunning == true
        let wasActive = touchVisualizerActive
        if !active {
            touchFeed.clear()
            unarmedReason = nil
        }
        // Set again after every change: a module that was stopped and started dropped it.
        trackpad?.setTouchObserver(active ? touchFeed : nil)
        touchVisualizerActive = active
        // Stopped while the window stays open: its fingers go (the verdicts it listed stay).
        if wasActive && !active && touchVisualizerWanted {
            onTouchVisualizer?(TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: []), device: nil,
                                                     session: 0, touching: false, fingers: 0, latest: nil))
        }
    }

    /// Main thread. A gesture only the check recognized gets its reason from the rules, once per session.
    private func deliverTouchUpdate(_ update: TouchVisualizerUpdate) {
        guard touchVisualizerActive else { return }
        var update = update
        if let latest = update.latest, case .unarmed(let trigger, nil) = latest.verdict {
            let reason: UnarmedReason
            if let known = unarmedReason, known.session == latest.session {
                reason = known.reason
            } else {
                let gate = self.gate.value
                reason = UnarmedReason.explain(trigger, rules: ruleFile.rules, allowed: { gate.allows($0) })
                unarmedReason = (latest.session, reason)
            }
            update.latest?.verdict = .unarmed(trigger, reason)
        }
        onTouchVisualizer?(update)
    }

    // MARK: - Configuration

    private func loadConfiguration() {
        store.beginLoad()
        settings = store.loadSettings()
        ruleFile = store.loadRules(profile: settings.activeProfile)
        shapeFile = store.loadShapes()
        rebuildShapes()
        let snippetsBefore = snippetFile
        snippetFile = store.loadSnippets()
        if snippetFile != snippetsBefore { snippetsRevision += 1 }
        snippetPrints.keep(only: snippetFile.snippets)
        let settingsBefore = moduleSettings
        for module in modules {
            moduleSettings[module.id] = store.loadModuleSettings(id: module.id, enabledByDefault: module.enabledByDefault)
            if offForSession.contains(module.id) { moduleSettings[module.id]?.enabled = false }
        }
        // A module's file edited outside: the Rules window and Settings read the remaps and the keyboard settings again.
        if moduleSettings != settingsBefore { keyRemapsRevision += 1 }
        // Also while the module is off: Settings shows them then too.
        if moduleSettings[KeepAwakeModule.moduleID] != settingsBefore[KeepAwakeModule.moduleID] { keepAwakeRevision += 1 }
        if moduleSettings[MacLoadModule.moduleID] != settingsBefore[MacLoadModule.moduleID] { macLoadRevision += 1 }
        if moduleSettings[QuickActionsModule.moduleID] != settingsBefore[QuickActionsModule.moduleID] { quickActionsRevision += 1 }
        status.configError = store.errors.isEmpty ? nil : store.errors.joined(separator: "\n")
        forgetHoldIfSwitchedOff()
        unreadableRulesChanged(saved: false)
        loadApprovals()
    }

    private func reload() {
        endMacroRecording(.changed)
        let cleaningBefore = cleaningSettings()
        loadConfiguration()
        if cleaningSettings() != cleaningBefore { endCleaning(.settingsChanged) }
        // Start or stop modules whose enabled flag changed in the files.
        for module in modules {
            let enabled = isEnabled(module)
            if enabled && !module.isRunning { startModule(module) }
            if !enabled && module.isRunning {
                stopModule(module)
            }
        }
        rebuildIndex()
        // A running module reads its settings again.
        layoutsModule?.update(moduleSettings[LayoutsModule.moduleID] ?? ModuleSettings(enabled: false))
        menuModule?.update(moduleSettings[MenuShortcutsModule.moduleID] ?? ModuleSettings(enabled: false))
        keepAwakeModule?.update(moduleSettings[KeepAwakeModule.moduleID] ?? ModuleSettings(enabled: false))
        macLoadModule?.update(moduleSettings[MacLoadModule.moduleID] ?? ModuleSettings(enabled: false))
        updateTouchVisualizer()
        cancelTriggerRecordingIfNothingListens()
        endShapeRecordingIfNothingListens()
        updateActionHandlers()
        refreshStatus()
    }

    /// Deletes exactly the unreadable rule `id` names in the file as it is on disk now, or nothing (#26).
    private func deleteUnreadableRule(_ id: UnreadableRuleID) -> CommandResult {
        // An outside edit the watcher has not reloaded yet: saving now would undo it, and the list the
        // user chose from may be out of date. Read the file and let the user look again.
        if store.hasChangedOnDisk(store.ruleFileURL(ruleFile.profile)) {
            reload()
            return .failed(message: Loc.string("The rules file changed on disk, so nothing was deleted. The list now shows the file as it is. Check it and try again.", comment: "Error when deleting a rule."))
        }
        guard ruleFile.removeUnreadableRule(id) else {
            return .failed(message: Loc.string("That rule is no longer in the rules file as shown, so nothing was deleted. Check the list and try again.", comment: "Error when deleting a rule."))
        }
        guard saveRulesAndRebuild() else {
            // Go back to what the file says: the rule is still in it.
            reload()
            return .failed(message: Loc.string("Could not save the rules file, so nothing was deleted.", comment: "Error when deleting a rule."))
        }
        return .ok
    }

    /// False if the file could not be written.
    @discardableResult
    private func saveRulesAndRebuild() -> Bool {
        let saved = saveRules()
        publishRules()
        return saved
    }

    /// Writes the rules file and nothing else: the index and the status still show the rules as they were.
    /// Callers approve or withdraw what the save changes, then call `publishRules` once, so no moment shows a
    /// half-done change (a rule the user just saved counted as waiting, its trigger off).
    private func saveRules() -> Bool {
        let saved = store.save(ruleFile)
        unreadableRulesChanged(saved: saved)
        return saved
    }

    /// The index and the status follow `ruleFile` and the approvals: one rebuild, one published status.
    private func publishRules() {
        rebuildIndex()
        refreshStatus()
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
        // Rules changed or were reloaded: a macro under way may be gone or different.
        endMacroRecording(.changed)
        macros.stop(.rulesChanged)
        hapticMode.set(settings.gestures.haptics)
        // Rules or snippets changed or were reloaded: the panel would list what may be gone.
        closeSnippetMenu()
        // Rules changed or were reloaded: a slide under way ends; its rule may be gone or different.
        slider.endAll()
        // Waiting rules are left out: their triggers are not armed and their keys pass through.
        let gate = self.gate.value
        status.waitingRules = gate.waiting(in: ruleFile.rules).count
        let newIndex = RuleIndex(rules: ruleFile.rules.filter(gate.allows), excludedApps: settings.excludedApps)
        index.set(newIndex)
        excludedApps.set(newIndex.excludedApps)
        // Snippets typing can insert: on, with an abbreviation, approved. A waiting one is as if it did not exist.
        var waiting = 0
        var snippets: [Snippet] = []
        for snippet in snippetFile.used {
            if !gate.allows(snippetPrints.of(snippet)) {
                waiting += 1
            } else if snippet.isArmable {
                snippets.append(snippet)
            }
        }
        status.waitingSnippets = waiting
        typingNeedsInputSource = !snippets.isEmpty || newIndex.activeTriggers.contains { $0.typedParts != nil }
        updateInputWatch()
        updateLayoutWatch()
        // A variable no rule mentions any more is forgotten; one a rule still mentions keeps its value (ADR-0053 point 8). Every rule
        // of the file counts, also one that is off or waits: it may be switched on again.
        if variables.keep(only: VariableNames.mentioned(in: ruleFile.rules)) { variablesDidChange() }
        for module in modules {
            module.snippetsDidChange(snippets)
            if module.isRunning { module.rulesDidChange(newIndex, settings: settings) }
        }
    }

    // MARK: - Approvals (ADR-0034)

    /// The only way a saved rule runs, from a trigger or any transport. Any thread: reads the gate only.
    /// `fingerprint`: from the index on the input thread, worked out on main; never hashed here.
    /// A continuous rule (ADR-0036) starts following the slide on `slideOn` (a device, or nil for frames
    /// without one) instead of the action queue; without a slide (`slideOn` .none) it does nothing.
    private func runIfApproved(_ rule: Rule, fingerprint: RuleFingerprint?, slideOn: Int?? = .none, gate snapshot: ApprovalGate? = nil) -> Bool {
        // No rule runs while a macro is recorded (ADR-0061), also one a command or a timer asks for.
        guard !recordingMacro.value else { return false }
        guard (snapshot ?? gate.value).allows(rule, fingerprint: fingerprint) else { return false }
        ruleRuns.increment()
        if rule.trigger.isContinuous {
            guard case .some(let device) = slideOn, let followed = rule.followedTarget else { return false }
            let target: Slider.Target
            switch followed {
            case .level(let level): target = .level(level)
            case .windows(let style, let pick):
                switch style {
                case .windows: target = .windows(pick: pick, axis: rule.trigger.followAxis)
                case .apps: target = .apps(pick: pick, axis: rule.trigger.followAxis)
                }
            }
            // The finger takes over: a slide may hold the pointer a macro would click with.
            macros.stop(.userInput)
            return slider.begin(target: target, device: device, holdsPointer: rule.trigger.holdsPointer, isPaused: { self.paused.value })
        }
        // A variable changes here, on the thread that decided the rule, before its other actions are queued: the next key already
        // sees the new value, whatever the action queue is busy with (ADR-0053 point 3).
        runActions(rule.actions)
        return true
    }

    /// Runs `body` on the actions queue once everything queued so far is done. For tests.
    func afterQueuedActions(_ body: @escaping () -> Void) {
        executor.afterQueuedActions(body)
    }

    /// Changes the variables the actions name, then queues the others. Any thread.
    func runActions(_ actions: [Action]) {
        ruleRuns.increment()
        // What a macro among them is measured against: taken now, at the decision.
        let ticket = actions.contains(where: \.isMacro) ? macros.ticket() : nil
        guard actions.contains(where: \.changesVariable) else {
            executor.run(actions, ticket: ticket)
            return
        }
        if variables.apply(actions, while: { !paused.value && !asleep.value }) { variablesDidChange() }
        let rest = actions.filter { !$0.changesVariable }
        if !rest.isEmpty { executor.run(rest, ticket: ticket) }
    }

    /// A variable changed value: the menu learns the count (never the names). Posted to main, never waited for.
    private func variablesDidChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status.variablesOn = self.variables.snapshot().active.count
            self.status.variablesRevision = (self.status.variablesRevision ?? 0) + 1
            self.publish()
        }
    }

    /// The rules as they were before a change that could not be saved: memory follows the file.
    private func rollBack(to rules: [Rule]) {
        ruleFile.rules = rules
        publishRules()
    }

    /// Reads the store (main thread). Unreadable: every such rule waits, and the status says why.
    /// Readable again: what was approved this session is written to it now. What is being written meanwhile still counts
    /// as it was asked (`updateGate`), whatever this read caught of it.
    private func loadApprovals() {
        storedApprovals = approvalStore.load()
        if case .unreadable(let reason) = storedApprovals {
            dexLog("Dexterity: rule approvals cannot be read: \(reason)")
        }
        keepSessionApprovals()
        updateGate()
    }

    /// Whether this many may be written right here: few, and nothing under way that they could overtake.
    private func writesNow(_ count: Int) -> Bool { underWay.isEmpty && count <= Self.approvalsWrittenAtOnce }

    /// Hands operations to the writer's queue; from now on they count as done (`updateGate`).
    private func queueApprovals(_ fingerprints: [RuleFingerprint], approve: Bool) {
        approvalWriter.add(fingerprints.map { fingerprint in
            approvalTickets += 1
            underWay[fingerprint] = (approve, approvalTickets)
            return ApprovalWriter.Operation(fingerprint: fingerprint, approve: approve, ticket: approvalTickets)
        })
    }

    /// Writes approvals that are held only for this session into a store that can be read, and drops them
    /// from the session once kept. The problem clears when none is left.
    private func keepSessionApprovals() {
        guard case .loaded(var set) = storedApprovals else { return }
        let kept = sessionApprovals.intersection(set).filter { underWay[$0] == nil }
        sessionApprovals.subtract(kept)
        let missing = sessionApprovals.filter { underWay[$0]?.approve != true }.sorted { $0.value < $1.value }
        if writesNow(missing.count) {
            for fingerprint in missing {
                do {
                    try approvalStore.approve(fingerprint)
                    set.insert(fingerprint)
                    sessionApprovals.remove(fingerprint)
                } catch {
                    approvalWriteProblem = "\(error)"
                    dexLog("Dexterity: an approval could not be saved: \(error)")
                }
            }
            storedApprovals = .loaded(set)
        } else {
            queueApprovals(missing, approve: true)
        }
        if sessionApprovals.isEmpty { approvalWriteProblem = nil }
    }

    /// Publishes the approvals to the gate. Call `rebuildIndex` afterwards so the index follows. An approval under way
    /// counts as one of this session, a revocation under way as done. The status names a problem as long as the store
    /// cannot be read or one approval is not kept in it, but not while it is only being written.
    private func updateGate() {
        var session = sessionApprovals
        var stored = storedApprovals
        if !underWay.isEmpty {
            var set: Set<RuleFingerprint> = []
            if case .loaded(let loaded) = stored { set = loaded }
            for (fingerprint, operation) in underWay {
                if operation.approve {
                    session.insert(fingerprint)
                } else {
                    set.remove(fingerprint)
                }
            }
            if stored.isReadable { stored = .loaded(set) }
        }
        gate.set(ApprovalGate(stored: stored, session: session))
        if case .unreadable(let reason) = storedApprovals {
            status.approvalStoreProblem = reason
        } else if !sessionApprovals.isEmpty,
                  approvalWriteProblem != nil || sessionApprovals.contains(where: { underWay[$0]?.approve != true }) {
            status.approvalStoreProblem = approvalWriteProblem ?? "approvals not saved yet"
        } else {
            status.approvalStoreProblem = nil
        }
    }

    /// The writer's report (main). Every report is applied, in order, to what the store is known to hold; only the latest
    /// operation of a fingerprint ends its being under way.
    private func approvalsWritten(_ batch: [ApprovalWriter.Done]) {
        let before = gate.value.approved
        let problem = status.approvalStoreProblem
        var set: Set<RuleFingerprint> = []
        if case .loaded(let loaded) = storedApprovals { set = loaded }
        let readable = storedApprovals.isReadable
        var failures = 0
        for done in batch {
            let fingerprint = done.operation.fingerprint
            let latest = underWay[fingerprint]?.ticket == done.operation.ticket
            if latest { underWay[fingerprint] = nil }
            if let failure = done.failure {
                failures += 1
                if failures == 1 { dexLog("Dexterity: an approval could not be written: \(failure)") }
                // A revocation that failed leaves the approval in the store, as when it is written at once.
                guard done.operation.approve, latest else { continue }
                approvalWriteProblem = failure
                sessionApprovals.insert(fingerprint)
            } else if done.operation.approve {
                set.insert(fingerprint)
                guard latest else { continue }
                // A store that cannot be read at the moment keeps nothing in sight: it stays with this session.
                if readable { sessionApprovals.remove(fingerprint) } else { sessionApprovals.insert(fingerprint) }
            } else {
                set.remove(fingerprint)
            }
        }
        if readable { storedApprovals = .loaded(set) }
        if sessionApprovals.isEmpty { approvalWriteProblem = nil }
        updateGate()
        // After Quit there is no index to rebuild.
        guard started else { return }
        // Only a real change of what may run rebuilds the index: that ends slides and closes the snippets panel.
        if gate.value.approved != before {
            publishRules()
        } else if status.approvalStoreProblem != problem {
            refreshStatus()
        }
    }

    /// Saves a rule. From the Rules window (`ui`) the save approves what it saves when the user wrote it
    /// from something allowed to run: a rule started empty (`basedOn` nil, no rule with this id yet), or a
    /// draft of a rule whose fingerprint `basedOn` is still in the file, allowed, and (for an edit) still
    /// the rule with this id. So nothing that came from outside is approved by a save: not a waiting rule,
    /// not a copy of one, not a rule changed or deleted outside while its draft was open. The window keeps
    /// waiting rules read-only besides; this is the second line. From any other transport the rule is
    /// saved and waits. A save that fails changes nothing, in memory either. The old fingerprint is
    /// withdrawn unless another rule still has it.
    private func upsertRule(_ rule: Rule, basedOn: String?, from transport: Transport) -> CommandResult {
        guard rule.canBeStored else {
            return .failed(message: Self.cannotBeStoredMessage(rule.actions))
        }
        let before = ruleFile.rules
        let old = before.first { $0.id == rule.id }
        let gate = self.gate.value
        if let i = ruleFile.rules.firstIndex(where: { $0.id == rule.id }) {
            ruleFile.rules[i] = rule
        } else {
            ruleFile.rules.append(rule)
        }
        guard saveRules() else {
            rollBack(to: before)
            return .failed(message: Loc.string("Could not save the rules file, so the rule was not saved.", comment: "Error when saving a rule."))
        }
        defer { publishRules() }
        let fingerprint = rule.fingerprint
        if transport == .ui, rule.needsApproval, !gate.approved.contains(fingerprint),
           userWrote(rule, basedOn: basedOn, old: old, in: before, gate: gate) {
            approve([fingerprint])
        }
        if let old, old.fingerprint != fingerprint {
            revokeUnlessStillUsed([old.fingerprint])
        }
        return .ok
    }

    /// `importRules` (ADR-0072): appended under new ids and not approved.
    private func importRules(_ rules: [Rule]) -> CommandResult {
        guard rules.count <= AppImport.maxEntries, rules.allSatisfy(\.canBeStored) else {
            return .failed(message: Loc.string("These rules cannot be saved.", comment: "Error when importing rules from another app."))
        }
        let before = ruleFile.rules
        ruleFile.rules += rules.map { rule in
            var copy = rule
            copy.id = UUID()
            return copy
        }
        guard saveRules() else {
            rollBack(to: before)
            return .failed(message: Loc.string("Could not save the rules file, so nothing was imported.", comment: "Error when importing rules from another app."))
        }
        publishRules()
        return .ok
    }

    /// See `upsertRule`. `rules` and `gate` as they were before the save.
    private func userWrote(_ rule: Rule, basedOn: String?, old: Rule?, in rules: [Rule], gate: ApprovalGate) -> Bool {
        // Content that waits in the file is never approved by a save, whatever the draft says.
        let fingerprint = rule.fingerprint
        guard !gate.waiting(in: rules).contains(where: { $0.fingerprint == fingerprint }) else { return false }
        guard let basedOn else { return old == nil }
        guard let source = rules.first(where: { $0.fingerprint.value == basedOn }), gate.allows(source) else {
            return false
        }
        if let old { return old.fingerprint.value == basedOn }
        return true
    }

    /// `approveRules` (UI only). Approves the fingerprints that belong to rules that wait now; one that
    /// matches no rule (the rule changed after it was shown) approves nothing and is counted.
    private func approveRules(_ values: [String]) -> CommandResult {
        let waiting = Set(gate.value.waiting(in: ruleFile.rules).map(\.fingerprint))
        let shown = Set(values)
        let matched = Set(shown.compactMap(RuleFingerprint.init(storedValue:))).filter(waiting.contains)
        let changed = shown.count - matched.count
        if !matched.isEmpty {
            approve(Array(matched))
            publishRules()
        }
        guard changed == 0 else {
            return .failed(message: Loc.format("%lld rules changed after they were shown and still wait. Look at them again.", changed, comment: "After clicking Approve: some rules in the list were changed (by another app or in the file) before the click. Plural."))
        }
        return .ok
    }

    /// Approves on main. If the store cannot keep an approval, it holds until Dexterity quits. A store
    /// that could not be read is read again first, and what this session held so far is written before
    /// the new ones, so the keychain working again is noticed without a reload. A write that fails here is
    /// not tried again in the same call. Updates the gate; the caller publishes (`publishRules`).
    private func approve(_ fingerprints: [RuleFingerprint]) {
        retryUnreadableStore()
        keepSessionApprovals()
        if case .loaded(var set) = storedApprovals {
            if writesNow(fingerprints.count) {
                for fingerprint in fingerprints {
                    do {
                        try approvalStore.approve(fingerprint)
                        set.insert(fingerprint)
                    } catch {
                        approvalWriteProblem = "\(error)"
                        dexLog("Dexterity: an approval could not be saved: \(error)")
                        sessionApprovals.insert(fingerprint)
                    }
                }
                storedApprovals = .loaded(set)
            } else {
                var seen: Set<RuleFingerprint> = []
                queueApprovals(fingerprints.filter { fingerprint in
                    guard seen.insert(fingerprint).inserted else { return false }
                    if let operation = underWay[fingerprint] { return !operation.approve }
                    return !set.contains(fingerprint)
                }, approve: true)
            }
        } else {
            sessionApprovals.formUnion(fingerprints)
        }
        updateGate()
    }

    /// The store could not be read: try again (main thread; the keychain may be unlocked by now).
    private func retryUnreadableStore() {
        guard case .unreadable = storedApprovals else { return }
        let fresh = approvalStore.load()
        if case .loaded = fresh { storedApprovals = fresh }
    }

    /// Withdraws approvals of rules that were deleted or changed, unless another rule still does the same.
    /// Rules that disappear from the file by an outside edit keep theirs: nothing here runs then. Updates
    /// the gate; the caller publishes (`publishRules`).
    private func revokeUnlessStillUsed(_ fingerprints: [RuleFingerprint]) {
        let inUse = Set(ruleFile.rules.map(\.fingerprint)).union(snippetFile.snippets.map { snippetPrints.of($0) })
        let unused = Set(fingerprints.filter { !inUse.contains($0) })
        guard !unused.isEmpty else { return }
        retryUnreadableStore()
        let now = writesNow(unused.count)
        var set: Set<RuleFingerprint> = []
        if case .loaded(let loaded) = storedApprovals { set = loaded }
        var queued: [RuleFingerprint] = []
        for fingerprint in unused.sorted(by: { $0.value < $1.value }) {
            sessionApprovals.remove(fingerprint)
            let operation = underWay[fingerprint]
            // Under way to the store, or in it already.
            guard operation?.approve ?? set.contains(fingerprint) else { continue }
            guard now else {
                queued.append(fingerprint)
                continue
            }
            do {
                try approvalStore.revoke(fingerprint)
                set.remove(fingerprint)
            } catch {
                dexLog("Dexterity: an approval could not be withdrawn: \(error)")
            }
        }
        if storedApprovals.isReadable { storedApprovals = .loaded(set) }
        queueApprovals(queued, approve: false)
        if sessionApprovals.isEmpty { approvalWriteProblem = nil }
        updateGate()
    }

    // MARK: - Modules

    private func startEnabledModules() {
        for module in modules where isEnabled(module) {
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
            continuous: ModuleContext.ContinuousHandler(
                begin: { [weak self] trigger, device in self?.beginContinuous(trigger, device: device) ?? false },
                changed: { [weak self] device, progress in self?.slider.changed(device: device, progress: progress) },
                ended: { [weak self] device, reason in self?.slider.end(device: device, reason: reason) }
            ),
            explained: ModuleContext.ExplainedHandler(
                fire: { [weak self] trigger in
                    self?.fire(trigger, reportUnmatched: true, explain: true) ?? Fired(accepted: false, outcome: .unexplained)
                },
                begin: { [weak self] trigger, device in
                    self?.beginContinuous(trigger, device: device, explain: true) ?? Fired(accepted: false, outcome: .unexplained)
                }
            ),
            mayWaitForDoubleTap: { [weak self] trigger in self?.mayWaitForDoubleTap(trigger) ?? false },
            clicks: ModuleContext.ClickHandler(down: { [weak self] trigger, windows, explain in
                self?.clickDown(trigger, windows: windows, explain: explain)
                    ?? ClickDecision(plan: .pass, outcome: .unexplained)
            }),
            shapeRecorded: { [weak self] result, number in
                DispatchQueue.main.async { self?.shapeWasRecorded(result, number: number) }
            },
            shapeLive: { [weak self] live, number in
                self?.shapeLiveFeed.post(live, number: number)
            },
            statusChanged: { [weak self] in
                DispatchQueue.main.async { self?.refreshStatus() }
            }
        )
        context.userPressedKey = { [weak self] in self?.macros.userPressed() }
        context.keyTapFailed = { [weak self] in
            self?.macros.stop(.keyboardStopped)
            self?.macroRecording.end(.tapFailed)
        }
        context.swallowsTypedKey = { [weak self] in self?.slider.swallowTypedKey() ?? false }
        context.keysMayWait = { [weak self] in self?.keysMayWait() ?? false }
        context.sequenceHint = { [weak self] content in self?.sequenceHintFeed.post(content) }
        context.pointerIsHeld = { [weak self] in self?.slider.isHoldingPointer ?? false }
        context.layerSign = { [weak self] key in self?.layerSignFeed.post(key) }
        context.protectedApp = { [weak self] in self?.protectedApp() }
        context.protectedKeys = { [weak self] in self?.protectedKeys.value ?? .ansi }
        context.quitHint = { [weak self] hint in self?.quitHintFeed.post(hint) }
        context.frontBundleID = { [weak self] in self?.frontApp.bundleID.value }
        context.layouts = layoutsHost()
        context.menuShortcuts = menuShortcutsHost()
        context.keepAwake = KeepAwakeHost(holdURL: store.keepAwakeHoldURL, changed: { [weak self] in
            self?.keepAwakeRevision += 1
            self?.refreshStatus()
        })
        context.macLoad = macLoadHost()
        context.fans = FansHost(onScreen: fansOnScreen, asleep: macAsleep, controlAsleep: systemAsleep || sessionInactive, changed: { [weak self] in
            guard let self else { return }
            // The menu's card shows the profile and Boost.
            if self.lastFanStatus != self.fansModule?.status {
                self.lastFanStatus = self.fansModule?.status
                self.refreshStatus()
            }
            self.onFans?(self.fansState())
        })
        context.typingEnvironment = { [weak self] in self?.typingEnvironment() ?? TypingEnvironment() }
        context.touchRules = { [weak self] in self?.touchRules() }
        context.keyTriggerSession = { [weak self] in self?.keyTriggerSession() ?? KeyEngine.KeyTriggerSession() }
        let gate = self.gate.value
        module.snippetsDidChange(snippetFile.used.filter { $0.isArmable && gate.allows(snippetPrints.of($0)) })
        if !module.start(context: context) {
            dexLog("Dexterity: module \(module.id) did not start; missing: \(module.missingPermissions.map(\.rawValue))")
        }
        // The keyboard module has a new tap to hand the events on.
        (module as? KeyTapModule)?.observeKeys(keyObserver)
    }

    /// Stops a running module. One that follows a slide ends it first. The keyboard module's key tap is what stops a typed
    /// key while Command is held for the app switcher (#90), so it goes last: first no switch of apps may begin, then the
    /// slide ends, then the Command key is waited for (bounded), then the tap stops. Main thread; waits for no lock.
    private func stopModule(_ module: DexterityModule) {
        if module is KeyTapModule {
            endMacroRecording(.keyboardStopped)
            macros.stop(.keyboardStopped)
            endCleaning(.stopped)
            closeSnippetMenu()
            closeMenuShortcuts()
            keyTapStopping.set(true)
            slider.endAll()
            slider.waitForKeys()
        } else if module is TouchSourceModule {
            slider.endAll()
        }
        module.stop()
        if module is KeyTapModule { keyTapStopping.set(false) }
    }

    private func updateActionHandlers() {
        // The engine's own first: the panel of snippets is the engine's, not a module's.
        var handlers: [ActionHandler] = [SpaceActionHandler { [weak self] command in
            DispatchQueue.main.async { self?.goToSpace(next: command == .nextSpace) }
        }, WindowLayoutActionHandler { [weak self] name in
            DispatchQueue.main.async { self?.restoreWindowLayout(name) }
        }, EngineCommandHandler(.toggleMicrophone) { [weak self] in
            DispatchQueue.main.async { self?.toggleMicrophone() }
        }, EngineCommandHandler(.screenshotToClipboard) { [weak self] in
            self?.capture(.screenshotToClipboard)
        }, EngineCommandHandler(.screenshotToFile) { [weak self] in
            self?.capture(.screenshotToFile)
        }, EngineCommandHandler(.recordScreen) { [weak self] in
            self?.capture(.recordScreen)
        }, EngineCommandHandler(.copyTextFromScreen) { [weak self] in
            self?.capture(.copyTextFromScreen)
        }, EngineCommandHandler(.pickColor) { [weak self] in
            self?.capture(.pickColor)
        }, EngineCommandHandler(.showRadialMenu) { [weak self] in
            DispatchQueue.main.async { self?.showRadialMenu() }
        }, EngineCommandHandler(.cleanLink) { [weak self] in
            DispatchQueue.main.async { self?.cleanCopiedLink() }
        }, SnippetMenuActionHandler { [weak self] in
            DispatchQueue.main.async { self?.showSnippetMenu() }
        }]
        for command in [SystemCommand.finderCut, .finderPaste, .finderNewFile] {
            handlers.append(EngineCommandHandler(command) { [weak self] in
                self?.finderQueue.async { self?.finderAction(command) }
            })
        }
        for command in SystemCommand.allCases {
            guard let utility = command.utility else { continue }
            handlers.append(EngineCommandHandler(command) { [weak self] in
                DispatchQueue.main.async { self?.onUtility?(utility) }
            })
        }
        handlers.append(MenuShortcutsActionHandler { [weak self] in
            DispatchQueue.main.async { self?.showMenuShortcuts() }
        })
        handlers.append(CleaningActionHandler { [weak self] in
            // Waited for, so the actions that follow in the same rule come after the lock has begun.
            onMain { _ = self?.startCleaningLock() }
        })
        handlers.append(KeepAwakeActionHandler { [weak self] request in
            // Waited for, so the actions that follow in the same rule come after it.
            onMain { self?.performKeepAwake(request) }
        })
        handlers.append(LayoutActionHandler { [weak self] target in
            // Waited for, so the actions that follow in the same rule see the new layout.
            onMain { self?.switchLayout(target) }
        })
        // Before the built-in system commands: these three are done here.
        handlers.append(FanActionHandler { [weak self] command in
            onMain { self?.performFanCommand(command) }
        })
        handlers.append(QuickActionHandler { [weak self] command in
            // Waited for, so the actions that follow in the same rule come after it has begun.
            onMain { self?.performQuickRule(command) }
        })
        handlers += dependencies.makeActionHandlers { [weak self] text in self?.onShowHUD?(text) }
        for module in modules where module.isRunning {
            handlers += module.actionHandlers
        }
        executor.setHandlers(handlers)
    }

    private func info(for module: DexterityModule) -> ModuleInfo {
        ModuleInfo(
            id: module.id,
            title: module.title,
            enabled: isEnabled(module),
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
            guard self.dependencies.isAccessibilityTrusted() else {
                // Allowed for single apps meanwhile (#156): the app says which step is missing.
                if self.dependencies.readAccessibility() != self.status.accessibility { self.refreshStatus() }
                return
            }
            timer.invalidate()
            // Start the modules that were waiting for Accessibility.
            for module in self.modules where !module.isRunning && self.isEnabled(module) {
                self.startModule(module)
            }
            self.rebuildIndex()
            self.updateTouchVisualizer()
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
        var changed = settings
        changed.launchAtLoginDefaultApplied = true
        if store.save(changed) { settings = changed }
    }

    /// Why the key remaps are not all on (#67), as the menu says it. Main thread.
    private func setKeyRemapProblem(_ problem: HIDRemapProblem?) {
        let text: String?
        switch problem {
        case nil:
            text = nil
        case .unreadable:
            text = Loc.string("Key remaps are off: Dexterity could not read the keys other apps have remapped, and will not replace them.", comment: "Menu: shown when the key mapping that is on cannot be read (hidutil failed), so Dexterity changed nothing.")
        case .someKeyboardsSkipped:
            text = Loc.string("Key remaps are off on some keyboards: Dexterity cannot tell them from other keyboards that have different remaps.", comment: "Menu: shown when a key remap was not applied to a keyboard because it cannot be told apart from another keyboard of the same kind that has different remaps from another app.")
        case .notApplied:
            text = Loc.string("Key remaps could not be applied.", comment: "Menu: shown when Dexterity's key remaps could not be switched on.")
        case .conflicts(let usages):
            let keys = usages.map { HIDKeyRemap.displayName(usage: $0) }.joined(separator: ", ")
            text = Loc.format("Another app already remaps these keys, so Dexterity left them alone: %@", keys, comment: "Menu: shown when a key remap of Dexterity was not applied because another app (for example BetterDisplay) already maps the same key. %@ is the list of keys, such as “⇪, F5”.")
        }
        guard status.keyRemapProblem != text else { return }
        status.keyRemapProblem = text
        publish()
    }

    private var windowDrag: WindowDragController?
    private var dockPreviews: DockPreviewController?
    /// The pictures of an app's windows (ADR-0066 point 7): what to draw, nil takes them away. Main thread. Titles and pictures
    /// go to the panel only.
    public var onDockPreview: ((DockPreviewPanelState?) -> Void)?

    public func pickDockPreview(_ id: UInt32) { dockPreviews?.pick(id) }
    public func pointerOverDockPreview(_ inside: Bool) { dockPreviews?.pointerOverPanel(inside) }

    private func updateDockPreviews() {
        let wanted = windowsModule?.isRunning == true && windowSettings().dockPreviews
        if dockPreviews == nil {
            guard wanted else { return }
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps
            dockPreviews = DockPreviewController(
                system: dependencies.dockPreviews, pointer: dependencies.pointerMovements(),
                mayShow: { !paused.value && !asleep.value }, excluded: { excluded.value },
                show: { [weak self] state in self?.onDockPreview?(state) })
        }
        dockPreviews?.configure(enabled: wanted)
    }

    /// Moving windows by dragging (ADR-0066): on while the module "Windows" runs and keys are chosen.
    private func updateWindowDrag() {
        let keys = windowsModule?.isRunning == true ? windowSettings().drag : []
        let green = windowsModule?.isRunning == true && windowSettings().greenFills
        let dock = windowsModule?.isRunning == true && windowSettings().dockMinimizes
        if windowDrag == nil {
            if keys.isEmpty && !green && !dock { return }
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps, ownUI = self.ownUI
            windowDrag = WindowDragController(tap: dependencies.windowDragTap(), windows: dependencies.dragWindows, environment: .init(
                mayDrag: { !paused.value && !asleep.value }, excluded: { excluded.value }, ownUI: { ownUI.value },
                fill: { [weak self] window in
                    let (displays, settings) = DispatchQueue.main.sync {
                        (self?.dependencies.displays() ?? SnapGeometry.Displays(screens: [], main: nil), self?.windowSettings() ?? WindowSettings())
                    }
                    guard let frame = SnapGeometry.targetFrame(for: .maximize, window: window.frame, displays: displays,
                                                               settings: settings) else { return }
                    window.move(to: frame.origin)
                    window.resize(to: frame.size)
                    window.move(to: frame.origin)
                }))
        }
        windowDrag?.configure(keys: keys, greenFills: green, minimizes: dock)
    }

    // MARK: - The mouse (ADR-0067)

    private var scrollTap: ScrollTapping?
    private let scrollSettings = Atomic(ScrollSettings())
    private var lastZoom = 0.0

    private var mouseModule: MouseModule? { modules.lazy.compactMap { $0 as? MouseModule }.first }

    private func saveScrollSettings(_ asked: ScrollSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the mouse settings.", comment: "Error when saving the settings of the feature Mouse."))
        guard let module = mouseModule else { return failed }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        refreshStatus()
        return .ok
    }

    private func savePointerSettings(_ asked: PointerSettings) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the mouse settings.", comment: "Error when saving the settings of the feature Mouse."))
        guard let module = mouseModule else { return failed }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        asked.write(into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        refreshStatus()
        updatePointerSpeed()
        updateScreenEdges()
        return .ok
    }

    /// The mice have the chosen speed only while the module runs; hidutil is run only when that changes.
    private func updatePointerSpeed() {
        let saved = moduleSettings[MouseModule.moduleID].map(PointerSettings.init(settings:)) ?? PointerSettings()
        let wanted = mouseModule?.isRunning == true ? saved : PointerSettings()
        guard wanted != pointerWanted else { return }
        pointerWanted = wanted
        pointerCount = nil
        pointerSpeed.apply(wanted)
        dependencies.pointerDevices.watch(wanted.changesSomething)
    }

    /// A device arrived: once they have stopped arriving, the values are set again.
    private func pointerDeviceArrived() {
        pointerArrivals += 1
        let latest = pointerArrivals
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, latest == self.pointerArrivals, self.pointerWanted.changesSomething else { return }
            self.pointerSpeed.apply(self.pointerWanted)
        }
    }

    /// The wheel's tap exists only while the module runs and something is to be changed.
    private func updateScrollTap() {
        let settings = moduleSettings[MouseModule.moduleID].map(ScrollSettings.init(settings:)) ?? ScrollSettings()
        scrollSettings.set(settings)
        let wanted = mouseModule?.isRunning == true && settings != ScrollSettings()
        if wanted, scrollTap == nil {
            let tap = dependencies.scrollTap()
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps, ownUI = self.ownUI
            let front = frontApp.bundleID, current = scrollSettings, ownID = ownBundleID
            let scroller = SmoothScroller(tap: tap, now: dependencies.monotonicNow, front: {
                paused.value || asleep.value ? nil : front.value
            })
            tap.onPress = { scroller.end() }
            tap.onStep = { [weak self] step in
                // Unknown, paused or Dexterity's own: the wheel is macOS's.
                let settings = current.value
                if paused.value || asleep.value || ownUI.value.covers(step.windows) || front.value == ownID
                    || excluded.value.contains(front.value ?? "") || settings.excludedApps.contains(front.value ?? "") {
                    scroller.end()
                    return .pass
                }
                let change = settings.change(vertical: step.vertical, held: step.held)
                if case .zoom(let into) = change { DispatchQueue.main.async { self?.zoom(into: into) } }
                guard settings.smooth, front.value != nil else { return change }
                var factor = 1.0, sideways = false, held = step.held
                switch change {
                case .zoom, .taken: return change
                case .pass: break
                case .scroll(let times, let turned, let drop):
                    (factor, sideways) = (times, turned)
                    if let drop { held.remove(drop) }
                }
                let (x, y) = (step.pointsX * factor, step.pointsY * factor)
                scroller.add(x: sideways ? y : x, y: sideways ? x : y, held: held)
                return .taken
            }
            if inputThread.performSync({ tap.start(on: CFRunLoopGetCurrent()) }) { scrollTap = tap }
        } else if !wanted, let tap = scrollTap {
            inputThread.performSync { tap.onPress?(); tap.stop() }
            scrollTap = nil
        }
    }

    private var buttons: MouseButtonController?

    /// The buttons' tap exists only while the module runs and a rule starts from a button.
    private func updateButtonTap() {
        let wanted = mouseModule?.isRunning == true && index.value.activeTriggers.contains {
            if case .mouseButton = $0 { return true } else { return false }
        }
        if wanted, buttons == nil {
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps, ownUI = self.ownUI
            let front = frontApp.bundleID, ownID = ownBundleID, index = self.index
            let controller = MouseButtonController(tap: dependencies.buttonTap(), now: dependencies.monotonicNow, wanted: { [weak self] event in
                // Unknown, paused or Dexterity's own: the button is the app's.
                guard let self, !paused.value, !asleep.value, !ownUI.value.covers(event.windows), front.value != ownID,
                      !excluded.value.contains(front.value ?? "") else { return [] }
                let rules = index.value, context = self.ruleContext()
                let keys = event.held.isEmpty ? nil : ModifierKeys(Array(event.held))
                return Set(MousePress.allCases.filter {
                    rules.match(.mouseButton(button: event.button, press: $0, modifiers: keys), in: context) != nil
                })
            }, fire: { [weak self] trigger in
                _ = self?.fire(trigger, reportUnmatched: false)
            })
            if inputThread.performSync({ controller.start() }) { buttons = controller }
        } else if let controller = buttons {
            if !wanted {
                inputThread.performSync { controller.stop() }
                buttons = nil
            } else if paused.value || asleep.value {
                inputThread.performSync { controller.end() }
            }
        }
    }

    private var systemEvents: SystemEventSource?
    private var watchedEvents: [SystemEventKind: Set<String>] = [:]
    private var eventsRun: [String: TimeInterval] = [:]

    /// The Mac is listened to only while a rule starts from something that happens on it, and only for that (ADR-0071).
    private func updateSystemEvents() {
        var wanted: [SystemEventKind: Set<String>] = [:]
        for case .systemEvent(let kind, let detail) in index.value.activeTriggers {
            wanted[kind, default: []].formUnion(kind.needsDetail ? [detail ?? ""] : [])
        }
        guard wanted != watchedEvents else { return }
        watchedEvents = wanted
        if wanted.isEmpty {
            systemEvents?.watch([:])
            systemEvents = nil
            return
        }
        if systemEvents == nil {
            let source = dependencies.systemEvents()
            source.onEvent = { [weak self] kind, app in self?.systemEvent(kind, app: app) }
            systemEvents = source
        }
        systemEvents?.watch(wanted)
    }

    private func systemEvent(_ kind: SystemEventKind, app: String?) {
        // The Mac says it woke before the screen is ready, and before the engine knows it is awake.
        if kind == .wake {
            DispatchQueue.main.asyncAfter(deadline: .now() + dependencies.wakeRuleDelay) { [weak self] in self?.runSystemEvent(kind, app: app) }
        } else {
            runSystemEvent(kind, app: app)
        }
    }

    private func runSystemEvent(_ kind: SystemEventKind, app: String?) {
        // Nothing while asleep or in an excluded app; an event is not something to record as a trigger.
        guard systemEvents != nil, !asleep.value, !excludedApps.value.contains(frontApp.bundleID.value ?? "") else { return }
        if case .recording = triggerRecording.state { return }
        // The same event runs at most once in two seconds, so that a rule that causes it cannot spin.
        let key = kind.rawValue + " " + (app ?? "")
        let now = dependencies.monotonicNow()
        if let last = eventsRun[key], now - last < 2 { return }
        eventsRun[key] = now
        _ = fire(.systemEvent(kind: kind, app: kind.needsDetail ? app : nil), reportUnmatched: false)
    }

    private var screenEdges: ScreenEdgeController?

    /// The pointer is listened to only while the module runs and a rule starts from a corner or an edge.
    private func updateScreenEdges() {
        let wanted = mouseModule?.isRunning == true && index.value.activeTriggers.contains {
            if case .screenEdge = $0 { return true } else { return false }
        }
        if wanted, screenEdges == nil {
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps, ownUI = self.ownUI
            let front = frontApp.bundleID, ownID = ownBundleID
            let controller = ScreenEdgeController(listener: dependencies.pointerListener(), now: dependencies.monotonicNow, mayRun: { event in
                !paused.value && !asleep.value && !ownUI.value.covers(event.windows) && front.value != ownID
                    && !excluded.value.contains(front.value ?? "")
            }, fire: { [weak self] trigger in
                _ = self?.fire(trigger, reportUnmatched: false)
            })
            if inputThread.performSync({ controller.start() }) { screenEdges = controller }
        } else if let controller = screenEdges {
            if !wanted {
                inputThread.performSync { controller.stop() }
                screenEdges = nil
            } else if paused.value || asleep.value {
                inputThread.performSync { controller.end() }
            }
        }
        if let controller = screenEdges {
            let rest = (moduleSettings[MouseModule.moduleID].map(PointerSettings.init(settings:)) ?? PointerSettings()).edgeRest
            inputThread.performSync { controller.restTime = rest }
        }
    }

    /// ⌘+ or ⌘−, at most ten a second.
    private func zoom(into: Bool) {
        let now = dependencies.monotonicNow()
        guard now - lastZoom >= 0.1 else { return }
        lastZoom = now
        _ = dependencies.keySender.press(KeyCombo(key: into ? "=" : "-", modifiers: [.cmd]))
    }

    /// Main thread. Says which way it went, so a muted microphone is never a surprise.
    private func capture(_ command: SystemCommand) {
        DispatchQueue.main.async { [weak self] in
            self?.dependencies.captureScreen(command) { self?.onShowHUD?($0) }
        }
    }

    private func toggleMicrophone() {
        switch dependencies.toggleMicrophone() {
        case true?: onShowHUD?(Loc.string("Microphone off", comment: "Shown after a rule muted the microphone."))
        case false?: onShowHUD?(Loc.string("Microphone on", comment: "Shown after a rule unmuted the microphone."))
        case nil: onShowHUD?(Loc.string("This microphone cannot be muted", comment: "Shown when a rule could not mute or unmute the microphone."))
        }
    }

    /// Main thread. The clipboard is read only now, at the user's own action, and written only if there was something to
    /// take off. The link is never logged.
    private func cleanCopiedLink() {
        let clipboard = dependencies.clipboard
        if let clean = LinkCleaner.clean(clipboard.text()), clipboard.copy(clean) {
            onShowHUD?(Loc.string("Tracking removed from the link", comment: "Shown after the copied link was cleaned."))
        } else {
            onShowHUD?(Loc.string("No tracking to remove", comment: "Shown when the clipboard holds no link with tracking."))
        }
    }

    // MARK: - Spaces (ADR-0066 point 8)

    /// Main thread. Presses the user's own macOS shortcut; says so if it is switched off. Nothing is written.
    private func goToSpace(next: Bool) {
        let preferences = dependencies.systemPreferences.values(domain: SystemShortcutMap.domain, keys: [SystemShortcutMap.key])
        let shortcuts = SystemShortcutMap.parse(preferences?[SystemShortcutMap.key], macOSMajor: dependencies.macOSMajorVersion())
        guard let combo = SystemShortcutMap.spaceShortcut(next: next, in: shortcuts) else {
            onShowHUD?(Loc.string("Turn on “Move left or right a space” in System Settings → Keyboard → Keyboard Shortcuts → Mission Control.", comment: "Shown when a rule should go to another desktop and macOS's shortcut for it is off. Use macOS's own names."))
            return
        }
        _ = dependencies.keySender.press(combo)
    }

    // MARK: - Finder (ADR-0075)

    /// Asks the front app and Finder: never on main. Also what keeps `finderCut` to one thread.
    private let finderQueue = DispatchQueue(label: "app.dexterity.finder", qos: .userInitiated)
    private var finderCut = FinderCut()

    private func finderAction(_ command: SystemCommand) {
        let finder = dependencies.finder
        let inList = FinderCut.appliesTo(bundleID: finder.frontBundleID(), editingText: finder.editingText())
        switch command {
        case .finderCut:
            // Anywhere else the key does what it always does.
            guard inList else {
                _ = dependencies.keySender.press(KeyCombo(key: "x", modifiers: [.cmd]))
                return
            }
            let before = finder.changeCount()
            guard dependencies.keySender.press(KeyCombo(key: "c", modifiers: [.cmd])) else { return }
            var after = before
            // Finder answers the key a moment later.
            for _ in 0..<50 where after == before {
                Thread.sleep(forTimeInterval: 0.01)
                after = finder.changeCount()
            }
            finderCut.copied(before: before, after: after)
        case .finderPaste:
            _ = dependencies.keySender.press(inList ? finderCut.paste(changeCount: finder.changeCount())
                                                    : KeyCombo(key: "v", modifiers: [.cmd]))
        default:
            if !finder.newTextFile() {
                DispatchQueue.main.async { [weak self] in
                    self?.onShowHUD?(Loc.string("Finder did not make the file", comment: "Shown when a new file could not be made in the Finder folder."))
                }
            }
        }
    }

    // MARK: - Window layouts (ADR-0066 point 5)

    /// Where windows are read and moved for layouts: never on main, the apps may be slow to answer.
    private let layoutQueue = DispatchQueue(label: "app.dexterity.window-layouts", qos: .userInitiated)

    private func windowLayouts() -> [WindowLayout] {
        moduleSettings["windows"].map(WindowLayout.read(settings:)) ?? []
    }

    private static func layoutDisplays(_ displays: SnapGeometry.Displays) -> [WindowLayout.Display] {
        displays.screens.map {
            WindowLayout.Display(frame: SnapGeometry.axRect(fromCocoa: $0.frame, primaryHeight: displays.primaryHeight),
                                 visible: SnapGeometry.axRect(fromCocoa: $0.visibleFrame, primaryHeight: displays.primaryHeight))
        }
    }

    private func saveWindowLayout(_ asked: String) -> CommandResult {
        let name = WindowLayout.cleaned(asked)
        let failed = CommandResult.failed(message: Loc.string("Could not save the layout. Check that windows are open and that Dexterity has the Accessibility permission.", comment: "Error when saving a window layout."))
        var layouts = windowLayouts()
        guard !name.isEmpty, windowsModule?.isRunning == true,
              layouts.contains(where: { $0.name == name }) || layouts.count < WindowLayout.most else { return failed }
        let displays = Self.layoutDisplays(dependencies.displays())
        let windows = dependencies.dragWindows
        // The user asked and waits: each app answers within its time limit.
        let open = layoutQueue.sync { windows.all().map { (app: $0.bundleID ?? "", frame: $0.frame) } }
        var layout = WindowLayout.capture(name: name, windows: open.filter { !$0.app.isEmpty }, displays: displays)
        guard !layout.windows.isEmpty else { return failed }
        if let index = layouts.firstIndex(where: { $0.name == name }) {
            layout.automatic = layouts[index].automatic
            layout.opens = layouts[index].opens
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
        return writeWindowLayouts(layouts)
    }

    private func writeWindowLayouts(_ layouts: [WindowLayout]) -> CommandResult {
        let failed = CommandResult.failed(message: Loc.string("Could not save the window settings.", comment: "Error when saving the settings of the feature Windows."))
        guard let module = windowsModule else { return failed }
        let url = store.modulesDirectory.appendingPathComponent("\(module.id).json")
        if store.hasChangedOnDisk(url) {
            reload()
            return failed
        }
        var settings = moduleSettings[module.id] ?? ModuleSettings(enabled: module.enabledByDefault)
        WindowLayout.write(layouts, into: &settings)
        guard store.save(settings, id: module.id) else { return failed }
        moduleSettings[module.id] = settings
        return .ok
    }

    /// Main thread. Puts the open windows where the layout has them; does nothing while the module is off or paused.
    private func restoreWindowLayout(_ name: String, openApps: Bool = true) {
        guard windowsModule?.isRunning == true, !paused.value, !asleep.value,
              let layout = windowLayouts().first(where: { $0.name == name }) else { return }
        let displays = Self.layoutDisplays(dependencies.displays())
        let windows = dependencies.dragWindows, paused = self.paused, asleep = self.asleep, excluded = excludedApps.value
        layoutQueue.async { [weak self] in
            let open = windows.all().filter { !excluded.contains($0.bundleID ?? "") }
            if openApps, layout.opens == true {
                let missing = layout.missingApps(from: open.map { $0.bundleID ?? "" }).filter { !excluded.contains($0) }
                DispatchQueue.main.async { self?.openForLayout(missing, name: name) }
            }
            for placement in layout.placements(for: open.map { $0.bundleID ?? "" }, displays: displays) {
                if paused.value || asleep.value { return }
                let window = open[placement.window]
                window.move(to: placement.frame.origin)
                window.resize(to: placement.frame.size)
                window.move(to: placement.frame.origin)
            }
        }
    }

    /// Opens the apps a layout misses, and puts it back again as their windows appear.
    private func openForLayout(_ apps: [String], name: String) {
        guard windowsModule?.isRunning == true, !paused.value, !asleep.value else { return }
        let opened = apps.map(dependencies.openAppIfNotRunning).contains(true)
        guard opened else { return }
        for delay in dependencies.layoutRetryDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.restoreWindowLayout(name, openApps: false)
            }
        }
    }

    /// Waits for a restore under way. Tests only.
    func flushWindowLayouts() { layoutQueue.sync {} }

    private var displayChange: DispatchWorkItem?

    /// Displays were connected or taken away: the first automatic layout saved with exactly these is put back, once they
    /// have settled.
    func displaysChanged() {
        displayChange?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let displays = Self.layoutDisplays(self.dependencies.displays())
            if let layout = self.windowLayouts().first(where: { $0.automatic && $0.matches(displays) }) {
                self.restoreWindowLayout(layout.name)
            }
        }
        displayChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private var screenObserver: NSObjectProtocol?
    private var switcher: WindowSwitcherController?

    /// The switcher of windows (ADR-0066): on while the module runs and a shortcut is chosen.
    private func updateSwitcher() {
        let shortcut = windowsModule?.isRunning == true ? windowSettings().switcher : .off
        if switcher == nil {
            if shortcut == .off { return }
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps, front = frontApp.bundleID
            let held = dependencies.switcherHeld, secure = dependencies.secureInputIsOn
            switcher = WindowSwitcherController(tap: dependencies.switcherTap(), windows: dependencies.switcherWindows(), environment: .init(
                mayOpen: { !paused.value && !asleep.value && !excluded.value.contains(front.value ?? "") && !secure() },
                frontAppOnly: { [weak self] in DispatchQueue.main.sync { self?.windowSettings().switcherFrontApp ?? false } },
                panel: { [weak self] state in DispatchQueue.main.async { self?.onWindowSwitch?(state) } },
                held: held))
        }
        switcher?.configure(shortcut)
    }

    private var edgeSnap: EdgeSnapController?

    /// Dragging to an edge (ADR-0066): on while the module runs, it is switched on and macOS does not tile by itself.
    private func updateEdgeSnap() {
        let enabled = windowsModule?.isRunning == true && windowSettings().edges && !dependencies.macOSTilesByDrag()
        if edgeSnap == nil {
            if !enabled { return }
            let paused = self.paused, asleep = self.asleep, excluded = excludedApps, ownUI = self.ownUI
            let tap = dependencies.windowDragTap()
            edgeSnap = EdgeSnapController(tap: tap, windows: dependencies.dragWindows, environment: .init(
                allowed: { !paused.value && !asleep.value }, excluded: { excluded.value }, ownUI: { ownUI.value },
                displays: { [weak self] in DispatchQueue.main.sync { self?.dependencies.displays() ?? SnapGeometry.Displays(screens: [], main: nil) } },
                settings: { [weak self] in DispatchQueue.main.sync { self?.windowSettings() ?? WindowSettings() } },
                preview: { [weak self] frame in DispatchQueue.main.async { self?.onSnapPreview?(frame) } }))
        }
        edgeSnap?.configure(enabled: enabled)
    }

    private func refreshStatus() {
        updateWindowDrag()
        updateDockPreviews()
        updateEdgeSnap()
        updateSwitcher()
        updateScrollTap()
        updatePointerSpeed()
        updateButtonTap()
        updateScreenEdges()
        updateSystemEvents()
        updateStatusFields()
        publish()
    }

    private func updateStatusFields() {
        // The user's Pause: a step of the gesture check holds rules back without it (#79).
        status.paused = userPaused
        status.rulesHeldByGestureCheck = gestureCheckHoldsRules
        status.shapesRevision = shapesRevision
        status.keyRemapsRevision = keyRemapsRevision
        status.variablesOn = variables.snapshot().active.count
        status.snippetsRevision = snippetsRevision
        status.keepAwake = keepAwakeModule.flatMap { $0.isRunning ? $0.status : nil }
        status.keepAwakeRevision = keepAwakeRevision
        status.fans = fansModule?.status
        status.macLoadRevision = macLoadRevision
        status.quickActionsRevision = quickActionsRevision
        let access = dependencies.readAccessibility()
        status.accessibility = access
        status.accessibilityGranted = access == .all
        status.trackpadDevices = trackpad?.deviceCount ?? 0
        // Trackpad settings, read on main, here only (start, reload, every refresh), never per event.
        let preferences = dependencies.systemPreferences.trackpadPreferences()
        status.forceClick = forceClickAvailability(preferences)
        let buttonless = SystemGestureMap.clicksWithoutTheButton(preferences)
        clicksWithoutTheButton.set(buttonless)
        status.clicksWithoutTheButton = buttonless
        status.keyboardTapActive = keyboard?.tapActive ?? false
        status.launchAtLogin = loginItem.state
    }

    private func publish() {
        onStatusChange?(status)
    }

    /// Whether a Force Click can happen (#56), for the rule editor: from the devices present and the Trackpad
    /// settings (read-only, on each status refresh, never per event). nil without a trackpad module.
    private func forceClickAvailability(_ preferences: TrackpadPreferences) -> ForceClickAvailability? {
        guard trackpad != nil else { return nil }
        let suppressed = SystemGestureMap.forceClickSuppressed(preferences)
        return ForceClickAvailability.decide(devices: trackpad?.devices ?? [], forceSuppressed: suppressed)
    }
}
