import XCTest
import DexterityCore
@testable import DexterityEngine

/// A fresh config folder in the temp directory. Never the real ~/Library/Application Support/Dexterity.
func makeTempRoot() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("DexterityEngineTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A clock that moves only when a test moves it. Used on the main thread only.
final class TestClock {
    private(set) var now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func advance(_ seconds: TimeInterval) {
        now += seconds
    }
}

/// A store in a temp folder on a test clock. While the clock stands still, every file event counts as
/// our own write, however late it arrives; advance the clock past the quiet period for outside edits.
func makeStore(root: URL, clock: TestClock) -> ConfigFolderStore {
    ConfigFolderStore(root: root, quietPeriod: 1.0, debounce: 0.05, now: { clock.now })
}

func writeText(_ text: String, to url: URL) throws {
    try Data(text.utf8).write(to: url, options: .atomic)
}

/// Collects actions instead of performing them. Called on the actions queue.
final class RecordingActionHandler: ActionHandler {
    private let lock = NSLock()
    private var storage: [Action] = []
    private var waiters: [(Action, XCTestExpectation)] = []

    var performed: [Action] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    /// Returns what was performed so far and forgets it.
    func take() -> [Action] {
        lock.lock()
        defer { lock.unlock() }
        let taken = storage
        storage = []
        return taken
    }

    /// An expectation fulfilled when `action` is performed.
    func expectation(for action: Action, in testCase: XCTestCase) -> XCTestExpectation {
        let expectation = testCase.expectation(description: "performed \(action.title)")
        lock.lock()
        waiters.append((action, expectation))
        lock.unlock()
        return expectation
    }

    func handles(_ action: Action) -> Bool { true }

    func perform(_ action: Action) {
        lock.lock()
        storage.append(action)
        let matched = waiters.filter { $0.0 == action }.map(\.1)
        waiters.removeAll { $0.0 == action }
        lock.unlock()
        matched.forEach { $0.fulfill() }
    }
}

/// A module that holds no hooks, threads or devices. Remembers what the engine told it.
class FakeModule: DexterityModule {
    let id: String
    let title: String
    let requiredPermissions: [Permission] = []
    private(set) var isRunning = false
    private(set) var context: ModuleContext?
    private(set) var startCount = 0
    private(set) var lastIndex: RuleIndex?
    private(set) var lastSettings: AppSettings?

    init(id: String) {
        self.id = id
        self.title = id.capitalized
    }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        startCount += 1
        isRunning = true
        return true
    }

    func stop() {
        isRunning = false
    }

    /// Every index the module was given, in order.
    private(set) var indexHistory: [RuleIndex] = []

    /// Every library of known shapes the engine handed over, in order (ADR-0046).
    private(set) var shapeHistory: [ShapeLibrary] = []
    func shapesDidChange(_ library: ShapeLibrary) { shapeHistory.append(library) }

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {
        indexHistory.append(index)
        lastIndex = index
        lastSettings = settings
    }
}

final class FakeTrackpadModule: FakeModule, TouchSourceModule {
    var deviceCount = 2
    private(set) var recordingLabel: String??
    private(set) var restartCount = 0
    /// What `stopRecording` returns.
    var recordingToReturn: TouchRecording?

    init() { super.init(id: "trackpad") }

