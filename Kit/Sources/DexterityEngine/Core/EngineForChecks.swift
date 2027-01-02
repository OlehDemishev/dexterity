#if DEBUG
import CoreGraphics
import Foundation
import DexterityCore

/// An engine for command-line checks of the app's own code (`Tools/AppCheck`, #134): the real engine with one fake keyboard module
/// that records keys when told to, a config folder of its own in the temp directory, an approval store in memory, a login item
/// that does nothing and no hidutil, no key tap, no devices. It posts no key, needs no permission, and reads and writes nothing of
/// the real configuration, the keychain or any defaults domain. Debug builds only: the shipped app has no engine that calls itself trusted.
public final class EngineForChecks {
    public let engine: Engine
    public let root: URL
    private let module: CheckKeyboardModule
    private let preferences = CheckPreferences()
    private let layoutList = CheckKeyboardLayouts()
    private let awake = CheckKeepAwakeSystem()
    private let secure = Atomic(false)
    private let levels = CheckSystemLevels()
    private let touches: CheckTrackpadModule?
    private let load = CheckMacLoadSystem()
    private let quick = CheckQuickActionSystem()
    private let login = CheckLoginItem()

    /// The made-up login item, as System Settings would change it.
    public var loginItemState: LaunchAtLoginState {
        get { login.state }
        set { login.state = newValue }
    }

    /// How often the made-up Mac was asked which levels it can change (`listSystemLevels`), counted as it reads them.
    public var levelReads: Int { levels.reads }

    /// How often the made-up Mac was asked for macOS's keyboard shortcuts (`listShortcuts`), counted as they are read.
    public var shortcutReads: Int { preferences.shortcutReads }

    /// What the made-up Mac says of a level; without an answer it cannot be changed. None is ever written.
    public func setLevelReading(_ level: SystemLevel, _ reading: LevelReading) { levels.readings[level] = reading }

    /// Whether the made-up trackpad module records touches. False without one (`init(trackpad:)`).
    public var recordsTouches: Bool { touches?.recording ?? false }

    /// The scripts the made-up Mac was asked to run (#172), oldest first. None of them ever runs.
    public var quickScripts: [QuickScript] { quick.waiting.map(\.script) }

    /// The oldest script that waits ends like this.
    public func answerQuickScript(_ run: QuickScriptRun) {
        guard !quick.waiting.isEmpty else { return }
        quick.waiting.removeFirst().done(run)
    }

    /// The made-up mounted volumes, and those that cannot be ejected. Set them before ejecting.
    public func setVolumes(_ volumes: [MountedVolume], inUse: Set<String> = []) {
        quick.lock.lock()
        defer { quick.lock.unlock() }
        quick.mounted = volumes
        quick.inUse = inUse
    }

    /// How often the made-up Mac was read for "Mac load" (#172), and in how long the next reading is due (nil: no timer). Both
    /// after the module's own queue is done.
    public var macLoadReads: Int { load.settled { $0.reads } }
    public var macLoadDelay: TimeInterval? { load.settled { $0.delay } }

    /// A password field has the keyboard, or not (#114): made up.
    public var secureInput: Bool {
        get { secure.value }
        set { secure.set(newValue) }
    }

