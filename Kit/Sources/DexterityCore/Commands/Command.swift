import Foundation

/// Every operation on the engine is a Command (ADR-0003). The UI, the `dex` CLI, the URL scheme,
/// HTTP and MCP are only transports that turn their input into a Command and return a CommandResult.
/// Commands are Codable so a transport can be a socket, XPC or JSON-RPC without changing the engine.
public enum Command: Codable, Hashable, Sendable {
    // Read
    case getStatus
    case listRules
    case listModules
    /// The macOS trackpad gestures that are on, with the triggers they use (#7). Read fresh every time.
    case listSystemGestures
    /// Which system levels an edge slide can change on this Mac (#65): brightness of a built-in display,
    /// volume of the current output. Read fresh every time; nothing is changed.
    case listSystemLevels

    /// Dexterity's rules with a keyboard trigger and macOS's own shortcuts, with what uses the same keys marked (#113), as
    /// `CommandResult.shortcuts`. macOS's settings are read fresh and never written. The app's windows only: rule names and
    /// the user's settings are for the user's eyes (ADR-0015).
    case listShortcuts

    // Run
    case runRule(name: String)
    case runActions(actions: [Action])

    // Modify
    /// `basedOn`: the fingerprint (`RuleFingerprint.value`) of the saved rule the Rules window's draft was
    /// made from, or nil for a rule started empty. Only the Rules window sends it; a save from `ui`
    /// approves the rule only if what it was made from is still in the file and allowed to run (ADR-0034).
    case upsertRule(rule: Rule, basedOn: String? = nil)
    /// Adds rules read from another app's export (ADR-0072), each under a new id. None is approved: what runs code or presses
    /// keys waits like a rule from a file. The app's windows only.
    case importRules(rules: [Rule])
    case deleteRule(id: UUID)
    case setRuleEnabled(id: UUID, enabled: Bool)
    case setModuleEnabled(moduleID: String, enabled: Bool)
    case updateGestureSettings(settings: GestureSettings)
    case setPaused(paused: Bool)
    case reloadConfig
    /// `checkRun`: a run of the gesture check (#79, ADR-0045), named as `GestureCheckRunName` makes it; the recording
    /// is then saved in that run's folder under its label alone. Optional: older senders leave it out.
    case startTouchRecording(label: String?, checkRun: String? = nil)
    case stopTouchRecording
    case setLaunchAtLogin(enabled: Bool)
    /// Record the next gesture or key combo instead of firing a rule (#5). The outcome arrives through
    /// `Engine.onTriggerRecordingFinished`, never in a CommandResult or status (ADR-0015).
    case startTriggerRecording
    case cancelTriggerRecording

    // Own drawn shapes (ADR-0046)
    /// The user's own shapes, with how many in shapes.json cannot be read or are beyond the 24 that are used. Answered with
    /// `CommandResult.shapes`. The app's windows only: names and drawings are for the user's eyes (ADR-0015).
    case listShapes
    /// Record a drawing for a new shape instead of firing a rule: while it is on no rule runs and every touch is looked at.
    /// Each drawing arrives through `Engine.onShapeRecording`, never in a CommandResult or status (ADR-0015). It ends with
    /// `cancelShapeRecording`, a saved shape, Pause, sleep, Quit or a module that stops. The app's windows only.
    case startShapeRecording
    case cancelShapeRecording

    // Recording a macro (#114, ADR-0061 part 2)
    /// Takes down the user's keys and clicks as the steps of a macro until it is stopped: at most 60 s and `room` steps.
    /// Meanwhile no rule runs and every key and click goes on to its app. Answered with `macroRecordingStarted`; what was
    /// recorded arrives once through `Engine.onMacroRecording`, never in a CommandResult, the status or a log (ADR-0015).
    /// A sign (`Engine.onMacroSign`) is on every screen for as long as it records, or it does not start. The app's windows only.
    case startMacroRecording(origin: MacroOrigin, room: Int)
    /// Ends recording `number` and delivers what it made. The app's windows only.
    case stopMacroRecording(number: Int)
    /// Ends recording `number` and forgets what it made. The app's windows only.
    case cancelMacroRecording(number: Int)
    /// How far the recording under way is (`macroRecording`), for the sign. The app's windows only.
    case getMacroRecording
    /// Saves a shape, new or changed (the one with its `id`) in shapes.json. Nothing else writes the file. The app's
    /// windows only.
    case saveShape(shape: OwnShape)
    /// Deletes the own shape with this id. The rules that name it stay and never run. The app's windows only.
    case deleteShape(id: String)

    // Key remaps (#103, ADR-0008)
    /// The user's remaps (and the keyboards read last), as `CommandResult.keyRemaps`. The app's windows only: which key
    /// becomes which is the user's own setup, and a transport that could change it could take a key away.
    case listKeyRemaps
    /// Reads the keyboards connected now with `hidutil list` (nothing is set); the answer arrives later: the status's
    /// `keyRemapsRevision` counts up and `listKeyRemaps` has them. The app's windows only.
    case refreshKeyboards
    /// Replaces the user's remaps (the keyboard module's option `keyRemaps`) and applies them. Refused, changing nothing, for
    /// a list with a problem (`KeyRemapList.firstProblem`). Entries in the file that cannot be read are kept. The app's
    /// windows only.
    case saveKeyRemaps(remaps: [KeyRemap])

    // Hyper and Super (#105)
    /// Whether F1 to F12 are plain function keys (System Settings → Keyboard), for the note of the Keyboard section (#149).
    /// Read only. `CommandResult.functionKeys`.
    case getFunctionKeys
    /// The Hyper and Super settings with what is wrong with them, as `CommandResult.hyperSuper`. The app's windows only.
    case getHyperSuper
    /// Replaces the Hyper and Super settings (the keyboard module's options `hyper` and `super`) and applies them: Caps Lock
    /// becomes F19 for Dexterity, and the keys it holds act as modifiers. Refused for settings that cannot be used (`problems`
    /// are not refused: they are shown). The app's windows only: a transport that could change it could take a key away.
    case saveHyperSuper(settings: HyperSuperSettings)

    // Tap-hold keys and key timing (#106)
    /// The tap-hold keys and the times of double presses and keys together, with what is wrong with them, as
    /// `CommandResult.keyPresses`. The app's windows only.
    case getKeyPresses
    /// Replaces them (the keyboard module's option `keyPresses`) and applies them by starting the module again: a key that
    /// acts as modifiers when held could take a key away, so only the app's windows may send it. A key with a problem is not
    /// refused: it is shown, and stays off.
    case saveKeyPresses(settings: KeyPressSettings)

