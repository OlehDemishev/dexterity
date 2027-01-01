import AppKit
import Combine
import DexterityCore
import DexterityEngine

/// Bridges the engine to SwiftUI. Everything goes through commands with transport `.ui` (ADR-0003):
/// the UI never reaches into engine internals, so the engine can move behind XPC later (ADR-0001).
final class AppModel: ObservableObject {
    @Published private(set) var status = EngineStatus()
    @Published private(set) var rules: [Rule] = []
    /// Rules in the file that could not be read, with their JSON (#26). For the Rules window only.
    @Published private(set) var unreadableRules: [UnreadableRule] = []
    /// Rules that wait for the user's approval, with the fingerprints shown (ADR-0034). Rules window only.
    @Published private(set) var waitingRules: [WaitingRule] = []
    @Published private(set) var modules: [ModuleInfo] = []
    @Published private(set) var gestures = GestureSettings()
    /// Every shape Dexterity knows: the ready-made ones and the user's own (ADR-0046). Read again whenever the engine
    /// says the shapes changed (`status.shapesRevision`).
    @Published private(set) var shapes = ShapeLibrary.readyMade
    /// How many shapes in shapes.json could not be read (kept as they are), and how many are kept but not used.
    @Published private(set) var shapesUnreadable = 0
    @Published private(set) var shapesUnused = 0
    private var shapesRevisionSeen: Int?
    @Published var message: String?
    /// The last message that only says something went well: the menu shows it without a warning sign.
    @Published private(set) var noticeMessage: String?

    #if DEBUG
    /// Shows a made-up status and module list, for the pictures of `AppCheck --render` (#146). Never in the shipped app.
    func showForRender(_ edit: (inout EngineStatus) -> Void, modules: [ModuleInfo]? = nil) {
        edit(&status)
        if let modules { self.modules = modules }
    }
    #endif

    /// Told of every command before it runs (checks only; nothing is set in the app).
    var onCommand: ((Command) -> Void)?
    private var commandNesting = 0
    /// The deepest nesting of `run` calls seen: a command whose handling sent another from inside.
    private(set) var deepestCommandNesting = 0
    static let maxCommandNesting = 16

    /// A trigger recording ended (`startTriggerRecording`). Set by the rule editor, the only user of
    /// recording. The outcome may hold a key combo: it goes to the editor's draft only, never to
    /// `message`, logs or status (ADR-0015).
    var onTriggerRecordingFinished: ((TriggerRecordingOutcome) -> Void)?
    /// The editor that started the last recording (the Rules window's or the Keyboard section's).
    weak var recorder: RuleEditorModel?
    /// The editor that started the last recording of a macro: its result goes there, or nowhere.
    weak var macroRecorder: RuleEditorModel?
    private var macroSignsMade: MacroSignWindows?

    /// The signs of a macro being recorded. Their clock asks the engine directly, as the cleaning lock's does.
    @MainActor func macroSigns() -> MacroSignWindows {
        if let macroSignsMade { return macroSignsMade }
        let windows = MacroSignWindows(
            read: { [weak self] in
                guard case .macroRecording(let progress) = self?.engine.execute(.getMacroRecording, from: .ui) else { return nil }
                return progress
            },
            stop: { [weak self] number in self?.run(.stopMacroRecording(number: number)) })
        macroSignsMade = windows
        return windows
    }

    /// How the Keyboard section is drawn is remembered here; checks give their own.
    var keyboardPreferences: KeyboardViewPreferences = DefaultsKeyboardPreferences()

    /// What the engine saw while a drawing for a new shape is recorded (ADR-0046). Set by the New Shape sheet only. A
    /// drawing goes to the sheet and nowhere else: not to `message`, logs or status (ADR-0015).
    var onShapeRecording: ((ShapeRecordingEvent) -> Void)?