    /// The user presses keys while a macro is recorded (#114): what the tap would hear. Nothing is posted: the event is only
    /// read, on the input thread.
    public func type(_ name: String, command: Bool = false) {
        guard let code = KeyCodes.code(for: name),
              let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true) else { return }
        event.flags = command ? .maskCommand : []
        event.timestamp = 0
        engine.inputThread.performSync { [module] in _ = module.recording?.heard(.keyDown, event) }
    }

    /// Whether the engine listens for a macro: its keys or its clicks.
    public var listensForMacro: Bool {
        engine.inputThread.performSync { [module, pointer] in module.recording != nil || pointer.isRunning }
    }

    private let pointer = CheckMacroPointerTap()

    /// The keyboard layouts the engine lists (#110): made up, none by default, never this Mac's.
    public var keyboardLayouts: [KeyboardLayoutInfo] {
        get { layoutList.list }
        set { layoutList.list = newValue }
    }

    /// Whether the made-up Mac of "Keep Awake" has a battery (#172).
    public var hasBattery: Bool {
        get { awake.hasBattery }
        set { awake.hasBattery = newValue }
    }

    /// The made-up apps that run.
    public var runningApps: Set<String> {
        get { awake.apps }
        set { awake.apps = newValue }
    }

    /// How many power assertions the made-up Mac holds.
    public var heldAssertions: Int { awake.held.count }

    /// What the engine reads as `AppleSymbolicHotKeys` (#113); nil: the Mac has no such preference.
    public var symbolicHotKeys: PreferenceValue? {
        get { preferences.symbolicHotKeys }
        set { preferences.symbolicHotKeys = newValue }
    }

    /// What the engine reads as "F1 to F12 are function keys" (#149).
    public var standardFunctionKeys: Bool {
        get { preferences.standardFunctionKeys }
        set { preferences.standardFunctionKeys = newValue }
    }

    /// The keyboard module's settings file, written as something outside the app would write it (#149).
    public func writeKeyboardSettings(_ options: [String: String]) {
        var settings = ModuleSettings()
        settings.options = options
        let folder = root.appendingPathComponent("modules", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(settings).write(to: folder.appendingPathComponent("keyboard.json"))
    }

    /// The ids and titles of the modules the real engine makes, from the modules themselves, made as ones that touch nothing.
    public static var realModules: [(id: String, title: String)] {
        let modules: [DexterityModule] = [TrackpadModule(), KeyboardModule(), WindowsModule(), LayoutsModule(), KeepAwakeModule(),
                                          MacLoadModule(), QuickActionsModule(), FansModule(), MouseModule(), MenuShortcutsModule(), AppVolumeModule(), RadialMenuModule(), MicrophoneModule(system: NoMicrophone())]
        return modules.map { ($0.id, $0.title) }
    }

    /// `trackpad`: also a trackpad module, with no device and no tap, that only remembers whether it records.
    public init(trackpad: Bool = false) {
        let touches = trackpad ? CheckTrackpadModule() : nil
        self.touches = touches
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DexterityAppCheck-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let module = CheckKeyboardModule()
        self.module = module
        let secure = self.secure
        engine = Engine(store: ConfigFolderStore(root: root), dependencies: EngineDependencies(
            makeModules: { [module, awake, load, touches] in
                let macLoad = MacLoadModule(system: load)
                load.queue = macLoad.worker.queue
                let made: [DexterityModule] = [module, LayoutsModule(), KeepAwakeModule(system: awake), macLoad, QuickActionsModule(), FansModule(),
                                               MenuShortcutsModule(), AppVolumeModule(), RadialMenuModule(), MicrophoneModule(system: NoMicrophone())]
                return made + (touches.map { [$0] } ?? []) },
            makeActionHandlers: { showHUD in [HUDActionHandler(show: showHUD)] },
            isAccessibilityTrusted: { true },
            requestAccessibility: {},
            loginItem: login,
            triggerRecordingTimeout: 60,
            systemPreferences: preferences,
            ruleApprovals: InMemoryRuleApprovalStore(),
            levels: levels,
            macroPointer: pointer,
            secureInputIsOn: { secure.value },
            keyboardLayouts: layoutList,
            quickActions: quick,
            followsFrontApp: false
        ), autoEnableLaunchAtLogin: false)
        engine.frontApp.bundleID.set("test.front")
    }

    /// The user presses `trigger` while a trigger is recorded: what the keyboard module would report. Takes effect as it would from
    /// the input thread: the engine reports the outcome on main, a moment later.
    @discardableResult
    public func press(_ trigger: Trigger) -> Bool { module.press(trigger) }

    /// Stops the engine and removes the folder.
    public func tearDown() {
        engine.stop()
        try? FileManager.default.removeItem(at: root)
    }
}

/// The Mac's trackpad settings are not read: the checks give the same result on every machine.
private final class CheckPreferences: SystemPreferencesReading {
    var symbolicHotKeys: PreferenceValue?
    private(set) var shortcutReads = 0

    var standardFunctionKeys = false

    func values(domain: String, keys: [String]) -> [String: PreferenceValue]? {
        if domain == SystemGestureMap.globalDomain, keys == ["com.apple.keyboard.fnState"] {
            return standardFunctionKeys ? ["com.apple.keyboard.fnState": .number(1)] : nil
        }
        if domain == SystemShortcutMap.domain { shortcutReads += 1 }
        guard domain == SystemShortcutMap.domain, let symbolicHotKeys else { return nil }
        return [SystemShortcutMap.key: symbolicHotKeys]
    }
}

/// Asserts, reads and observes nothing of this Mac: what a check gives it, and every assertion granted.
private final class CheckKeepAwakeSystem: KeepAwakeSystem {
    var hasBattery = true
    var apps: Set<String> = []
    private(set) var held: Set<UInt32> = []
    private var lastID: UInt32 = 0

    var now: Date { Date() }
    func onPower() -> Bool { false }
    func hasExternalDisplay() -> Bool { false }
    func runningApps() -> Set<String> { apps }
    func take(_ kind: KeepAwakeAssertion) -> UInt32? {
        lastID += 1
        held.insert(lastID)
        return lastID
    }
    func release(_ id: UInt32) { held.remove(id) }
    func observe(_ event: KeepAwakeEvent, _ changed: (() -> Void)?) {}
    func setTimer(_ date: Date?, _ fire: @escaping () -> Void) {}
}