    // Layers (#107)
    /// The layers and what is wrong with them, as `CommandResult.layers`. The app's windows only.
    case getLayers
    /// Replaces them (the keyboard module's option `layers`) and applies them by starting the module again: a layer turns keys into
    /// other keys, so only the app's windows may send it. A layer or remap with a problem is not refused: it is shown, and stays off.
    case saveLayers(settings: LayerSettings)
    /// The protection from ⌘Q and ⌘W (#112, ADR-0060), with its problems. The Keyboard settings.
    case getQuitProtection
    /// Replaces the settings of the protection from ⌘Q and ⌘W and applies them.
    case saveQuitProtection(settings: QuitProtectionSettings)

    /// The cleaning lock (#112, ADR-0060): its settings and, while it runs, the time left and how far the two ⌘ keys are.
    /// The Keyboard settings and the lock's own window.
    case getCleaningLock
    /// Replaces the settings of the cleaning lock. A lock under way ends.
    case saveCleaningLock(settings: CleaningLockSettings)
    /// Locks the keyboard, and if set the trackpad and mouse, for cleaning. The app only: the menu and Settings; a rule of
    /// the user's does the same by its action.
    case startCleaningLock
    /// Ends it: the lock window's button.
    case endCleaningLock

    // Snippets (#109, ADR-0054). The app's windows only: the texts are the user's, and a snippet types into whatever app is
    // in front.
    /// Every snippet with the ones that wait for an approval, as `CommandResult.snippets`.
    case listSnippets
    /// Adds or replaces the snippet with this id. `basedOn`: the fingerprint of the saved snippet the draft was made from,
    /// nil for a new one; the save approves only what the user wrote from something allowed (as for rules).
    case saveSnippet(snippet: Snippet, basedOn: String? = nil)
    case deleteSnippet(id: String)
    case setSnippetEnabled(id: String, enabled: Bool)
    /// Approves the snippets whose fingerprints the user was shown.
    case approveSnippets(fingerprints: [String])
    /// Adds the snippets of an import the user has seen (one with the id of an existing snippet replaces it) and approves
    /// them.
    case importSnippets(snippets: [Snippet])
    /// Inserts the snippet the user picked in the "Show snippets" panel into the app that was in front when it opened
    /// (#109, ADR-0054 point 9). `session`: the opening shown (`SnippetMenuState.open`); another one does nothing. The
    /// app's panel only: it types text into another app.
    /// `afterClicks`: chosen with the mouse, the panel stays this long, so that the second click of a double click does not
    /// reach the app under it. The keys are held from the choice on.
    case insertSnippetFromMenu(id: String, session: Int, afterClicks: TimeInterval = 0)
    /// The panel closed (Escape, a click elsewhere).
    case closeSnippetMenu(session: Int)

    // Variables (#108, ADR-0053)
    /// The variables that are not `off` now, as `CommandResult.variables`. The app's windows only: a variable's name is the user's
    /// own word (ADR-0015), and a transport that read or cleared them could see or change the mode of the keyboard.
    case getVariables
    /// Sets every variable `off`: the way out of a mode with the mouse (ADR-0053 point 8). The app's windows only.
    case turnAllVariablesOff

    // Keyboard layouts (#110, ADR-0055)
    /// The keyboard layouts switched on now, as `CommandResult.keyboardLayouts`, for the rule editor. The app's windows only:
    /// which layouts someone uses is theirs.
    case listKeyboardLayouts
    /// The settings of the module "Keyboard layouts" (ADR-0055 point 8), what is wrong with them and the layouts switched on, as
    /// `CommandResult.layoutSettings`. The app's windows only: which apps get which layout is the user's own (point 9).
    case getLayoutSettings
    /// Replaces those settings and applies them. The app's windows only.
    case saveLayoutSettings(settings: LayoutModuleSettings)
    /// `CommandResult.menuShortcutsSettings` (#113, ADR-0057). The app's windows only: the list of apps is the user's own.
    case getMenuShortcutsSettings
    /// Writes and applies the settings of "Menu shortcuts". The app's windows only.
    case saveMenuShortcutsSettings(settings: MenuShortcutsSettings)

    // Keep awake (#172, ADR-0062)
    /// The settings of the module "Keep Awake" and what holds the Mac awake now, as `CommandResult.keepAwake`. The app's windows
    /// only: it names the chosen apps, which are the user's own (ADR-0015). Other transports have `getStatus`.
    case getKeepAwake
    /// Replaces those settings and applies them. The app's windows only.
    case saveKeepAwake(settings: KeepAwakeSettings)
    /// Holds the Mac awake by hand, for a time or until switched off.
    case holdAwake(duration: KeepAwakeDuration)
    /// Ends the hold by hand; a rule of the module that applies keeps holding.
    case releaseAwake

    // Mac load (#172, ADR-0062)
    /// The settings of the module "Mac load" and its newest reading, as `CommandResult.macLoad`. The app's windows only:
    /// readings and process names are the user's (ADR-0015).
    case getMacLoad
    /// Replaces those settings and applies them. The app's windows only.
    case saveMacLoad(settings: MacLoadSettings)
    /// The menu's section "Mac" appeared or went: while it is there, the Mac is read every 2 s and each reading goes to
    /// `Engine.onMacLoad`. The app's windows only.
    case setMacSectionOnScreen(active: Bool)

    // Fans (ADR-0065)
    /// The newest reading of fans and temperatures, as `CommandResult.fans`. The app's windows only.
    case getFans
    /// The page that shows them appeared or went: while it is there, they are read every 2 s and `Engine.onFans` is called.
    /// The app's windows only.
    case setFansOnScreen(active: Bool)
    /// The second switch: control of the fans. On registers the root helper (macOS asks the user), off removes it. The app's
    /// windows only, as the next three.
    case setFanControl(enabled: Bool)
    case setFanProfile(FanProfile)
    /// The check of a Mac nobody has tried: the fans turn faster for about a minute.
    case checkFans
    /// The gap and the cycling of "Move window" (ADR-0066). The app's windows only, both.
    case getWindowSettings
    case saveWindowSettings(WindowSettings)
    /// What a mouse wheel does (ADR-0067 point 3). The app's windows only, both.
    case getScrollSettings
    case saveScrollSettings(ScrollSettings)
    case getPointerSettings
    case savePointerSettings(PointerSettings)
    /// Saved window layouts (ADR-0066 point 5). The app's windows only, all of them.
    case getWindowLayouts
    case saveWindowLayout(name: String)
    case deleteWindowLayout(name: String)
    case setWindowLayoutAutomatic(name: String, on: Bool)
    case restoreWindowLayout(name: String)
    case setWindowLayoutOpensApps(name: String, on: Bool)

