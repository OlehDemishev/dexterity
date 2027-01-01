import AppKit
import DexterityCore

/// Performs one kind of action. Modules contribute handlers (ADR-0002).
/// `perform` is called on the actions queue; use `onMain` for AppKit work.
/// Keep calls into other processes (Accessibility) off main, with a timeout: a hung app must not freeze
/// the UI (see WindowMinimizer). `onMain` is `main.sync`; that is safe because main never waits on this queue.
public protocol ActionHandler: AnyObject {
    func handles(_ action: Action) -> Bool
    func perform(_ action: Action)
}

/// Runs a rule's actions in order on a serial queue, so a long action never blocks the input thread
/// and two rules never interleave (ADR-0006).
final class ActionExecutor {
    private let queue = DispatchQueue(label: "app.dexterity.actions", qos: .userInitiated)
    private var handlers: [ActionHandler] = []
    /// Posts the keys of "Press several keys". The default posts nothing, so a test never posts a real key; the engine sets the real
    /// one only for `EngineDependencies.live`. Set once, before the first action runs.
    var keySender: KeySending = NoKeySending()
    /// True once no more keys of a sequence may be posted: Pause, sleep, the keyboard module stopping, Quit. Set once.
    var shouldStopKeys: () -> Bool = { false }
    /// Hands "Play macro" to its player (#114) with the rest of the rule's actions, which run after it got to its end and are
    /// dropped if it did not. Set once. Without one the macro and the rest are dropped.
    var playMacro: (Macro, _ rest: [Action], MacroTicket) -> Void = { _, _, _ in }

    func setHandlers(_ newHandlers: [ActionHandler]) {
        queue.async { self.handlers = newHandlers }
    }

    /// Runs `body` after every action queued so far (tests wait with it instead of a pause).
    func afterQueuedActions(_ body: @escaping () -> Void) {
        queue.async(execute: body)
    }

    /// `ticket`: what was so when the actions were decided, for a macro among them; without one it does not play.
    func run(_ actions: [Action], ticket: MacroTicket? = nil) {
        queue.async {
            for (index, action) in actions.enumerated() {
                if case .delay(let seconds) = action {
                    Thread.sleep(forTimeInterval: max(0, min(seconds, 30)))
                    continue
                }
                // Follows a finger (ADR-0036): only `Slider` runs it, never as a one-off.
                if action.isContinuous { continue }
                // A variable changed where the rule was decided (ADR-0053 point 3); it is never run from this queue.
                if action.changesVariable { continue }
                if case .playMacro(let macro) = action {
                    // Its own queue plays it: a long macro never holds back another rule's actions.
                    if let ticket { self.playMacro(macro, Array(actions[(index + 1)...]), ticket) }
                    return
                }
                if case .pressKeys(let combos) = action {
                    // A sequence that was cut short (Pause, sleep, Quit, a key that cannot be posted) ends the rest of this rule's actions
                    // too: what comes after the keys was meant to follow all of them.
                    let posted = KeySequence.press(combos, with: self.keySender, shouldStop: self.shouldStopKeys)
                    if posted < min(combos.count, VariableRules.maxPressedKeys) { return }
                    continue
                }
                guard let handler = self.handlers.first(where: { $0.handles(action) }) else {
                    dexLog("Dexterity: no handler for action \(action.title)")
                    continue
                }
                handler.perform(action)
            }
        }
    }
}

// MARK: - Built-in handlers

/// Quit, hide, close, open.
final class AppActionHandler: ActionHandler {
    func handles(_ action: Action) -> Bool {
        switch action {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .openApp, .openURL:
            return true
        default:
            return false
        }
    }