    func startRecording(label: String?) { recordingLabel = .some(label) }
    func stopRecording() -> TouchRecording? { recordingToReturn }
    func restartDevices() { restartCount += 1 }
    /// How often the engine dropped the taps waiting for a second one (#55).
    private(set) var dropWaitingTapsCount = 0
    /// At each drop: whether a 2-finger tap could have begun to wait right then. The engine must already
    /// say no, or a tap could begin to wait just after the drop (#55 review).
    private(set) var mayWaitAtDrop: [Bool] = []
    func dropWaitingTaps() {
        dropWaitingTapsCount += 1
        mayWaitAtDrop.append(context?.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2)) ?? false)
    }

    /// Whether the engine asked for the recordable set to be armed (#5).
    private(set) var recordingTriggers = false
    func setTriggerRecording(_ active: Bool) { recordingTriggers = active }

    /// The touch visualizer's feed the engine handed over (#54): nil when none, as the real module ignores
    /// it while stopped.
    private(set) var touchObserver: TouchObserving?
    /// Every call, in order: true for a feed, false for nil.
    private(set) var touchObserverCalls: [Bool] = []
    func setTouchObserver(_ feed: TouchObserving?) {
        touchObserverCalls.append(feed != nil)
        touchObserver = isRunning ? feed : nil
    }

    /// Trackpads present, for whether a Force Click can happen (#56).
    var devices: [TouchDevice] = []
    /// How often the engine took the click tap away (Quit, #56), and whether the module was still running then.
    private(set) var releaseMouseTapCalls: [Bool] = []
    func releaseMouseTap() { releaseMouseTapCalls.append(isRunning) }

    /// What a step of the gesture check arms in the visualizer's check (#79): every call, in order.
    private(set) var checkTriggerCalls: [Set<Trigger>] = []
    var checkTriggers: Set<Trigger> { checkTriggerCalls.last ?? [] }
    func setCheckTriggers(_ triggers: Set<Trigger>) { checkTriggerCalls.append(triggers) }

    /// Every call of `setShapeRecording` (ADR-0046), in order.
    private(set) var shapeRecordingCalls: [Int?] = []
    var shapeRecording: Bool { (shapeRecordingCalls.last ?? nil) != nil }
    /// The number of the recording the engine asked this module to serve now.
    var shapeRecordingNumber: Int? { shapeRecordingCalls.last ?? nil }
    func setShapeRecording(_ number: Int?) { shapeRecordingCalls.append(number) }

    /// A stopped module watches nothing, like the real one.
    override func stop() {
        super.stop()
        touchObserver = nil
    }
}

final class FakeKeyboardModule: FakeModule, KeyTapModule {
    var tapActive = true

    init() { super.init(id: "keyboard") }
}

/// The Accessibility permission as the fake engine sees it.
final class FakePermissions {
    var trusted: Bool
    /// Allowed for single apps only (#156).
    var someApps = false
    private(set) var requests = 0

    init(trusted: Bool) { self.trusted = trusted }

    func request() { requests += 1 }
}

/// The login item as the fake engine sees it. Never reaches SMAppService.
final class FakeLoginItem: LoginItemControlling {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The operation could not be completed" }
    }

    var state: LaunchAtLoginState
    var registerFails = false
    var unregisterFails = false
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0

    init(state: LaunchAtLoginState = .disabled) { self.state = state }

    func register() throws {
        registerCount += 1
        if registerFails { throw Failure() }
        state = .enabled
    }

    func unregister() throws {
        unregisterCount += 1
        if unregisterFails { throw Failure() }
        state = .disabled
    }
}

/// Other apps' preferences as the fake engine sees them (#7). Never reads the real Mac's settings.
final class FakeSystemPreferences: SystemPreferencesReading {
    var domains: [String: [String: PreferenceValue]] = [:]
    private(set) var reads: [String] = []

    func values(domain: String, keys: [String]) -> [String: PreferenceValue]? {
        reads.append(domain)
        guard let stored = domains[domain] else { return nil }
        let wanted = stored.filter { keys.contains($0.key) }
        return wanted.isEmpty ? nil : wanted
    }
}

/// An engine wired to fakes in a temp folder.
final class EngineHarness {
    let root: URL
    let clock = TestClock()
    let store: ConfigFolderStore
    let trackpad = FakeTrackpadModule()
    let keyboard = FakeKeyboardModule()
    let windows = FakeModule(id: "windows")
    let handler = RecordingActionHandler()
    let permissions: FakePermissions
    let loginItem: FakeLoginItem
    let systemPreferences = FakeSystemPreferences()
    let engine: Engine