    case toggleFanBoost
    /// The user's own fan profiles. The app's windows only.
    case saveFanPresets([FanPreset])
    /// Registers the helper again or opens the System Settings page where it is allowed.
    case allowFanHelper

    // The Accessibility permission (#156)
    /// Asks macOS for the permission and watches for it. The app's windows and menu only: no other program makes macOS prompt.
    case requestAccessibility

    // Quick actions (#172, ADR-0062 point 6). The app's windows and menu only.
    /// The settings of the module "Quick actions", what runs and what there is to say, as `CommandResult.quickActions`.
    case getMicrophone
    case saveMicrophone(MicrophoneSettings)
    case getRadialMenu
    case saveRadialMenu(RadialMenuSettings)
    case runRadialItem(id: UUID)
    case getAppVolumes
    case setAppVolume(bundleID: String, app: AppVolumeSettings.App)
    case getQuickActions
    case saveQuickActions(settings: QuickActionsSettings)
    /// A button of the menu: works while paused, as the button is the user's own click. Emptying the Trash only asks.
    case performQuickAction(action: QuickAction)
    case dismissQuickNotice
    /// The yes of the question `question`: empties the Trash, once. An answer to another question is refused.
    case confirmEmptyTrash(question: Int)
    case cancelEmptyTrash(question: Int)

    // Problem reports (#10, ADR-0015)
    /// The report "Report a Problem…" shows: this Mac, the modules that are on and the crash from the
    /// previous run if it was not shown yet. Answered with `CommandResult.problemReport`.
    case getProblemReport
    /// The crash written at `crashDate` (and every earlier one) was shown: never offer it again.
    case markCrashReportShown(crashDate: Date)

    // Rules that could not be read (#26, ADR-0030, ADR-0033)
    /// The rules in the active rules file that could not be read, each with its JSON exactly as it is in
    /// the file. Answered with `CommandResult.unreadableRules`.
    case listUnreadableRules
    /// Removes one rule that could not be read from the rules file. Fails, changing nothing, if `id`
    /// no longer names a rule in the file as it is now.
    case deleteUnreadableRule(id: UnreadableRuleID)

    // Rules from outside ask before they act (ADR-0034)
    /// The rules that wait for an approval, with their fingerprints. Answered with `CommandResult.waitingRules`.
    case listWaitingRules
    /// Approves the rules whose fingerprints (`RuleFingerprint.value`, as `listWaitingRules` gave them) the
    /// user was shown. A rule that changed since then has another fingerprint and keeps waiting. The Rules
    /// window only: every other transport is denied, so no program can approve its own rules.
    case approveRules(fingerprints: [String])

    // Touch visualizer (#54, ADR-0037)
    /// Starts (or stops) sending every touch frame, with what was recognized and why not, to the app's touch
    /// visualizer window (`Engine.onTouchVisualizer`), never in a result. The Touch Visualizer window only:
    /// live finger positions are for the user's own eyes, so every other transport is denied (ADR-0015).
    case setTouchVisualizer(active: Bool)

    // Gesture check (#79, ADR-0045)
    /// A step of the gesture check: the Touch Visualizer's own check also arms `arm` (never the real sessions:
    /// nothing fires, is kept back or is read because of it), and while `holdRules` no rule runs, as with Pause,
    /// without touching the user's own Pause. `arm: [], holdRules: false` ends it; closing the visualizer and Quit
    /// end it too. Needs the visualizer open. The Touch Visualizer window only.
    case setGestureCheck(arm: [Trigger], holdRules: Bool)
    /// Writes a run's results (`results.json`, `results.txt`) into its folder beside the touch recordings, with the
    /// devices by kind and size, the gesture settings and the macOS trackpad settings filled in. Answered with
    /// `CommandResult.gestureCheckSaved`. The Touch Visualizer window only.
    case saveGestureCheck(run: String, results: GestureCheckResults)

    /// How dangerous the command is. Transports have a ceiling (ADR-0016).
    public var risk: RiskLevel {
        switch self {
        case .getStatus, .listRules, .listModules, .listSystemGestures, .getProblemReport, .listUnreadableRules,
             .listWaitingRules, .listSystemLevels, .listShapes, .listKeyRemaps, .refreshKeyboards, .getHyperSuper, .getKeyPresses, .getLayers, .getQuitProtection, .getCleaningLock,
             .getVariables, .listSnippets, .listShortcuts, .getMacroRecording, .listKeyboardLayouts, .getFunctionKeys, .getLayoutSettings, .getMenuShortcutsSettings, .getKeepAwake, .getMacLoad, .setMacSectionOnScreen,
             .getFans, .setFansOnScreen, .getWindowSettings, .getWindowLayouts, .getScrollSettings, .getPointerSettings,
             .getQuickActions, .getAppVolumes, .getMicrophone, .getRadialMenu:
            return .read
        case .requestAccessibility:
            return .modify
        case .setTouchVisualizer:
            // Reads the trackpad, changes nothing; what it reads goes to the app's own window only.
            return .read
        case .setGestureCheck, .saveGestureCheck:
            // Holds every rule back, like Pause; writes files beside the touch recordings.
            return .modify
        case .approveRules, .approveSnippets, .insertSnippetFromMenu:
            // Lets rules run code or press keys, and snippets type.
            return .execute
        case .runRule, .runRadialItem:
            return .run
        case .runActions(let actions):
            // Up to 32 keys typed in one go can start a program in Terminal as well as code can (ADR-0053 point 1).
            if actions.contains(where: { $0.executesCode || $0.isKeySequence }) { return .execute }
            // A variable changes what other rules do, a layout what every key types: more than running one's own rule.
            return actions.contains(where: { $0.changesVariable || $0.isLayoutSwitch || $0.kind == .keepAwake }) ? .modify : .run
        case .turnAllVariablesOff:
            return .modify
        case .upsertRule(let rule, _):
            return rule.executesCode ? .execute : .modify
        case .importRules(let rules):
            return rules.contains(where: \.executesCode) ? .execute : .modify
        case .deleteRule, .setRuleEnabled, .setModuleEnabled, .updateGestureSettings,
             .setPaused, .reloadConfig, .startTouchRecording, .stopTouchRecording,
             .setLaunchAtLogin, .startTriggerRecording, .cancelTriggerRecording, .markCrashReportShown,
             .deleteUnreadableRule, .startShapeRecording, .cancelShapeRecording, .saveShape, .deleteShape,
             .startMacroRecording, .stopMacroRecording, .cancelMacroRecording,
             .saveKeyRemaps, .saveHyperSuper, .saveKeyPresses, .saveLayers, .saveQuitProtection, .saveLayoutSettings, .saveMenuShortcutsSettings,
             .saveCleaningLock, .startCleaningLock, .endCleaningLock, .saveKeepAwake, .holdAwake, .releaseAwake, .saveMacLoad, .setFanControl, .setFanProfile, .checkFans, .toggleFanBoost, .saveFanPresets, .allowFanHelper, .saveWindowSettings, .setAppVolume, .saveMicrophone, .saveRadialMenu, .saveWindowLayout, .deleteWindowLayout, .setWindowLayoutAutomatic, .setWindowLayoutOpensApps, .restoreWindowLayout, .saveScrollSettings, .savePointerSettings,
             .saveQuickActions, .performQuickAction, .dismissQuickNotice, .confirmEmptyTrash, .cancelEmptyTrash,
             .saveSnippet, .deleteSnippet, .setSnippetEnabled, .importSnippets, .closeSnippetMenu:
            return .modify
        }
    }