    func perform(_ action: Action) {
        onMain {
            let workspace = NSWorkspace.shared
            let front = workspace.frontmostApplication
            switch action {
            case .quitFrontApp:
                // Normal quit: the app asks about unsaved changes.
                if let front, !isProtected(front) { _ = front.terminate() }
            case .forceQuitFrontApp:
                if let front, !isProtected(front) { _ = front.forceTerminate() }
            case .hideFrontApp:
                _ = front?.hide()
            case .closeFrontWindow:
                KeySender.send(KeyCombo(key: "w", modifiers: [.cmd]))
            case .openApp(let bundleID):
                if let url = workspace.urlForApplication(withBundleIdentifier: bundleID) {
                    workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
                } else {
                    dexLog("Dexterity: app \(bundleID) not found")
                }
            case .openURL(let string):
                // Trimmed as `Action.executesCode` reads it, so the link judged is the link opened.
                if let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) { workspace.open(url) }
            default:
                break
            }
        }
    }

    /// Dexterity itself and Finder are never quit by a gesture.
    private func isProtected(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == Bundle.main.bundleIdentifier || app.bundleIdentifier == "com.apple.finder"
    }
}

final class KeyActionHandler: ActionHandler {
    func handles(_ action: Action) -> Bool {
        if case .sendShortcut = action { return true }
        return false
    }

    func perform(_ action: Action) {
        if case .sendShortcut(let combo) = action { KeySender.send(combo) }
    }
}

final class ScriptActionHandler: ActionHandler {
    func handles(_ action: Action) -> Bool {
        switch action {
        case .runShell, .runAppleScript: return true
        default: return false
        }
    }

    func perform(_ action: Action) {
        switch action {
        case .runShell(let command):
            Shell.run(command)
        case .runAppleScript(let source):
            // NSAppleScript is not thread-safe.
            onMain {
                var error: NSDictionary?
                _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
                if let error { dexLog("Dexterity: AppleScript error: \(error)") }
            }
        default:
            break
        }
    }
}

final class SystemActionHandler: ActionHandler {
    func handles(_ action: Action) -> Bool {
        if case .system = action { return true }
        return false
    }

