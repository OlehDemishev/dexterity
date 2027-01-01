import AppKit
import CoreGraphics
import Foundation
import DexterityCore

/// What the engine needs from the real Mac: modules, action handlers, the Accessibility permission,
/// the login item and the system's trackpad preferences.
/// `live` is what the app uses. Tests pass fakes, so they never open devices, install event taps,
/// ask for permissions or perform real actions.
struct EngineDependencies {
    /// Creates the modules once, when the engine is created.
    var makeModules: () -> [DexterityModule]
    /// The engine's own action handlers. Running modules add theirs (ADR-0002).
    var makeActionHandlers: (_ showHUD: @escaping (String) -> Void) -> [ActionHandler]
    var isAccessibilityTrusted: () -> Bool
    var requestAccessibility: () -> Void
    /// How far the permission goes (#156). nil (fakes): all or none, as `isAccessibilityTrusted` says.
    var accessibilityAccess: (() -> AccessibilityAccess)? = nil

    func readAccessibility() -> AccessibilityAccess {
        accessibilityAccess?() ?? (isAccessibilityTrusted() ? .all : .none)
    }
    /// Opening Dexterity at login (SMAppService). Tests pass a fake, so they never register a real login item.
    var loginItem: LoginItemControlling
    /// How long a trigger recording waits before it times out (#5). Tests make it short.
    var triggerRecordingTimeout: TimeInterval = TriggerRecording.defaultTimeout
    /// Other apps' preferences, read-only: the trackpad settings for system gesture conflicts (#7).
    /// Tests pass a fake, so they never depend on the real Mac's settings.
    var systemPreferences: SystemPreferencesReading = SystemPreferencesReader()
    /// Crash logs of earlier runs (#10). nil: no crash reports (most tests). Tests that need them pass a
    /// fake, so they never read the real DiagnosticReports folder.
    var crashLogs: CrashLogReading? = nil
    /// When to look for a crash log after launch. Tests make it short.
    var crashScanDelays: [TimeInterval] = CrashReportScan.defaultDelays
    /// This Mac and the running app, for problem reports.
    var systemInfo: () -> SystemInfo = { SystemInfo() }
    /// Which of macOS's keyboard shortcuts exist by default (#113). 0 (tests): only those every version has.
    var macOSMajorVersion: () -> Int = { 0 }
    /// The clock for the crash report mark.
    var now: () -> Date = Date.init
    /// Runs hidutil for key remaps (ADR-0008). The default never runs it and reports failure, so a test
    /// cannot change the Mac's key mapping by accident; `live` runs the real one.
    var hidutil: HIDUtilRunning = NoHIDUtil()
    var pointerHID: PointerHID = NoPointerHID()
    var pointerDevices: PointerDeviceWatching = NoPointerDevices()
    /// Reads a listed keyboard's product name for the Key Remaps sheet (ADR-0049). The default reads nothing, so a test never
    /// reads this Mac's IORegistry; `live` reads the real one.
    var keyboardProductNames: KeyboardProductReading = NoKeyboardProductNames()
    /// This boot of the Mac, to tell whether a remap marker is from an earlier one (security audit D5).
    var bootSession: () -> String? = BootSession.current
    /// Approved fingerprints of rules that run code or press keys (ADR-0034). The default keeps them in memory,
    /// so a test never reads or writes the real keychain; `live` uses the team's data protection keychain.
    /// Not used by the engine yet (#38, step 2).
    var ruleApprovals: RuleApprovalStoring = InMemoryRuleApprovalStore()
    /// Brightness and volume for edge slides (#65). The default reads nothing and never writes, so a test
    /// cannot change the Mac's levels; `live` uses DisplayServices and CoreAudio.
    var levels: SystemLevelAccess = NoSystemLevels()
    /// The listen-only tap that exists while a macro is recorded (ADR-0061). The default makes none, so no recording starts
    /// and a test never taps a real click; `live` makes a real one.
    var macroPointer: MacroPointerTapping = NoMacroPointerTap()
    /// How often a recording looks at its time limit, Secure Input and the permission. Tests make it short.
    var recordingWatchInterval: TimeInterval = 0.1
    /// The tap of a cleaning lock that takes the trackpad and mouse too (ADR-0060). The default makes none, so a test never
    /// taps a real click; `live` makes a real one.
    var cleaningPointer: CleaningPointerTapping = NoCleaningPointerTap()
    /// How often a cleaning lock's timer looks. Tests make it short.
    var cleaningWatchInterval: TimeInterval = CleaningLockController.defaultWatchInterval
    /// Holds the pointer during a slide. The default never touches it; `live` does.
    var pointer: PointerHolding = NoPointerHold()
    /// The windows a window switch lists and raises (#88). The default has none and raises nothing, so a test never
    /// sees or moves this Mac's real windows; `live` uses the window server and Accessibility.
    var windows: WindowListing = NoWindowList()
    /// The keys of the app switcher (#90): Command held for a whole gesture. The default presses nothing and sees nothing,
    /// so a test never posts a real key; `live` posts them for real.
    var switcherKeys: SwitcherKeyBackend = NoSwitcherKeys()
    /// The slider's timeouts and clock (seconds, monotonic). Tests shorten or drive them.
    var sliderTiming = Slider.Timing()
    var monotonicNow: () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    /// Dexterity's own windows and menus, for clicks (#56). Tests leave it empty or set `Engine.ownUI`.
    var ownUI: OwnUIWatching = NoOwnUI()
    /// A tap of the trackpad for a rule that ran and for the steps of a slide (#62, ADR-0047). The default plays nothing,
    /// so a test never moves a real actuator; `live` uses `NSHapticFeedbackManager`.
    var haptics: HapticPlaying = NoHaptics()
    /// The keys of "Press several keys" (#108, ADR-0053). The default posts nothing, so a test never posts a real key; `live` does.
    var keySender: KeySending = NoKeySending()
    /// Cut, paste and new file in Finder. The default knows and does nothing.
    var finder = FinderAccess()
    /// The keys, clicks and window places of a macro (#114, ADR-0061). The default posts and reads nothing; `live` is real.
    var macroSystem: MacroSystem = NoMacroSystem()
    /// How a macro's waits go. Tests make them short.
    var macroTiming = MacroRunner.Timing()
    /// The clipboard a snippet is pasted through (ADR-0054). The default reads and writes nothing; `live` uses the real one.
    var clipboard: ClipboardAccess = NoClipboard()
    /// Whether an input method is selected (ADR-0054 point 2). The default never says so.
    var inputMethods: InputMethodWatching = NoInputMethods()
    /// What a key of a layout types with ⌘ held (ADR-0060). Pure: it reads the layout's data only, which the default
    /// `inputMethods` never gives.
    var commandCharacter: (Data, UInt16) -> String = { KeyboardLayout.commandCharacter(layout: $0, code: $1) }
    /// Whether a password field or Secure Input is active (ADR-0054 point 9). The default says no; `live` asks macOS.
    var secureInputIsOn: () -> Bool = { false }
    /// The keyboard layouts and the switch between them (#110, ADR-0055). The default lists none and switches nothing; only `live`
    /// touches the system.
    var keyboardLayouts: KeyboardLayoutSwitching = NoKeyboardLayouts()
    /// What the quick actions do to the Mac (#172): scripts of other apps and ejecting. The default does nothing, so a test
    /// never changes the appearance, empties the Trash or ejects a disk; `live` does.
    var quickActions: QuickActionSystem = NoQuickActionSystem()