    /// One line for confirmation dialogs and logs. Always English, like the logs: commands come from
    /// links, scripts and agents too (#41).
    public var summary: String {
        Loc.inEnglish { englishSummary }
    }

    private var englishSummary: String {
        switch self {
        case .getStatus: return "Read status"
        case .listRules: return "List rules"
        case .listModules: return "List modules"
        case .listSystemGestures: return "List macOS trackpad gestures"
        case .listShortcuts: return "Read the list of keyboard shortcuts"
        case .listSystemLevels: return "Read which levels (brightness, volume) edge slides can change"
        case .runRule(let name): return "Run rule “\(name)”"
        case .runActions(let actions): return "Run: " + actions.map(\.title).joined(separator: ", ")
        case .upsertRule(let rule, _): return "Save rule: " + rule.sentence
        case .importRules(let rules): return "Import \(rules.count) rule(s)"
        case .deleteRule(let id): return "Delete rule \(id.uuidString)"
        case .setRuleEnabled(let id, let enabled): return (enabled ? "Enable" : "Disable") + " rule \(id.uuidString)"
        case .setModuleEnabled(let id, let enabled): return (enabled ? "Enable" : "Disable") + " module \(id)"
        case .updateGestureSettings: return "Change gesture thresholds"
        case .setPaused(let paused): return paused ? "Pause Dexterity" : "Resume Dexterity"
        case .reloadConfig: return "Reload configuration"
        case .startTouchRecording: return "Start touch recording"
        case .stopTouchRecording: return "Stop touch recording"
        case .setLaunchAtLogin(let enabled): return enabled ? "Open Dexterity at login" : "Do not open Dexterity at login"
        case .startTriggerRecording: return "Record the next gesture or key combo"
        case .cancelTriggerRecording: return "Cancel trigger recording"
        case .listShapes: return "Read your own drawn shapes"
        case .startMacroRecording: return "Record keys and clicks for a macro"
        case .stopMacroRecording: return "Stop recording a macro"
        case .cancelMacroRecording: return "Discard a macro recording"
        case .getMacroRecording: return "Read how far a macro recording is"
        case .startShapeRecording: return "Record a drawing for a new shape"
        case .cancelShapeRecording: return "Stop recording a drawing"
        case .saveShape: return "Save a drawn shape"
        case .deleteShape: return "Delete a drawn shape"
        case .listKeyRemaps: return "Read your key remaps"
        case .getFunctionKeys: return "Read whether F1 to F12 are function keys"
        case .refreshKeyboards: return "Read which keyboards are connected"
        case .saveKeyRemaps(let remaps): return "Save \(remaps.count) key remap(s)"
        case .getHyperSuper: return "Read the Hyper and Super key settings"
        case .saveHyperSuper: return "Save the Hyper and Super key settings"
        case .getKeyPresses: return "Read the tap-hold key settings"
        case .saveKeyPresses: return "Save the tap-hold key settings"
        case .listSnippets: return "Read your snippets"
        case .saveSnippet: return "Save a snippet"
        case .deleteSnippet: return "Delete a snippet"
        case .setSnippetEnabled(_, let enabled): return (enabled ? "Enable" : "Disable") + " a snippet"
        case .approveSnippets(let fingerprints): return "Approve \(fingerprints.count) snippet(s)"
        case .importSnippets(let snippets): return "Import \(snippets.count) snippet(s)"
        case .insertSnippetFromMenu: return "Insert a snippet"
        case .closeSnippetMenu: return "Close the snippets panel"
        case .listKeyboardLayouts: return "Read which keyboard layouts are switched on"
        case .getLayoutSettings: return "Read the settings of keyboard layouts per app"
        case .saveLayoutSettings: return "Save the settings of keyboard layouts per app"
        case .getMenuShortcutsSettings: return "Read the settings of the menu shortcuts"
        case .saveMenuShortcutsSettings: return "Save the settings of the menu shortcuts"
        case .getKeepAwake: return "Read the Keep Awake settings and what holds the Mac awake"
        case .saveKeepAwake: return "Save the Keep Awake settings"
        case .holdAwake(let duration):
            return duration.seconds.map { "Keep the Mac awake for \(Int($0 / 60)) minutes" } ?? "Keep the Mac awake until switched off"
        case .releaseAwake: return "Stop keeping the Mac awake by hand"
        case .getMacLoad: return "Read the Mac load settings and readings"
        case .getFans: return "Read the fans and temperatures"
        case .setFanControl(let enabled): return enabled ? "Switch fan control on" : "Switch fan control off"
        case .setFanProfile(let profile): if case .preset = profile { return "Set the fans to a profile of the user's own" }
            return "Set the fans to \(profile)"
        case .checkFans: return "Check the fans"
        case .toggleFanBoost: return "Fan Boost"
        case .getWindowSettings: return "Read the window settings"
        case .saveWindowSettings: return "Save the window settings"
        case .getScrollSettings: return "Read the wheel settings"
        case .saveScrollSettings: return "Save the wheel settings"
        case .getPointerSettings: return "Read the pointer settings"
        case .savePointerSettings: return "Save the pointer settings"
        case .getWindowLayouts: return "Read the window layouts"
        case .saveWindowLayout: return "Save a window layout"
        case .deleteWindowLayout: return "Delete a window layout"
        case .setWindowLayoutAutomatic, .setWindowLayoutOpensApps: return "Change a window layout"
        case .restoreWindowLayout: return "Restore a window layout"
        case .saveFanPresets: return "Save the fan profiles"
        case .allowFanHelper: return "Set up the fan helper"
        case .setFansOnScreen(let active): return active ? "Read the fans while they are shown" : "Stop reading the fans"
        case .getQuickActions: return "Read the quick actions"
        case .getMicrophone: return "Read the microphone settings"
        case .saveMicrophone: return "Save the microphone settings"
        case .getRadialMenu: return "Read the radial menu"
        case .saveRadialMenu: return "Save the radial menu"
        case .runRadialItem: return "Run a rule of the radial menu"
        case .getAppVolumes: return "Read the app volumes"
        case .setAppVolume: return "Set an app's volume"
        case .saveQuickActions: return "Save the quick actions settings"
        case .performQuickAction(let action): return "Quick action: \(action.rawValue)"
        case .dismissQuickNotice: return "Dismiss the quick actions message"
        case .confirmEmptyTrash: return "Empty the Trash"
        case .cancelEmptyTrash: return "Do not empty the Trash"
        case .saveMacLoad: return "Save the Mac load settings"
        case .setMacSectionOnScreen(let active): return active ? "Read the Mac's load while it is shown" : "Stop reading the Mac's load for the menu"
        case .requestAccessibility: return "Ask macOS for the Accessibility permission"
        case .getVariables: return "Read which variables (modes) are on"
        case .turnAllVariablesOff: return "Turn all variables (modes) off"
        case .getLayers: return "Read the layer settings"
        case .saveLayers: return "Save the layer settings"
        case .getQuitProtection: return "Read the quit and close protection settings"
        case .saveQuitProtection: return "Save the quit and close protection settings"
        case .getCleaningLock: return "Read the cleaning lock"
        case .saveCleaningLock: return "Save the cleaning lock settings"
        case .startCleaningLock: return "Lock the keyboard for cleaning"
        case .endCleaningLock: return "End the cleaning lock"
        case .getProblemReport:
            return "Read the problem report: Dexterity and macOS versions, Mac model, modules on, "
                + "the last crash (time, exception, stack) and the newest touch recording's file name"
        case .markCrashReportShown: return "Do not offer the last crash report again"
        case .listUnreadableRules:
            return "Read the rules that could not be read, with their JSON as written in the rules file "
                + "(it may hold scripts and text you typed)"
        case .deleteUnreadableRule(let id):
            return "Delete rule \(id.position + 1), which could not be read, from the rules file"
        case .listWaitingRules: return "List the rules that wait for approval"
        case .approveRules(let fingerprints):
            return "Approve \(fingerprints.count) rule(s) that run commands or press keys"
        case .setTouchVisualizer(let active):
            return active ? "Show live finger positions in the Touch Visualizer" : "Stop the Touch Visualizer"
        case .setGestureCheck(let arm, let holdRules):
            if arm.isEmpty && !holdRules { return "End the gesture check" }
            return "Gesture check: watch for \(arm.count) gesture(s)" + (holdRules ? " and hold every rule back" : "")
        case .saveGestureCheck(let run, _):
            return "Save the results of gesture check \(run)"
        }
    }