/// Gives made-up readings, runs no `ps` and keeps no real timer.
private final class CheckMacLoadSystem: MacLoadSystem {
    private(set) var reads = 0
    private(set) var delay: TimeInterval?
    /// The module's own, given once as it is made.
    var queue: DispatchQueue?

    func settled<T>(_ value: (CheckMacLoadSystem) -> T) -> T {
        queue?.sync {}
        return value(self)
    }

    func now() -> TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    func read() -> MacRawReading {
        reads += 1
        return MacRawReading(memoryUsed: 9 << 30, memoryTotal: 16 << 30, pressure: .normal)
    }
    func readProcesses(_ done: @escaping (String?, Int32?) -> Void) { done("1 2.0 /bin/made-up", nil) }
    func setTimer(_ delay: TimeInterval?, on queue: DispatchQueue, _ fire: @escaping () -> Void) {
        self.delay = delay
    }
}

/// Scripts nothing and ejects nothing of this Mac: it keeps what it was asked, and takes a volume off its own list.
private final class CheckQuickActionSystem: QuickActionSystem {
    var waiting: [(script: QuickScript, done: (QuickScriptRun) -> Void)] = []
    let lock = NSLock()
    var mounted: [MountedVolume] = []
    var inUse: Set<String> = []

    func run(_ script: QuickScript, done: @escaping (QuickScriptRun) -> Void) { waiting.append((script, done)) }
    func volumes() -> [MountedVolume] {
        lock.lock()
        defer { lock.unlock() }
        return mounted
    }
    func eject(path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !inUse.contains(path) else { return false }
        mounted.removeAll { $0.path == path }
        return true
    }
}

/// Reads what a check gives it and writes nothing of this Mac.
private final class CheckSystemLevels: SystemLevelAccess {
    var readings: [SystemLevel: LevelReading] = [:]
    /// Of the brightness: every question about the levels asks for each of them once.
    private(set) var reads = 0

    func read(_ level: SystemLevel) -> LevelReading {
        if level == .brightness { reads += 1 }
        return readings[level] ?? .unavailable(level == .brightness ? .noAdjustableDisplay : .noOutput)
    }
    func target(of level: SystemLevel) -> UInt32? { nil }
    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool { false }
}

/// A trackpad module with no devices: it records nothing, so nothing is ever saved.
private final class CheckTrackpadModule: TouchSourceModule {
    let id = "trackpad"
    let title = "Trackpad"
    let requiredPermissions: [Permission] = []
    private(set) var isRunning = false
    private(set) var recording = false
    let deviceCount = 0

    func start(context: ModuleContext) -> Bool {
        isRunning = true
        return true
    }
    func stop() { isRunning = false }
    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {}
    func startRecording(label: String?) { recording = true }
    func stopRecording() -> TouchRecording? {
        recording = false
        return nil
    }
    func restartDevices() {}
    func dropWaitingTaps() {}
    func setTriggerRecording(_ active: Bool) {}
    func setTouchObserver(_ feed: TouchObserving?) {}
}

/// Lists what a check gives it and switches nothing.
private final class CheckKeyboardLayouts: KeyboardLayoutSwitching {
    var list: [KeyboardLayoutInfo] = []
    func layouts() -> [KeyboardLayoutInfo] { list }
    func currentID() -> String? { nil }
    func select(id: String) -> Bool { false }
    func observe(_ changed: @escaping () -> Void) {}
    func stopObserving() {}
}

/// A tap for clicks that is never made (#114).
private final class CheckMacroPointerTap: MacroPointerTapping {
    var onEvent: ((CGEventType, CGEvent) -> Void)?
    var onMediaKey: ((Bool) -> Void)?
    var onDisabled: (() -> Void)?
    private(set) var isRunning = false
    func start(on runLoop: CFRunLoop) -> Bool {
        isRunning = true
        return true
    }
    func stop() { isRunning = false }
}

private final class CheckLoginItem: LoginItemControlling {
    var state: LaunchAtLoginState = .disabled
    func register() throws {}
    func unregister() throws {}
}

/// A keyboard module with no tap: running, and a way to report a key the way a tap does.
private final class CheckKeyboardModule: KeyTapModule {
    let id = "keyboard"
    var title: String { Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.") }
    let requiredPermissions: [Permission] = []
    private(set) var isRunning = false
    private var context: ModuleContext?
    var tapActive: Bool { true }
    var recording: MacroKeySink?

    func beginRecording(_ sink: MacroKeySink) -> Bool {
        recording = sink
        return true
    }

    func endRecording() { recording = nil }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        isRunning = true
        return true
    }

    func stop() { isRunning = false }
    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {}

    func press(_ trigger: Trigger) -> Bool { context?.fire(trigger, reportUnmatched: false) ?? false }
}
#endif