    /// Moving windows by dragging anywhere (ADR-0066): its click tap and the windows of other apps. The default taps and
    /// finds nothing; `live` does.
    var windowDragTap: () -> MouseTapping = { NoMouseTap() }
    var dragWindows: DragWindows = NoDragWindows()
    var dockPreviews: DockPreviewSystem = NoDockPreviewSystem()
    /// What happens on the Mac, for rules that start from it (ADR-0071).
    var systemEvents: () -> SystemEventSource = { NoSystemEvents() }
    /// How long after waking a "wake" rule runs: the Mac says it before the screen is ready.
    var wakeRuleDelay: TimeInterval = 2
    var pointerMovements: () -> PointerMovements = { NoPointerMovements() }
    /// The switcher of windows on its own shortcut (ADR-0066): its key tap and its own list. The default sees and lists
    /// nothing; `live` does.
    var switcherTap: () -> SwitcherKeyTapping = { NoSwitcherKeyTap() }
    var switcherWindows: () -> WindowListing = { NoWindowList() }
    var switcherHeld: () -> Set<KeyModifier>? = { nil }
    /// The displays, asked on main. The default has none.
    var displays: () -> SnapGeometry.Displays = { SnapGeometry.Displays(screens: [], main: nil) }
    /// The tap of a mouse wheel's steps (ADR-0067). The default sees nothing; `live` taps.
    var scrollTap: () -> ScrollTapping = { NoScrollTap() }
    /// The tap of the other mouse buttons (ADR-0067). The default sees nothing; `live` taps.
    var buttonTap: () -> ButtonTapping = { NoButtonTap() }
    /// Listens to the pointer for corners and edges (ADR-0067). The default hears nothing.
    var pointerListener: () -> PointerListening = { NoPointerListener() }
    /// Whether macOS itself tiles a window dragged to an edge; then Dexterity stays off. Read only, never written.
    var macOSTilesByDrag: () -> Bool = { false }
    /// Mutes or unmutes the microphone; whether it is muted now, nil if it could not. The default touches nothing.
    var toggleMicrophone: () -> Bool? = { nil }
    /// Screenshots, recording, text from the screen, the colour picker. The callback gets a line for the HUD.
    var captureScreen: (SystemCommand, @escaping (String) -> Void) -> Void = { _, _ in }
    /// Opens an app behind the others unless it runs already; false if it did not open one. For window layouts.
    var openAppIfNotRunning: (String) -> Bool = { _ in false }
    /// When a layout that opened apps is put back again.
    var layoutRetryDelays: [TimeInterval] = [2, 5, 10]