    /// Rules that could not be read are for the user to see and fix in the Rules window (ADR-0033):
    /// their JSON is unchecked text from the file, which the status never shows (ADR-0030).
    public var isUnreadableRuleAccess: Bool {
        switch self {
        case .listUnreadableRules, .deleteUnreadableRule: return true
        default: return false
        }
    }

    /// Approving rules is for the user in the Rules window only (ADR-0034).
    public var isApproval: Bool {
        if case .approveRules = self { return true }
        return false
    }

    /// Live finger positions are for the Touch Visualizer window only (#54, ADR-0015, ADR-0037).
    public var isTouchVisualizer: Bool {
        if case .setTouchVisualizer = self { return true }
        return false
    }

    /// The gesture check lives in the Touch Visualizer window (#79, ADR-0045): it holds rules back and sees what the
    /// visualizer sees.
    public var isGestureCheck: Bool {
        switch self {
        case .setGestureCheck, .saveGestureCheck: return true
        // A touch recording into a run's folder is the check's own; an ordinary one is not.
        case .startTouchRecording(_, .some): return true
        default: return false
        }
    }

    /// Own drawn shapes are for the app's own windows (ADR-0046): a drawing is read from the trackpad like the visualizer's
    /// fingers, and a shape's name and points are the user's (ADR-0015).
    public var isShapeCommand: Bool {
        switch self {
        case .listShapes, .startShapeRecording, .cancelShapeRecording, .saveShape, .deleteShape: return true
        default: return false
        }
    }

    /// Key remaps are the user's own setup (#103): a key that becomes another is kept off every other transport, which
    /// could otherwise take a key away.
    public var isKeyRemapCommand: Bool {
        switch self {
        case .listKeyRemaps, .refreshKeyboards, .saveKeyRemaps, .getHyperSuper, .saveHyperSuper, .getKeyPresses, .saveKeyPresses, .getLayers, .saveLayers, .getQuitProtection, .saveQuitProtection, .getFunctionKeys: return true
        default: return false
        }
    }

    /// Only the app's own windows may send it: approvals (ADR-0034), the touch visualizer (ADR-0037) and its
    /// gesture check (ADR-0045), own shapes (ADR-0046) and key remaps (#103).
    public var isUIOnly: Bool { isApproval || isTouchVisualizer || isGestureCheck || isShapeCommand || isKeyRemapCommand || isVariableCommand || isSnippetCommand || isShortcutList || isLayoutList || isAccessibilityRequest || isCleaningCommand || isMacroRecordingCommand || isKeepAwakeSettings || isMacLoadCommand || isQuickActionsCommand || isFansCommand || isWindowsCommand || isMenuShortcutsCommand || isImport }

    private var isImport: Bool {
        if case .importRules = self { return true }
        return false
    }