    func perform(_ action: Action) {
        guard case .system(let command) = action else { return }
        switch command {
        case .missionControl:
            onMain {
                let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
        case .lockScreen:
            KeySender.send(KeyCombo(key: "q", modifiers: [.ctrl, .cmd]))
        case .sleepDisplay:
            // The system tool itself, not through a login shell: the user's shell profile and PATH play no part.
            Shell.runTool("/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .fanBoost, .fansMacOS, .fansSilent, .fansAdaptive, .fansTurbo:
            // The engine's own handler (`FanActionHandler`), which comes first.
            break
        case .previousSpace, .nextSpace, .toggleMicrophone, .cleanLink,
             .screenshotToClipboard, .screenshotToFile, .recordScreen, .copyTextFromScreen, .pickColor, .showClipboardHistory, .showShelf, .showScratchpad, .showPorts, .showUninstaller, .showCleaner, .showHomebrew, .finderCut, .finderPaste, .finderNewFile, .showCommandBar, .showRadialMenu:
            // The engine's own handlers (`SpaceActionHandler`, `EngineCommandHandler`), which come first.
            break
        case .toggleDarkMode, .ejectDisks, .emptyTrash:
            // The engine's own handler (`QuickActionHandler`), which comes first.
            break
        }
    }
}

/// The fan profiles and Boost (ADR-0065): the engine's, which knows whether the fans can be controlled.
final class FanActionHandler: ActionHandler {
    private let performCommand: (SystemCommand) -> Void

    init(perform: @escaping (SystemCommand) -> Void) {
        performCommand = perform
    }

    func handles(_ action: Action) -> Bool {
        if case .system(let command) = action { return command.isFanCommand }
        return false
    }

    func perform(_ action: Action) {
        if case .system(let command) = action { performCommand(command) }
    }
}

/// Going to the Space beside this one (ADR-0066 point 8): the engine's, which reads the user's shortcut.
final class SpaceActionHandler: ActionHandler {
    private let performCommand: (SystemCommand) -> Void

    init(perform: @escaping (SystemCommand) -> Void) {
        performCommand = perform
    }

    func handles(_ action: Action) -> Bool {
        if case .system(let command) = action { return command.isSpaceCommand }
        return false
    }

    func perform(_ action: Action) {
        if case .system(let command) = action { performCommand(command) }
    }
}

/// One system command the engine performs itself and answers with a word on screen.
final class EngineCommandHandler: ActionHandler {
    private let command: SystemCommand
    private let run: () -> Void

    init(_ command: SystemCommand, run: @escaping () -> Void) {
        (self.command, self.run) = (command, run)
    }

    func handles(_ action: Action) -> Bool { action == .system(command: command) }

    func perform(_ action: Action) { run() }
}

/// Dark Mode, ejecting and the Trash (#172): the engine's, which asks before it empties.
final class QuickActionHandler: ActionHandler {
    private let performCommand: (SystemCommand) -> Void

    init(perform: @escaping (SystemCommand) -> Void) {
        performCommand = perform
    }

    func handles(_ action: Action) -> Bool { action.isQuickAction }

    func perform(_ action: Action) {
        if case .system(let command) = action { performCommand(command) }
    }
}

/// Shows text through the app's HUD (the engine has no UI of its own).
final class HUDActionHandler: ActionHandler {
    private let show: (String) -> Void

    init(show: @escaping (String) -> Void) {
        self.show = show
    }

    func handles(_ action: Action) -> Bool {
        if case .showHUD = action { return true }
        return false
    }

    func perform(_ action: Action) {
        if case .showHUD(let text) = action {
            DispatchQueue.main.async { self.show(text) }
        }
    }
}

/// "Show snippets" (#109): asks the engine to open its panel.
final class SnippetMenuActionHandler: ActionHandler {
    private let show: () -> Void

    init(show: @escaping () -> Void) {
        self.show = show
    }

    func handles(_ action: Action) -> Bool { action == .showSnippets }

    func perform(_ action: Action) { show() }
}

/// "Show menu shortcuts" (#113): the engine's, since the panel is not a module's to open while it may not.
final class MenuShortcutsActionHandler: ActionHandler {
    private let show: () -> Void

    init(show: @escaping () -> Void) {
        self.show = show
    }

    func handles(_ action: Action) -> Bool { action == .showMenuShortcuts }

    func perform(_ action: Action) { show() }
}

/// "Lock for cleaning" (#112): the engine's, since it shows windows and ends what is under way.
final class CleaningActionHandler: ActionHandler {
    private let start: () -> Void

    init(start: @escaping () -> Void) {
        self.start = start
    }

    func handles(_ action: Action) -> Bool { action == .lockForCleaning }

    func perform(_ action: Action) { start() }
}

/// "Switch keyboard layout" (#110): the engine's, since it needs to know whether it may (ADR-0055 point 7).
final class LayoutActionHandler: ActionHandler {
    private let perform: (KeyboardLayoutTarget) -> Void

    init(perform: @escaping (KeyboardLayoutTarget) -> Void) {
        self.perform = perform
    }

    func handles(_ action: Action) -> Bool { action.isLayoutSwitch }

    func perform(_ action: Action) {
        if case .switchLayout(let target) = action { perform(target) }
    }
}

/// The action "Keep awake" (#172): the engine performs it, on main.
final class KeepAwakeActionHandler: ActionHandler {
    private let performRequest: (KeepAwakeRequest) -> Void

    init(perform: @escaping (KeepAwakeRequest) -> Void) {
        performRequest = perform
    }

    func handles(_ action: Action) -> Bool { action.kind == .keepAwake }

    func perform(_ action: Action) {
        if case .keepAwake(let request) = action { performRequest(request) }
    }
}

// MARK: - Helpers

/// Presses one key combination: down and up, both posted or neither. False if nothing was posted.
protocol KeySending {
    func press(_ combo: KeyCombo) -> Bool
}

/// Posts nothing. The default of `EngineDependencies`, so no test or probe posts a real key.
struct NoKeySending: KeySending {
    func press(_ combo: KeyCombo) -> Bool { false }
}

/// The real keys, through `KeySender`: marked as Dexterity's own, down and up in one go.
struct SystemKeySending: KeySending {
    func press(_ combo: KeyCombo) -> Bool { KeySender.send(combo) }
}

/// "Press several keys" (#108, ADR-0053): each combination one after the other, in order, each key down and up before the next, so
/// nothing is left down at any moment, however the sequence ends. It stops before the next key when `shouldStop` says so (Pause, sleep,
/// the keyboard module stopping, Quit), and when a key cannot be posted: a part of a sequence is never followed by the rest. Runs on the
/// action queue; every key goes through `KeySender.send`, the same way as "Send shortcut", with the flags of the combination set on
/// both of its events, so the modifiers the user may still hold from the shortcut that started the rule are not carried further than
/// they are for "Send shortcut".
enum KeySequence {
    /// How many keys were posted.
    @discardableResult
    static func press(_ combos: [KeyCombo], with sender: KeySending, shouldStop: () -> Bool) -> Int {
        var posted = 0
        for combo in combos.prefix(VariableRules.maxPressedKeys) {
            if shouldStop() { break }
            guard sender.press(combo) else { break }
            posted += 1
        }
        return posted
    }
}

enum KeySender {
    @discardableResult
    static func send(_ combo: KeyCombo) -> Bool {
        guard let code = KeyCodes.code(for: combo.key) else {
            dexLog("Dexterity: unknown key \(combo.key)")
            return false
        }
        return press(keyCode: code, flags: combo.cgFlags)
    }

    /// The flags a key carries on a real keyboard with nothing held: Fn for the function keys, Fn and the
    /// keypad flag for the arrows. Hot keys compare them: one for F15 does not answer an F15 without Fn (#69).
    static func ownFlags(of code: UInt16) -> CGEventFlags {
        // A private source: keys the user holds right now do not count.
        let source = CGEventSource(stateID: .privateState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true) else { return [] }
        return event.flags.intersection([.maskSecondaryFn, .maskNumericPad])
    }

    /// A modifier key goes down or up alone, marked as Dexterity's own (#90): Command held for the app switcher.
    /// `flags` are the flags the event carries (with the modifier itself down, without it up). Only
    /// `AppSwitcherKeys` calls this, and it is the one that makes sure the key comes up. False if the event could not
    /// be made (nothing was posted).
    static func post(modifier code: UInt16, down: Bool, flags: CGEventFlags) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { return false }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.post(tap: .cghidEventTap)
        return true
    }

    /// One event of the key engine (ADR-0048), marked as Dexterity's own. Only `SystemKeyPosting` calls this, on the input
    /// thread (inside the tap's callback the tap's own proxy posts instead). False if the event could not be made.
    @discardableResult
    static func post(_ event: KeyEvent) -> Bool {
        guard let cg = event.makeCGEvent() else { return false }
        cg.post(tap: .cghidEventTap)
        return true
    }

    /// One key down and up, marked as Dexterity's own so the key tap lets it through. False if an event
    /// could not be made.
    @discardableResult
    static func press(keyCode code: UInt16, flags: CGEventFlags = []) -> Bool {
        guard let events = events(keyCode: code, flags: flags) else { return false }
        events.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }

    /// The down and the up of one key, made and marked, not posted. nil if either could not be made.
    static func events(keyCode code: UInt16, flags: CGEventFlags) -> [CGEvent]? {
        let source = CGEventSource(stateID: .hidSystemState)
        // Both first, then post: a key that went down must come up.
        let events = [true, false].compactMap {
            CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: $0)
        }
        guard events.count == 2 else { return nil }
        let flags = flags.union(ownFlags(of: code))
        for event in events {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        }
        return events
    }
}

enum Shell {
    /// The user's own command from a rule, in their login shell.
    static func run(_ command: String) {
        runTool("/bin/zsh", arguments: ["-lc", command])
    }

    /// Starts `path` with `arguments` as they are: no shell parses them.
    static func runTool(_ path: String, arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        do {
            try process.run()
        } catch {
            dexLog("Dexterity: \((path as NSString).lastPathComponent) failed: \(error)")
        }
    }
}