    /// How long after the snippets panel closed the text goes, so the keyboard is back at the app. Tests make it short.
    var snippetMenuDelay: TimeInterval = 0.15

    /// Whether the app in front is followed as it changes on this Mac. Tests say no and call `frontApp.activated`: an app that
    /// came to the front during a test ended the snippets panel, a slide or a touch under way.
    var followsFrontApp = true

    static let live = EngineDependencies(
        makeModules: { [
            TrackpadModule(modifiers: SystemModifierFlags(), mouseTap: MouseEventTap(), pressureTap: PressureEventTap()),
            // The key engine posts real keys and reads Secure Input only here (ADR-0048); every other KeyboardModule posts nothing.
            KeyboardModule(keyPosting: SystemKeyPosting(), secureInputIsOn: { SecureInput.isOn },
                         modifierFlags: { SessionModifierFlags.read() }, typingSystem: SystemTypingSystem(),
                         pointerActivity: SystemPointerActivity(), mouseKeys: SystemMouseKeys()),
            WindowsModule(),
            MouseModule(),
            // Asks Accessibility where the text cursor is only here; every other LayoutsModule asks nothing.
            LayoutsModule(caret: AXCaretReader()),
            // Takes real power assertions only here; every other KeepAwakeModule holds nothing.
            KeepAwakeModule(system: MacKeepAwakeSystem()),
            // Reads the Mac's counters and runs `ps` only here; every other MacLoadModule reads nothing.
            MacLoadModule(system: LiveMacLoadSystem()),
            QuickActionsModule(),
            AppVolumeModule(system: LiveAppAudio()),
            RadialMenuModule(),
            MicrophoneModule(system: LiveMicrophone()),
            // Reads AppleSMC and reaches the root helper only here; every other FansModule does neither.
            FansModule(system: LiveFanReading(), control: LiveFanControl()),
            // Asks apps for their menus only here; every other MenuShortcutsModule reads nothing.
            MenuShortcutsModule(system: .live)
        ] },
        makeActionHandlers: { showHUD in
            [
                AppActionHandler(),
                KeyActionHandler(),
                ScriptActionHandler(),
                SystemActionHandler(),
                MouseActionHandler(),
                HUDActionHandler(show: showHUD)
            ]
        },
        isAccessibilityTrusted: { Permissions.isAccessibilityTrusted },
        requestAccessibility: { Permissions.requestAccessibility() },
        accessibilityAccess: { Permissions.accessibilityAccess },
        loginItem: SystemLoginItem(),
        crashLogs: DiagnosticReportsReader(),
        systemInfo: { SystemInfo.current() },
        macOSMajorVersion: { ProcessInfo.processInfo.operatingSystemVersion.majorVersion },
        hidutil: SystemHIDUtil(),
        pointerHID: SystemHIDUtil(),
        pointerDevices: PointerDeviceWatch(),
        keyboardProductNames: IORegistryKeyboardProductNames(),
        ruleApprovals: KeychainRuleApprovalStore(),
        levels: LiveSystemLevels(),
        macroPointer: MacroPointerTap(),
        cleaningPointer: CleaningPointerTap(),
        pointer: WarpPointerHold(),
        windows: LiveWindowList.make(),
        switcherKeys: SystemSwitcherKeys(),
        ownUI: OwnUIMonitor(),
        haptics: TrackpadHaptics(),
        keySender: SystemKeySending(),
        finder: .live,
        macroSystem: SystemMacroSystem(),
        clipboard: SystemClipboard(),
        inputMethods: SystemInputMethods(),
        secureInputIsOn: { SecureInput.isOn },
        keyboardLayouts: SystemKeyboardLayouts(),
        quickActions: LiveQuickActionSystem(),
        windowDragTap: { MouseEventTap() },
        dragWindows: SystemDragWindows(),
        dockPreviews: SystemDockPreviews(),
        systemEvents: { LiveSystemEvents() },
        pointerMovements: { GlobalPointerMovements() },
        switcherTap: { SwitcherKeyTap() },
        switcherWindows: { LiveWindowList.make() },
        switcherHeld: { SwitcherKeyTap.held(CGEventSource.flagsState(.combinedSessionState)) },
        displays: { WindowManager.currentDisplays() },
        scrollTap: { ScrollTap() },
        buttonTap: { ButtonTap() },
        pointerListener: { PointerListener() },
        macOSTilesByDrag: {
            guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 else { return false }
            return CFPreferencesCopyAppValue("EnableTilingByEdgeDrag" as CFString, "com.apple.WindowManager" as CFString) as? Bool ?? true
        },
        toggleMicrophone: Microphone.toggle,
        captureScreen: { ScreenCapture.run($0, say: $1) },
        openAppIfNotRunning: { bundleID in
            guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
            return true
        }
    )
}