    /// Recording a macro writes down what the user types (ADR-0061 part 2): never for a link, a script, a local program or
    /// an agent.
    public var isMacroRecordingCommand: Bool {
        switch self {
        case .startMacroRecording, .stopMacroRecording, .cancelMacroRecording, .getMacroRecording: return true
        default: return false
        }
    }

    /// The cleaning lock takes the keyboard away (ADR-0060): never for a link, a script, a local program or an agent.
    public var isCleaningCommand: Bool {
        switch self {
        case .getCleaningLock, .saveCleaningLock, .startCleaningLock, .endCleaningLock: return true
        default: return false
        }
    }

    /// A system prompt is for the user's own click (#156).
    public var isAccessibilityRequest: Bool {
        if case .requestAccessibility = self { return true }
        return false
    }

    /// The settings of Keep Awake and the chosen apps in them (#172).
    public var isKeepAwakeSettings: Bool {
        switch self {
        case .getKeepAwake, .saveKeepAwake: return true
        default: return false
        }
    }

    /// The quick actions of the menu and the answer to the question about the Trash (#172): the user's own clicks.
    public var isQuickActionsCommand: Bool {
        switch self {
        case .getRadialMenu, .saveRadialMenu, .runRadialItem, .getMicrophone, .saveMicrophone, .getAppVolumes, .setAppVolume, .getQuickActions, .saveQuickActions, .performQuickAction, .dismissQuickNotice, .confirmEmptyTrash, .cancelEmptyTrash:
            return true
        default: return false
        }
    }

    /// What the Mac is busy with, and which apps (#172).
    public var isMacLoadCommand: Bool {
        switch self {
        case .getMacLoad, .saveMacLoad, .setMacSectionOnScreen: return true
        default: return false
        }
    }

    /// The Mac's fans and temperatures: for the app's windows (ADR-0065).
    /// The settings of the module "Windows" (ADR-0066).
    public var isWindowsCommand: Bool {
        switch self {
        case .getWindowSettings, .saveWindowSettings, .getWindowLayouts, .saveWindowLayout, .deleteWindowLayout,
             .setWindowLayoutAutomatic, .setWindowLayoutOpensApps, .restoreWindowLayout, .getScrollSettings, .saveScrollSettings,
             .getPointerSettings, .savePointerSettings: return true
        default: return false
        }
    }

    public var isFansCommand: Bool {
        switch self {
        case .getFans, .setFansOnScreen, .setFanControl, .setFanProfile, .checkFans, .toggleFanBoost, .saveFanPresets, .allowFanHelper: return true
        default: return false
        }
    }

    /// The user's keyboard layouts (ADR-0055 point 9).
    public var isLayoutList: Bool {
        switch self {
        case .listKeyboardLayouts, .getLayoutSettings, .saveLayoutSettings: return true
        default: return false
        }
    }

    /// The settings of "Menu shortcuts" name apps of the user's (ADR-0057).
    public var isMenuShortcutsCommand: Bool {
        switch self {
        case .getMenuShortcutsSettings, .saveMenuShortcutsSettings: return true
        default: return false
        }
    }

    /// The list of shortcuts says which rules the user has and how macOS is set up (#113).
    public var isShortcutList: Bool {
        if case .listShortcuts = self { return true }
        return false
    }

    /// Snippets are the user's own texts, typed for them (#109, ADR-0054).
    public var isSnippetCommand: Bool {
        switch self {
        case .listSnippets, .saveSnippet, .deleteSnippet, .setSnippetEnabled, .approveSnippets, .importSnippets,
             .insertSnippetFromMenu, .closeSnippetMenu: return true
        default: return false
        }
    }

    /// Variables are the user's own modes (#108, ADR-0053): their names are the user's words, and clearing them changes how the
    /// keyboard behaves.
    public var isVariableCommand: Bool {
        switch self {
        case .getVariables, .turnAllVariablesOff: return true
        default: return false
        }
    }

    /// Problem reports are for the user to read before anything leaves the Mac (ADR-0015).
    public var isProblemReport: Bool {
        switch self {
        case .getProblemReport, .markCrashReportShown: return true
        default: return false
        }
    }
}

public enum RiskLevel: Int, Codable, Comparable, Sendable {
    /// Reads state only.
    case read = 0
    /// Runs something the user already set up.
    case run = 1
    /// Changes rules or settings.
    case modify = 2
    /// Runs arbitrary code (shell, AppleScript) or saves a rule that does.
    case execute = 3

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Where a command came from. The farther from the user, the less it may do without asking (ADR-0016).
public enum Transport: String, Codable, Sendable {
    case ui, cli, url, http, mcp

    public enum Decision: Equatable, Sendable {
        case allow
        case confirm
        case deny
    }

    public func decision(for command: Command) -> Decision {
        let risk = command.risk
        // Only the user in the app approves rules (ADR-0034): never a script, a link, a local process or an
        // AI agent, not even with a confirmation, which the program asking could click itself. Live finger
        // positions go to the app's Touch Visualizer window only (ADR-0037).
        if command.isUIOnly { return self == .ui ? .allow : .deny }
        // A variable is set by a rule the user wrote, or by the user: not from a link, a script, a local program or an agent
        // (ADR-0053 point 9). Running an allowed rule by name, which may set one, stays as it is.
        if case .runActions(let actions) = command, actions.contains(where: \.changesVariable) { return self == .ui ? .allow : .deny }
        // The same for the cleaning lock as an action (ADR-0060): only the app, or a rule of the user's that he triggers.
        if case .runActions(let actions) = command, actions.contains(.lockForCleaning) { return self == .ui ? .allow : .deny }
        // Emptying the Trash cannot be undone (ADR-0062 point 6): only the app starts it.
        if case .runActions(let actions) = command, actions.contains(.system(command: .emptyTrash)) { return self == .ui ? .allow : .deny }
        switch self {
        case .ui, .cli:
            // The user at the keyboard, or a socket readable only by the user.
            return .allow
        case .url:
            // Any web page can open a URL: only rules marked allowExternalRun (checked by the engine).
            if case .runRule = command { return .allow }
            return .deny
        case .http, .mcp:
            // Another program or an AI agent gets what `dex` offers and no more (ADR-0073): no rule contents (D2), nothing
            // saved and no keys (D3). An agent asks the user before anything runs or changes.
            switch command {
            case .getStatus: return .allow
            case .runRule, .holdAwake, .releaseAwake: return self == .http ? .allow : .confirm
            default: return .deny
            }
        }
    }