    /// - Parameter root: reuse an existing config folder, to simulate the next launch.
    init(
        accessibilityTrusted: Bool = true,
        withTouchModule: Bool = true,
        loginItem: FakeLoginItem = FakeLoginItem(),
        autoEnableLaunchAtLogin: Bool = false,
        root: URL? = nil,
        triggerRecordingTimeout: TimeInterval = TriggerRecording.defaultTimeout,
        hidutil: HIDUtilRunning = NoHIDUtil(),
        bootSession: @escaping () -> String? = { nil },
        /// Used instead of the fake keyboard module, e.g. the real `KeyboardModule` with a fake tap.
        keyboardModule: DexterityModule? = nil,
        /// Used instead of the fake trackpad module: the real `TrackpadModule` with a fake device backend.
        touchModule: DexterityModule? = nil,
        /// Rule approvals (ADR-0034). In memory, never the real keychain.
        ruleApprovals: RuleApprovalStoring = InMemoryRuleApprovalStore(),
        /// Edge slides (#65): never the real levels or pointer.
        levels: SystemLevelAccess = NoSystemLevels(),
        pointer: PointerHolding = NoPointerHold(),
        /// Window switching (#88): never this Mac's real windows.
        windowList: WindowListing = NoWindowList(),
        sliderTiming: Slider.Timing = Slider.Timing(),
        monotonicNow: (() -> TimeInterval)? = nil,
        /// Haptic feedback (#62): never the real actuator.
        haptics: HapticPlaying = NoHaptics(),
        /// The app switcher's Command key (#90): never a real key.
        switcherKeys: SwitcherKeyBackend = NoSwitcherKeys(),
        /// Keyboard product names for the Key Remaps sheet (ADR-0049): never this Mac's IORegistry.
        keyboardProductNames: KeyboardProductReading = NoKeyboardProductNames(),
        /// The keys of "Press several keys" (#108): never a real key.
        keySender: KeySending = NoKeySending(),
        /// The clipboard a snippet is pasted through (#109): never this Mac's.
        clipboard: ClipboardAccess = NoClipboard(),
        inputMethods: InputMethodWatching = NoInputMethods(),
        /// What a layout's keys type with ⌘ (ADR-0060): made up, never this Mac's layout.
        commandCharacter: @escaping (Data, UInt16) -> String = { _, _ in "" },
        /// Secure Input (#109): never asked of this Mac.
        secureInput: @escaping () -> Bool = { false },
        /// The cleaning lock's tap for the trackpad and mouse (#112): never a real one.
        cleaningPointer: CleaningPointerTapping = NoCleaningPointerTap(),
        cleaningWatchInterval: TimeInterval = CleaningLockController.defaultWatchInterval,
        /// The keyboard layouts (#110): never this Mac's.
        keyboardLayouts: KeyboardLayoutSwitching = NoKeyboardLayouts(),
        /// The module "Keyboard layouts" (ADR-0055), with a fake caret reader.
        layoutsModule: DexterityModule? = nil,
        /// What a macro posts and reads (#114): never this Mac.
        macroSystem: MacroSystem = NoMacroSystem(),
        macroTiming: MacroRunner.Timing = MacroRunner.Timing(),
        /// The module "Keep Awake" (ADR-0062), with a fake system: never a real power assertion.
        keepAwakeModule: DexterityModule? = nil,
        /// The module "Mac load" (#172), with a fake system: never a reading of this Mac.
        macLoadModule: DexterityModule? = nil,
        /// The module "Quick actions" (#172).
        quickActionsModule: DexterityModule? = nil,
        /// What the quick actions do to the Mac (#172): never a real script or eject.
        quickActions: QuickActionSystem = NoQuickActionSystem(),
        /// The module "Menu shortcuts" (#113), with fakes: never a real app's menus.
        menuShortcutsModule: DexterityModule? = nil,
        /// The listen-only tap of a macro recording (#114): never a real one.
        macroPointer: MacroPointerTapping = NoMacroPointerTap(),
        /// Used instead of the fake windows module, e.g. the real `WindowsModule`.
        windowsModule: DexterityModule? = nil,
        /// The pictures in the Dock (ADR-0066): never the real permission.
        dockPreviews: DockPreviewSystem = NoDockPreviewSystem(),
        recordingWatchInterval: TimeInterval = 0.005,
        /// What happens on the Mac (ADR-0071): never this one.
        systemEvents: SystemEventSource = NoSystemEvents(),
        /// Never the real microphone.
        microphone: @escaping () -> Bool? = { nil },
        /// Never a real capture.
        capture: @escaping (SystemCommand, @escaping (String) -> Void) -> Void = { _, _ in }
    ) {
        self.root = root ?? makeTempRoot()
        self.loginItem = loginItem
        store = makeStore(root: self.root, clock: clock)
        permissions = FakePermissions(trusted: accessibilityTrusted)
        let keyboardModule = keyboardModule ?? keyboard
        let modules: [DexterityModule] = withTouchModule ? [touchModule ?? trackpad, keyboardModule, windowsModule ?? windows] : [keyboardModule, windowsModule ?? windows]
        // One type for all, or CI's older compiler gives up on the expression.
        let optional: [DexterityModule?] = [layoutsModule, keepAwakeModule, macLoadModule, quickActionsModule, menuShortcutsModule]
        let allModules: [DexterityModule] = modules + optional.compactMap { $0 }
        let handler = self.handler
        let permissions = self.permissions
        let systemPreferences = self.systemPreferences
        var made = EngineDependencies(
            makeModules: { allModules },
            // The real HUD handler only calls back into the engine; everything else is recorded.
            makeActionHandlers: { showHUD in [HUDActionHandler(show: showHUD), handler] },
            isAccessibilityTrusted: { permissions.trusted },
            requestAccessibility: { permissions.request() },
            accessibilityAccess: { permissions.trusted ? .all : permissions.someApps ? .someApps : .none },
            loginItem: loginItem,
            triggerRecordingTimeout: triggerRecordingTimeout,
            systemPreferences: systemPreferences,
            hidutil: hidutil,
            keyboardProductNames: keyboardProductNames,
            bootSession: bootSession,
            ruleApprovals: ruleApprovals,
            levels: levels,
            macroPointer: macroPointer,
            recordingWatchInterval: recordingWatchInterval,
            cleaningPointer: cleaningPointer,
            cleaningWatchInterval: cleaningWatchInterval,
            pointer: pointer,
            windows: windowList,
            switcherKeys: switcherKeys,
            sliderTiming: sliderTiming,
            monotonicNow: monotonicNow ?? { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 },
            haptics: haptics,
            keySender: keySender,
            macroSystem: macroSystem,
            macroTiming: macroTiming,
            clipboard: clipboard,
            inputMethods: inputMethods,
            commandCharacter: commandCharacter,
            secureInputIsOn: secureInput,
            keyboardLayouts: keyboardLayouts,
            quickActions: quickActions,
            snippetMenuDelay: 0.02,
            followsFrontApp: false
        )
        made.dockPreviews = dockPreviews
        made.toggleMicrophone = microphone
        made.captureScreen = capture
        made.systemEvents = { systemEvents }
        made.wakeRuleDelay = 0.01
        engine = Engine(store: store, dependencies: made, autoEnableLaunchAtLogin: autoEnableLaunchAtLogin)
    }

    func tearDown() {
        engine.stop()
        try? FileManager.default.removeItem(at: root)
    }
}

extension EngineHarness {
    /// Waits until the actions queue and what it put on main are done, however slow the machine is: an action may wait for
    /// main, so main is run meanwhile. After it, nothing that was queued is still to come.
    func drainActions(file: StaticString = #filePath, line: UInt = #line) {
        let limit = Date().addingTimeInterval(10)
        // Each round also takes what the one before it queued (a layout switch is confirmed one main turn later).
        for _ in 0..<5 {
            let actions = Atomic(false), main = Atomic(false)
            engine.afterQueuedActions { actions.set(true) }
            while !actions.value, Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
            DispatchQueue.main.async { main.set(true) }
            while !main.value, Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
            guard actions.value && main.value else { return XCTFail("the actions queue did not finish", file: file, line: line) }
        }
    }
}