    /// The main window: which section it shows (#180).
    private(set) lazy var mainWindow = MainWindowModel(app: self)
    /// Its section Overview: what the tiles show (#180).
    private(set) lazy var overview = OverviewModel(app: self)
    /// The rule editor's state (#6). Lives as long as the app, so unsaved drafts survive closing the window.
    private(set) lazy var editor = RuleEditorModel(app: self)
    /// The "Report a Problem" window's state (#10).
    private(set) lazy var problemReport = ProblemReportModel(app: self)
    /// The state of the section Snippets, and its import and export (#109).
    private(set) lazy var snippets = SnippetsModel(app: self)
    private(set) lazy var snippetImport = SnippetImportModel(app: self)
    /// The section Keyboard Shortcuts's state (#113).
    private(set) lazy var shortcuts = ShortcutsModel(app: self)
    /// The Key Remaps sheet's state (#103).
    private(set) lazy var keyRemaps = KeyRemapModel(app: self)
    /// The page Keys of the section Keyboard (#149).
    private(set) lazy var keyboard = KeyboardWindowModel(app: self, preferences: keyboardPreferences)
    /// The section Keyboard of the main window: its page and what is read while it is on screen (#180).
    private(set) lazy var keyboardSection = KeyboardSectionModel(app: self)
    private(set) lazy var trackpadSection = TrackpadSectionModel(app: self)
    /// The sections System, General and Permissions: what is read while each is on screen.
    private(set) lazy var systemSection = SystemSectionModel(app: self)
    private(set) lazy var generalSection = GeneralSectionModel(app: self)
    private(set) lazy var permissionsSection = PermissionsSectionModel(app: self)
    /// The language choice of the section General.
    @MainActor private(set) lazy var language = LanguageModel(store: system.language)
    /// What goes past the engine to the Mac itself; nothing in the checks.
    let system: AppSystem
    @MainActor lazy var shelf = ShelfModel()
    @MainActor lazy var ports = PortsModel(access: system.ports)
    @MainActor lazy var uninstaller = UninstallerModel(access: system.uninstall)
    @MainActor lazy var cleaner = CleanerModel(access: system.cleaner)
    @MainActor lazy var homebrew = HomebrewModel(access: system.brew)
    @MainActor lazy var commandBar = CommandBarModel(access: system.commandBar)
    @MainActor lazy var scratchpad = ScratchpadModel(file: system.scratchpadFile)
    /// The panels of the utilities (ADR-0075).
    @MainActor lazy var utilityWindows = UtilityWindows()
    @MainActor lazy var clipboardHistory = ClipboardHistoryModel(access: system.clipboard, defaults: system.utilityDefaults)
    /// Keyboard section: Hyper and Super (#105).
    private(set) lazy var hyperSuper = HyperSuperModel(app: self)
    /// Keyboard section: tap-hold keys and the times of double presses and keys together (#106).
    private(set) lazy var keyPresses = KeyPressModel(app: self)
    /// Keyboard section: layers (#107).
    private(set) lazy var layers = LayerModel(app: self)
    /// Keyboard section: protection from ⌘Q and ⌘W (#112).
    private(set) lazy var quitProtection = QuitProtectionModel(app: self)
    /// Keyboard section: the lock for cleaning (#112).
    private(set) lazy var cleaning = CleaningModel(app: self)
    /// The windows of that lock, made when the first lock starts.
    private var cleaningWindowsMade: CleaningWindows?