    /// Whether this transport may run a saved rule, after `decision(for: .runRule)` let the command in.
    /// `runRule` itself is only `.run` risk, so the rule's own actions decide (ADR-0016).
    public func mayRun(_ rule: Rule) -> Bool {
        // A rule that takes the keyboard away is run by the user's own keys, fingers or menu, never from outside (ADR-0060).
        if self != .ui, rule.actions.contains(.lockForCleaning) { return false }
        // Nor one that empties the Trash, though the app asks before it does (ADR-0062 point 6).
        if self != .ui, rule.actions.contains(.system(command: .emptyTrash)) { return false }
        switch self {
        case .ui, .cli:
            return true
        case .url:
            // The user opted in per rule, code included.
            return rule.allowExternalRun
        case .http:
            // Opened to the outside by the user, and never code, not even through a saved rule.
            return rule.allowExternalRun && !rule.executesCode
        case .mcp:
            // `decision(for:)` already required the user's confirmation; still only a rule opened to the outside.
            return rule.allowExternalRun
        }
    }
}

public struct ModuleInfo: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var enabled: Bool
    public var running: Bool
    public var missingPermissions: [String]

    public init(id: String, title: String, enabled: Bool, running: Bool, missingPermissions: [String]) {
        self.id = id
        self.title = title
        self.enabled = enabled
        self.running = running
        self.missingPermissions = missingPermissions
    }
}

/// A variable that is not `off` (#108, ADR-0053), as the menu lists it.
public struct ActiveVariable: Codable, Hashable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public struct EngineStatus: Codable, Hashable, Sendable {
    public var paused: Bool
    public var accessibilityGranted: Bool
    /// How far the permission goes (#156): `accessibilityGranted` is true only for `.all`. nil while not known (an older engine).
    public var accessibility: AccessibilityAccess?
    public var trackpadDevices: Int
    public var keyboardTapActive: Bool
    public var recordingTouches: Bool
    /// A trigger recording is in progress. Only this flag: what was recorded never appears in status.
    public var recordingTrigger: Bool
    public var lastEvent: String
    public var configError: String?
    /// One line per rule in the active rules file that could not be read and is off (#21), e.g.
    /// `Rule 3 “Quit”: trigger.trackpadTap.zone: unknown or invalid value`, at the rule's index in the
    /// file as last loaded or saved. Names and coding keys only (ADR-0015).
    public var unreadableRules: [String]
    /// Read from the system on every status refresh (SMAppService is the source of truth).
    public var launchAtLogin: LaunchAtLoginState
    /// A crash from the previous run waits to be shown (#10). The report itself comes from
    /// `getProblemReport`, never with the status.
    public var crashReportPending: Bool
    /// How many rules wait for an approval (ADR-0034). The number only, never which or what (ADR-0015).
    public var waitingRules: Int
    /// Approvals cannot be kept in the keychain: why (a keychain error, no group in this build). What the
    /// user approves then lasts until Dexterity quits. nil when approvals are kept.
    public var approvalStoreProblem: String?
    /// Whether a Force Click can happen now (#56): a trackpad with Force Touch is connected and Force Click is
    /// on in Trackpad settings. nil while not known. Read-only, from the devices and the setting.
    public var forceClick: ForceClickAvailability?
    /// The macOS settings that make clicks from touches alone that are on (#56): while any is, no click is
    /// kept back. nil while not known (an older engine). Read-only, from Trackpad settings.
    public var clicksWithoutTheButton: [ButtonlessClickSetting]?
    /// A step of the gesture check holds every rule back (#79, ADR-0045) while `paused`, the user's own Pause,
    /// may be off: the menu says so, or a check left open behind other windows would look like a dead app.
    /// nil while not known (an older engine).
    public var rulesHeldByGestureCheck: Bool?
    /// Counts up whenever the known drawn shapes change (ADR-0046): the app lists them again then. Never the shapes
    /// themselves (ADR-0015). nil while not known (an older engine).
    public var shapesRevision: Int?
    /// Why Dexterity's key remaps are not all on (#67): another app already maps a key, or the key mapping that is on
    /// could not be read. A translated sentence for the menu; nil when there is nothing to say.
    public var keyRemapProblem: String?
    /// Counts up whenever the remaps or the keyboards read last change (#103): the Rules window reads them again then.
    /// Never the remaps themselves. nil while not known (an older engine).
    public var keyRemapsRevision: Int?
    /// How many variables are not `off` (#108, ADR-0053): the number only, never their names (ADR-0015); the menu asks `getVariables`
    /// for them while it is open. nil while not known (an older engine).
    public var variablesOn: Int?
    /// How many snippets wait for an approval (ADR-0054). The number only. nil while not known (an older engine).
    public var waitingSnippets: Int?
    /// Counts up whenever the snippets or their approvals change. nil while not known.
    public var snippetsRevision: Int?
    /// Counts up whenever a variable changes value (#108): the menu reads the list again then. Never the variables themselves.
    public var variablesRevision: Int?
    /// Whether the Mac is held awake, by what kind of reason and until when (#172). nil while the module does not run.
    public var keepAwake: KeepAwakeStatus?
    /// Counts up whenever anything of the module "Keep Awake" changes: the menu and Settings read it again then.
    public var keepAwakeRevision: Int?
    /// The profile and Boost of the fans (ADR-0065); nil while they cannot be controlled.
    public var fans: FanStatus?
    /// Counts up whenever the settings of "Mac load" change. Never a reading (ADR-0015).
    public var macLoadRevision: Int?
    /// Counts up whenever anything of "Quick actions" changes (#172); never what. Read it with `getQuickActions`.
    public var quickActionsRevision: Int?

