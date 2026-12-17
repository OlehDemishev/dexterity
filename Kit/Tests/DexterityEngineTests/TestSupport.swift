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

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {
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

    /// Whether the engine asked for the recordable set to be armed (#5).
    private(set) var recordingTriggers = false
    func setTriggerRecording(_ active: Bool) { recordingTriggers = active }
}

final class FakeKeyboardModule: FakeModule, KeyTapModule {
    var tapActive = true
    /// Apply and clear the configured hidutil remaps as `KeyboardModule` does (security audit D5).
    var handlesRemaps = false
    private var appliedRemaps = false

    init() { super.init(id: "keyboard") }

    override func start(context: ModuleContext) -> Bool {
        let started = super.start(context: context)
        let remaps = HIDRemapController.configuredRemaps(context.settings)
        if handlesRemaps && !remaps.isEmpty {
            context.hidRemaps.apply(remaps)
            appliedRemaps = true
        }
        return started
    }

    override func stop() {
        if appliedRemaps {
            context?.hidRemaps.clear()
            appliedRemaps = false
        }
        super.stop()
    }
}

/// The Accessibility permission as the fake engine sees it.
final class FakePermissions {
    var trusted: Bool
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
        loginSession: @escaping () -> LoginSession? = { nil }
    ) {
        self.root = root ?? makeTempRoot()
        self.loginItem = loginItem
        store = makeStore(root: self.root, clock: clock)
        permissions = FakePermissions(trusted: accessibilityTrusted)
        let modules: [DexterityModule] = withTouchModule ? [trackpad, keyboard, windows] : [keyboard, windows]
        let handler = self.handler
        let permissions = self.permissions
        let systemPreferences = self.systemPreferences
        engine = Engine(store: store, dependencies: EngineDependencies(
            makeModules: { modules },
            // The real HUD handler only calls back into the engine; everything else is recorded.
            makeActionHandlers: { showHUD in [HUDActionHandler(show: showHUD), handler] },
            isAccessibilityTrusted: { permissions.trusted },
            requestAccessibility: { permissions.request() },
            loginItem: loginItem,
            triggerRecordingTimeout: triggerRecordingTimeout,
            systemPreferences: systemPreferences,
            hidutil: hidutil,
            loginSession: loginSession
        ), autoEnableLaunchAtLogin: autoEnableLaunchAtLogin)
    }

    func tearDown() {
        engine.stop()
        try? FileManager.default.removeItem(at: root)
    }
}