/// A module that reads multitouch devices and can record touches (ADR-0007). The engine talks to it
/// for status, recording and waking from sleep.
protocol TouchSourceModule: DexterityModule {
    var deviceCount: Int { get }
    /// The devices present now (main thread): whether a Force Click can happen (#56).
    var devices: [TouchDevice] { get }
    func startRecording(label: String?)
    func stopRecording() -> TouchRecording?
    func restartDevices()
    /// Drops every tap that waits for a second one, without firing it (#55), and every hold or tap beside resting
    /// fingers under way (#57): Pause, sleep. Main thread.
    func dropWaitingTaps()
    /// Arm every recordable trigger instead of only those with rules (#5). Called on the main thread;
    /// kept while the module is stopped, so a module started mid-recording arms the right set.
    func setTriggerRecording(_ active: Bool)
    /// Sends touch visualizer updates to `feed`, or stops (nil) (#54, ADR-0037). Main thread. Ignored while
    /// the module is stopped; the engine sets it again after a start.
    func setTouchObserver(_ feed: TouchObserving?)
    /// Takes the click tap away at once, even with a swallowed press under way (#56): Quit only, before the
    /// input thread ends. Main thread; waits for the input thread.
    func releaseMouseTap()
    /// The triggers a step of the gesture check arms in the touch visualizer's own check, on top of the rules
    /// (#79, ADR-0045). Main thread; kept while the module is stopped or the visualizer is closed. Never armed in
    /// the real sessions: nothing fires, is kept back or is read because of them.
    func setCheckTriggers(_ triggers: Set<Trigger>)
    /// A new shape is being recorded (ADR-0046): while on, the module arms nothing for rules, keeps every click, reads the
    /// button and reports each touch's drawing (`ModuleContext.shapeRecorded`). Main thread; off again on every way the
    /// recording ends. Kept while the module is stopped. `number` names the recording: results carry it back, and the engine
    /// drops those of another one; nil is off.
    func setShapeRecording(_ number: Int?)
}