    public init(
        paused: Bool = false,
        accessibilityGranted: Bool = false,
        trackpadDevices: Int = 0,
        keyboardTapActive: Bool = false,
        recordingTouches: Bool = false,
        recordingTrigger: Bool = false,
        lastEvent: String = "—",
        configError: String? = nil,
        unreadableRules: [String] = [],
        launchAtLogin: LaunchAtLoginState = .disabled,
        crashReportPending: Bool = false,
        waitingRules: Int = 0,
        approvalStoreProblem: String? = nil,
        forceClick: ForceClickAvailability? = nil,
        clicksWithoutTheButton: [ButtonlessClickSetting]? = nil,
        rulesHeldByGestureCheck: Bool? = nil,
        shapesRevision: Int? = nil,
        keyRemapProblem: String? = nil,
        keyRemapsRevision: Int? = nil,
        variablesOn: Int? = nil,
        variablesRevision: Int? = nil,
        waitingSnippets: Int? = nil,
        snippetsRevision: Int? = nil
    ) {
        self.waitingSnippets = waitingSnippets
        self.snippetsRevision = snippetsRevision
        self.paused = paused
        self.accessibilityGranted = accessibilityGranted
        self.trackpadDevices = trackpadDevices
        self.keyboardTapActive = keyboardTapActive
        self.recordingTouches = recordingTouches
        self.recordingTrigger = recordingTrigger
        self.lastEvent = lastEvent
        self.configError = configError
        self.unreadableRules = unreadableRules
        self.launchAtLogin = launchAtLogin
        self.crashReportPending = crashReportPending
        self.waitingRules = waitingRules
        self.approvalStoreProblem = approvalStoreProblem
        self.forceClick = forceClick
        self.clicksWithoutTheButton = clicksWithoutTheButton
        self.rulesHeldByGestureCheck = rulesHeldByGestureCheck
        self.shapesRevision = shapesRevision
        self.keyRemapProblem = keyRemapProblem
        self.keyRemapsRevision = keyRemapsRevision
        self.variablesOn = variablesOn
        self.variablesRevision = variablesRevision
    }
}

/// The user's own shapes as `listShapes` answers (ADR-0046).
public struct ShapeList: Codable, Hashable, Sendable {
    /// The shapes in use, with the ready-made ones.
    public var library: ShapeLibrary
    /// Shapes in shapes.json that cannot be read: kept as they are, never used.
    public var unreadable: Int
    /// Readable shapes beyond the 24 that are used: kept, not used.
    public var unused: Int

    public init(library: ShapeLibrary, unreadable: Int = 0, unused: Int = 0) {
        self.library = library
        self.unreadable = unreadable
        self.unused = unused
    }
}

/// What happens while a new shape is being recorded (ADR-0046). Delivered once each, in order, on the main thread.
public enum ShapeRecordingEvent: Hashable, Sendable {
    /// A drawing that passed every check, as a sample (y up, in the unit box).
    case drawn([ShapePoint])
    /// A touch that was no drawing, and why.
    case rejected(GestureMiss)
    /// The drawing that counts, as far as it has come, newest only; nil when it is over. Never kept.
    case live(ShapeLive?)
    /// The recording ended, whichever way (cancelled, saved, Pause, sleep, Quit, a module that stopped). The last event.
    case ended
}

public enum CommandResult: Codable, Hashable, Sendable {
    case ok
    case status(EngineStatus)
    case rules([Rule])
    case modules([ModuleInfo])
    case systemGestures([SystemGestureUse])
    /// `listShortcuts` (#113).
    case shortcuts([ShortcutRow])
    /// `listKeyboardLayouts` (#110): the layouts switched on, in macOS's order.
    case keyboardLayouts([KeyboardLayoutInfo])
    /// `getLayoutSettings` (ADR-0055).
    case layoutSettings(LayoutSettingsState)
    /// `getMenuShortcutsSettings`.
    case menuShortcutsSettings(MenuShortcutsSettingsState)
    /// `getKeepAwake`.
    case keepAwake(KeepAwakeState)
    /// `getMacLoad`.
    case macLoad(MacLoadState)
    /// `getFans`.
    case fans(FansState)
    /// `getWindowSettings`.
    case windowSettings(WindowSettings, macOSTiles: Bool)
    /// `getScrollSettings`.
    case scrollSettings(ScrollSettings)
    /// `getPointerSettings`; `mice`: how many have the chosen values, nil until known or when nothing is chosen.
    case pointerSettings(PointerSettings, mice: Int?)
    /// `getWindowLayouts`.
    case windowLayouts([WindowLayout])
    /// `getQuickActions`.
    case quickActions(QuickActionsState)
    case appVolumes(AppVolumeState)
    case radialMenu(RadialMenuState)
    case microphone(MicrophoneState)
    /// `listSystemLevels`: every level, with why it cannot be changed if it cannot.
    case systemLevels([SystemLevelInfo])
    case recordingSaved(path: String)
    /// `saveGestureCheck`: the run's folder.
    case gestureCheckSaved(folder: String)
    /// `getProblemReport`. `latestTouchRecording` is the file name only (never a path, which would name
    /// the user's home folder), for the window's "Show in Finder"; it is never part of the report.
    /// Everything in here may leave the Mac on a confirmed MCP call: the report's fields, the crash's
    /// time (`CrashDetails.date`, used to mark it shown) and that file name (ADR-0031).
    case problemReport(ProblemReport, latestTouchRecording: String?)
    /// `listUnreadableRules`: in file order, with their JSON (ADR-0033).
    case unreadableRules([UnreadableRule])
    /// `listWaitingRules`: in file order (ADR-0034).
    case waitingRules([WaitingRule])
    /// `startMacroRecording`: the number of this recording.
    case macroRecordingStarted(number: Int)
    /// `getMacroRecording`: nil when none is under way.
    case macroRecording(MacroRecordingProgress?)
    /// `listShapes`: the user's own shapes (ADR-0046).
    case shapes(ShapeList)
    /// `listKeyRemaps`: the user's key remaps (#103).
    case keyRemaps(KeyRemapState)
    /// `getFunctionKeys`: true if F1 to F12 work as F1 to F12, false while macOS uses them for brightness, volume and so on.
    case functionKeys(standard: Bool)
    /// `getHyperSuper`: the settings and why one that is on does not work (#105).
    case hyperSuper(HyperSuperState)
    /// `getKeyPresses`: the tap-hold keys, the times, and why a key that is on does not work (#106).
    case keyPresses(KeyPressState)
    /// `getVariables`: the variables that are not `off`, by name (#108).
    case variables([ActiveVariable])
    /// `listSnippets` (#109).
    case snippets(SnippetList)
    /// `getLayers`: the layers, and why a layer or a remap that is on does not work (#107).
    case layers(LayerState)
    /// `getQuitProtection`.
    case quitProtection(QuitProtectionState)
    /// `getCleaningLock`.
    case cleaningLock(CleaningLockState)
    /// The transport must show `summary` to the user and resend the command with confirmation.
    case needsConfirmation(summary: String)
    case denied(reason: String)
    case failed(message: String)
}
