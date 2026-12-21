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

    func setHandlers(_ newHandlers: [ActionHandler]) {
        queue.async { self.handlers = newHandlers }
    }

    func run(_ actions: [Action]) {
        queue.async {
            for action in actions {
                if case .delay(let seconds) = action {
                    Thread.sleep(forTimeInterval: max(0, min(seconds, 30)))
                    continue
                }
                // Follows a finger (ADR-0036): only `Slider` runs it, never as a one-off.
                if action.isContinuous { continue }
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
        }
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

// MARK: - Helpers

enum KeySender {
    static func send(_ combo: KeyCombo) {
        guard let code = KeyCodes.code(for: combo.key) else {
            dexLog("Dexterity: unknown key \(combo.key)")
            return
        }
        press(keyCode: code, flags: combo.cgFlags)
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
        let source = CGEventSource(stateID: .hidSystemState)
        // Both first, then post: a key that went down must come up.
        let events = [true, false].compactMap {
            CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: $0)
        }
        guard events.count == 2 else { return false }
        let flags = flags.union(ownFlags(of: code))
        for event in events {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            event.post(tap: .cghidEventTap)
        }
        return true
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