extension TouchSourceModule {
    var devices: [TouchDevice] { [] }
    func releaseMouseTap() {}
    func setCheckTriggers(_ triggers: Set<Trigger>) {}
    func setShapeRecording(_ number: Int?) {}
}

/// A module with a keyboard event tap whose state the engine shows in its status.
protocol KeyTapModule: DexterityModule {
    var tapActive: Bool { get }
    /// The key engine lets go of every key it holds and forgets every key that waits (ADR-0048): Pause, sleep. Main thread;
    /// the work runs on the input thread, after the flag that stops new waits. Stopping the module and a changed armed set
    /// end it by themselves.
    func endKeys()
    /// The protection from ⌘Q and ⌘W forgets what it waits for (ADR-0060): a trigger recording begins. Main thread.
    func endProtection()
    /// What the mouse keys hold ends (#114): a trigger recording begins. Main thread.
    func endMouseKeys()
    /// A macro is about to play (ADR-0061): what the key engine holds ends and the tap watches for the user's presses.
    /// False: a snippet is being inserted or there is no tap. Main thread; waits for the input thread.
    func beginMacro() -> Bool
    /// No macro plays any more. Main thread.
    func endMacro()
    /// A macro is recorded from now on (ADR-0061): everything under way ends and the key tap only hands the user's events
    /// to `sink`. False: there is no key tap. Main thread; waits for the input thread.
    func beginRecording(_ sink: MacroKeySink) -> Bool
    /// The recording is over. Main thread.
    func endRecording()
    /// The cleaning lock takes hold (ADR-0060): everything under way ends, the key tap asks `lock` first, then `begin` runs.
    /// False: there is no key tap, and `begin` was not called. Main thread; waits for the input thread.
    func beginCleaning(_ lock: KeyCleaning, begin: @escaping () -> Void) -> Bool
    /// The lock is over: the tap goes back to what it did, once no release is owed. Main thread.
    func retireCleaning()
    /// Another app came to the front: what the protection waits for is over. Main thread.
    func frontAppChanged()
    /// Hands the keyboard's events to `observer` while the module runs; nil: to nobody (#113). Main thread.
    func observeKeys(_ observer: KeyObserving?)
    /// Begins inserting a snippet picked in the "Show snippets" panel into `front` (ADR-0054 point 9): the user's keys are
    /// held from now on. The text waits for `releaseSnippet`; `panelStays` is how long the panel is still there. `allowed`
    /// is asked again as the text goes. `keyTyped` is called on the input thread for a key taken while the panel stays
    /// (false) and for Escape before the text could go (true). False: nothing began. Main thread.
    func insertSnippet(_ snippet: Snippet, front: String, panelStays: TimeInterval,
                       keyTyped: @escaping (_ escape: Bool) -> Void, allowed: @escaping () -> Bool) -> Bool
    func snippetPanelClosed()
    func releaseSnippet()
    /// The held keys are given back and nothing is inserted.
    func dropSnippet()
}

extension KeyTapModule {
    func endKeys() {}
    func beginMacro() -> Bool { true }
    func endMacro() {}
    func beginRecording(_ sink: MacroKeySink) -> Bool { false }
    func endRecording() {}
    func endProtection() {}
    func endMouseKeys() {}
    func beginCleaning(_ lock: KeyCleaning, begin: @escaping () -> Void) -> Bool { false }
    func retireCleaning() {}
    func frontAppChanged() {}
    func observeKeys(_ observer: KeyObserving?) {}
    func insertSnippet(_ snippet: Snippet, front: String, panelStays: TimeInterval,
                       keyTyped: @escaping (_ escape: Bool) -> Void, allowed: @escaping () -> Bool) -> Bool { false }
    func snippetPanelClosed() {}
    func releaseSnippet() {}
    func dropSnippet() {}
}

/// Never runs hidutil; every run fails. The default outside `EngineDependencies.live`.
final class NoHIDUtil: HIDUtilRunning {
    func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool { false }
    func get(matching: String?, timeout: TimeInterval) -> String? { nil }
    func list(timeout: TimeInterval) -> String? { nil }
}