    /// Their clock asks the engine directly: ten times a second is no reason to refresh the lists.
    @MainActor private func cleaningWindows() -> CleaningWindows {
        if let cleaningWindowsMade { return cleaningWindowsMade }
        let windows = CleaningWindows(
            read: { [weak self] in
                guard case .cleaningLock(let state) = self?.engine.execute(.getCleaningLock, from: .ui) else { return nil }
                return state.running
            },
            // After the click is over: ending takes the window with the button away.
            finish: { [weak self] in DispatchQueue.main.async { self?.run(.endCleaningLock, quiet: true) } })
        cleaningWindowsMade = windows
        return windows
    }
    /// Keyboard section: keyboard layouts per app and the label (#110).
    private(set) lazy var layoutSettings = LayoutSettingsModel(app: self)
    private(set) lazy var menuShortcuts = MenuShortcutsModel(app: self)
    /// Keep awake (#172): the menu and the section System.
    private(set) lazy var keepAwake = KeepAwakeModel(app: self)
    /// Mac load (#172): the menu, the menu bar and the section System.
    private(set) lazy var macLoad = MacLoadModel(app: self, notifications: notifications)
    private(set) lazy var fans = FansModel(app: self)
    private let notifications: NotificationSending
    /// Quick actions (#172): the menu, the section System and the question about the Trash.
    private(set) lazy var quickActions = QuickActionsModel(app: self)
    private(set) lazy var appVolume = AppVolumeModel(app: self)
    private(set) lazy var radialMenu = RadialMenuModel(app: self)
    private(set) lazy var microphone = MicrophoneModel(app: self)
    /// The window under the menu bar icon: which section is chosen (#175).
    private(set) lazy var menu = MenuModel()
    /// The permission window of macOS 27.3 (#156).
    private(set) lazy var access = AccessModel(app: self)
    /// The Touch Visualizer window's state (#54).
    private(set) lazy var touchVisualizer = TouchVisualizerModel(app: self)

    let engine: Engine
    private var terminationObserver: NSObjectProtocol?

    /// Debug builds (`make run`) never turn launch at login on by themselves: the login item would point
    /// at a build product. The toggle in the section General still works there.
    private static var autoEnableLaunchAtLogin: Bool {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }

    /// `engine`: the app's own; `Tools/AppCheck` passes one with fakes in a temp folder (#134).
    init(engine given: Engine? = nil, notifications: NotificationSending = NoNotifications(), system: AppSystem = AppSystem()) {
        self.notifications = notifications
        self.system = system
        self.engine = given ?? Engine(autoEnableLaunchAtLogin: AppModel.autoEnableLaunchAtLogin)
        self.engine.onStatusChange = { [weak self] status in
            self?.status = status
            self?.refreshLists()
        }
        engine.onMacLoad = { [weak self] state in
            self?.macLoad.receive(state)
        }
        engine.onFans = { [weak self] state in
            self?.fans.receive(state)
        }
        engine.onMacAlert = { [weak self] alert in
            self?.macLoad.alert(alert)
        }
        engine.onTrashQuestion = { [weak self] state in
            self?.quickActions.question(state) ?? false
        }
        // What a quick action of a rule has to say: no card shows it (#172). On screen only, never kept.
        engine.onQuickNotice = { notice in
            HUD.showNotice(notice.text)
        }
        engine.onRuleFired = { rule in
            HUD.show(rule.name)
        }
        engine.onShowHUD = { text in
            HUD.show(text)
        }
        // An edge slide's level (#65): shown whatever "Show HUD" says, as macOS shows its own levels.
        engine.onLevelIndicator = { indicator in
            HUD.showLevel(indicator)
        }
        // A window switch (#88): the panel of open windows follows the fingers; titles go to the panel only.
        engine.onWindowSwitch = { [weak self] state in
            MainActor.assumeIsolated {
                WindowSwitcher.wantsPictures = self?.engine.showsSwitcherPictures == true
                WindowSwitcher.show(state)
            }
        }
        // The leader hint (#107, ADR-0052): what can follow the leader; rule names only, closed by every end.
        engine.onMicrophoneSign = { muted in
            MainActor.assumeIsolated { MicrophoneSignPanel.show(muted) }
        }
        engine.onRadialMenu = { [weak self] items in
            MainActor.assumeIsolated {
                RadialMenuPanel.show(items) { id in self?.run(.runRadialItem(id: id)) }
            }
        }
        engine.onLayerSign = { state in
            MainActor.assumeIsolated { LayerSignPanel.show(state) }
        }
        engine.onSequenceHint = { state in
            MainActor.assumeIsolated { SequenceHintPanel.show(state) }
        }
        // The hint of the protection from ⌘Q and ⌘W (ADR-0060).
        engine.onQuitHint = { state in
            MainActor.assumeIsolated { QuitHintPanel.show(generation: state.generation, hint: state.hint) }
        }
        // The windows of the cleaning lock (#112): shown before it takes hold, closed with it.
        // The sign of a macro being recorded, and what was recorded (#114, ADR-0061 part 2).
        engine.onMacroSign = { [weak self] state in
            MainActor.assumeIsolated { self?.macroSigns().handle(state) }
        }
        engine.onMacroRecording = { [weak self] finished in
            self?.macroRecorder?.macroRecorded(finished)
        }
        engine.onCleaningScreen = { [weak self] state in
            MainActor.assumeIsolated { self?.cleaningWindows().handle(state) ?? false }
        }
        // Where a window dragged to an edge would go (ADR-0066).
        engine.onSnapPreview = { frame in MainActor.assumeIsolated { SnapPreview.show(frame) } }
        engine.onDockPreview = { [weak engine] state in
            MainActor.assumeIsolated {
                DockPreviewPanel.show(state, pick: { engine?.pickDockPreview($0) }, inside: { engine?.pointerOverDockPreview($0) })
            }
        }
        // The label with the layout's short name (#110, ADR-0055): drawn only.
        engine.onMenuShortcuts = { state in
            MainActor.assumeIsolated { MenuShortcutsPanel.show(state) }
        }
        engine.onLayoutLabel = { state in
            MainActor.assumeIsolated { LayoutLabelPanel.show(state) }
        }
        // The "Show snippets" panel (#109): texts go to the panel only, the choice back as a command.
        engine.onSnippetMenu = { [weak self] state in
            MainActor.assumeIsolated {
                SnippetMenuPanel.show(state, choose: { session, id, stays in
                    self?.run(.insertSnippetFromMenu(id: id, session: session, afterClicks: stays), quiet: true)
                }, dismiss: { session in
                    self?.run(.closeSnippetMenu(session: session), quiet: true)
                })
            }
        }
        engine.onTriggerRecordingFinished = { [weak self] outcome in
            self?.onTriggerRecordingFinished?(outcome)
        }
        engine.onShapeRecording = { [weak self] event in
            self?.onShapeRecording?(event)
        }
        // Only while the Touch Visualizer is open, at most once per screen refresh (#54).
        engine.onTouchVisualizer = { [weak self] update in
            self?.touchVisualizer.receive(update)
        }
        engine.onUtility = { [weak self] utility in
            MainActor.assumeIsolated { self?.show(utility) }
        }
        engine.start()
        // Switched on before: it keeps the history from the start.
        MainActor.assumeIsolated { _ = clipboardHistory }
        MainActor.assumeIsolated {
            system.serveShortcuts(engine)
            system.dex.open(engine)
        }
        refreshLists()
        system.receiveLinks { [weak self] url in self?.openLink(url) }
        // Quitting stops the engine: the key tap and devices close, and hidutil remaps, which would
        // otherwise last until the Mac restarts, are cleared (security audit, #11). `queue: nil`: delivered right
        // away on the posting (main) thread, before the app exits. `stop` never waits on the actions queue.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            // A gesture check under way saves its step and results first (#79); `stop` ends what it holds back.
            self?.touchVisualizer.gestureCheck.end(.quit)
            self?.engine.stop()
        }
    }

    /// - Parameter revealRecording: show a saved touch recording in Finder. The Touch Visualizer has its own
    ///   Show in Finder button, so recording one fixture after another does not open a window each time.
    ///   - quiet: no "Recording saved" message: the gesture check saves one recording per step (#79).
    /// A `dexterity://` link: it can only run a rule that allows links (ADR-0016).
    func openLink(_ url: URL) {
        guard let command = DexterityLink.command(for: url) else { return }
        if case .failed(let text) = engine.execute(command, from: .url) { message = text }
    }

    @discardableResult
    func run(_ command: Command, revealRecording: Bool = true, quiet: Bool = false) -> CommandResult {
        onCommand?(command)
        // A command that is sent from inside itself over and over (a refresh it causes sends it again, #134) is stopped here, at a
        // depth no real use reaches, instead of overflowing the stack and crashing the app. `Tools/AppCheck` reads the depth.
        commandNesting += 1
        deepestCommandNesting = max(deepestCommandNesting, commandNesting)
        defer { commandNesting -= 1 }
        guard commandNesting <= Self.maxCommandNesting else {
            dexLog("Dexterity: a command was sent from inside itself over and over; the last ones were not run")
            // Never "ok" for something that was not done: a save must not look saved.
            let text = String(localized: "Dexterity gave an unexpected answer.", comment: "Reason in an error of the Rules window, when the engine answered something it should not.")
            message = text
            return .failed(message: text)
        }
        let result = engine.execute(command, from: .ui)
        switch result {
        case .failed(let text), .denied(let text):
            message = text
        case .recordingSaved(let path) where !quiet:
            message = String(localized: "Recording saved: \(path)", comment: "After recording touches. The value is the file's path.")
            noticeMessage = message
            if revealRecording { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        default:
            break
        }
        refreshLists()
        return result
    }

    func refreshLists() {
        if case .rules(let list) = engine.execute(.listRules, from: .ui) { rules = list }
        if case .modules(let list) = engine.execute(.listModules, from: .ui) { modules = list }
        // Asked only while the status lists some or the window still shows some, so a status change
        // (every gesture) costs nothing when every rule could be read.
        if !status.unreadableRules.isEmpty || !unreadableRules.isEmpty,
           case .unreadableRules(let list) = engine.execute(.listUnreadableRules, from: .ui),
           list != unreadableRules {
            unreadableRules = list
        }
        if status.waitingRules > 0 || !waitingRules.isEmpty,
           case .waitingRules(let list) = engine.execute(.listWaitingRules, from: .ui),
           list != waitingRules {
            waitingRules = list
        }
        gestures = engine.settings.gestures
        // Read when the engine says the shapes changed (a save, a delete, the file edited outside), never otherwise.
        if status.shapesRevision != shapesRevisionSeen || shapesRevisionSeen == nil,
           case .shapes(let list) = engine.execute(.listShapes, from: .ui) {
            shapesRevisionSeen = status.shapesRevision
            if list.library != shapes { shapes = list.library }
            if list.unreadable != shapesUnreadable { shapesUnreadable = list.unreadable }
            if list.unused != shapesUnused { shapesUnused = list.unused }
        }
    }

    /// Which levels edge slides can change on this Mac (#65), read fresh.
    func systemLevels() -> [SystemLevelInfo] {
        if case .systemLevels(let list) = engine.execute(.listSystemLevels, from: .ui) { return list }
        return []
    }

    func setPaused(_ paused: Bool) {
        run(.setPaused(paused: paused))
    }

    /// Re-reads the status, including launch at login, which the user may have changed in System Settings.
    func refreshStatus() {
        if case .status(let fresh) = run(.getStatus) { status = fresh }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        run(.setLaunchAtLogin(enabled: enabled))
    }

    /// Opens System Settings → General → Login Items, where the user approves or removes the item.
    func openLoginItemsSettings() {
        system.openLoginItemsSettings()
    }

    func toggleRecording() {
        run(status.recordingTouches ? .stopTouchRecording : .startTouchRecording(label: nil))
    }

    /// Before a restart (#51): a touch recording in progress is saved to the recordings folder instead of
    /// dropped (as a plain Quit would), and a trigger recording of the Rules window ends. The engine stops
    /// and clears hidutil remaps on `willTerminate`, as on every quit.
    func prepareForRestart() {
        editor.cancelRecording(silently: true)
        touchVisualizer.gestureCheck.end(.quit)
        if status.recordingTouches {
            // Saved quietly: no Finder window just before the app goes away.
            _ = engine.execute(.stopTouchRecording, from: .ui)
        }
    }

    func openConfigFolder() {
        NSWorkspace.shared.open(engine.store.root)
    }

    func openRulesFile() {
        NSWorkspace.shared.open(engine.store.ruleFileURL(engine.ruleFile.profile))
    }

    func revealRulesFile() {
        NSWorkspace.shared.activateFileViewerSelecting([engine.store.ruleFileURL(engine.ruleFile.profile)])
    }
}
