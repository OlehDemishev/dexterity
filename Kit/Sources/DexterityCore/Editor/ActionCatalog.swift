import Foundation

/// Every kind of action, without its parameters. The rule editor's searchable action list (#6).
///
/// Adding an action: add the `Action` case, then a case here; the compiler points at `Action.kind`,
/// `title`, `symbol`, `parameter` and `makeDefault`. An action without parameters needs nothing else.
public enum ActionKind: String, CaseIterable, Hashable, Sendable {
    case quitFrontApp
    case forceQuitFrontApp
    case hideFrontApp
    case closeFrontWindow
    case minimizeFrontWindow
    case snapWindow
    case sendShortcut
    case openApp
    case openURL
    case system
    case showHUD
    case delay
    case runShell
    case runAppleScript

    /// What the editor shows inline to edit the action.
    public enum Parameter: Hashable, Sendable {
        case none
        case keyCombo
        case app
        case url
        case shellCommand
        case appleScript
        case snapPosition
        case systemCommand
        case text
        case seconds
    }

    public enum Category: String, CaseIterable, Sendable {
        case apps, windows, keyboard, system, scripts, flow

        public var title: String {
            switch self {
            case .apps: return "Apps"
            case .windows: return "Windows"
            case .keyboard: return "Keyboard"
            case .system: return "System"
            case .scripts: return "Scripts"
            case .flow: return "Other"
            }
        }
    }

    public var title: String {
        switch self {
        case .quitFrontApp: return "Quit app"
        case .forceQuitFrontApp: return "Force quit app"
        case .hideFrontApp: return "Hide app"
        case .closeFrontWindow: return "Close window"
        case .minimizeFrontWindow: return "Minimize window"
        case .snapWindow: return "Move window"
        case .sendShortcut: return "Press keys"
        case .openApp: return "Open app"
        case .openURL: return "Open link"
        case .system: return "System command"
        case .showHUD: return "Show text"
        case .delay: return "Wait"
        case .runShell: return "Run shell command"
        case .runAppleScript: return "Run AppleScript"
        }
    }

    /// Extra words the search knows.
    public var keywords: [String] {
        switch self {
        case .quitFrontApp: return ["close", "exit", "front"]
        case .forceQuitFrontApp: return ["kill", "terminate", "front"]
        case .hideFrontApp: return ["front"]
        case .closeFrontWindow: return ["front"]
        case .minimizeFrontWindow: return ["front", "dock", "minimise"]
        case .snapWindow: return ["snap", "half", "maximize", "center", "left", "right", "resize"]
        case .sendShortcut: return ["shortcut", "send", "keyboard", "combo"]
        case .openApp: return ["launch", "start", "application"]
        case .openURL: return ["url", "web", "website", "browser"]
        case .system: return ["mission control", "lock", "sleep", "display"]
        case .showHUD: return ["hud", "message", "notify"]
        case .delay: return ["delay", "pause", "seconds"]
        case .runShell: return ["terminal", "bash", "zsh", "script"]
        case .runAppleScript: return ["script", "osascript"]
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .quitFrontApp: return "xmark.circle"
        case .forceQuitFrontApp: return "exclamationmark.octagon"
        case .hideFrontApp: return "eye.slash"
        case .closeFrontWindow: return "xmark.square"
        case .minimizeFrontWindow: return "minus.square"
        case .snapWindow: return "rectangle.split.2x1"
        case .sendShortcut: return "command"
        case .openApp: return "app"
        case .openURL: return "link"
        case .system: return "gearshape"
        case .showHUD: return "text.bubble"
        case .delay: return "timer"
        case .runShell: return "terminal"
        case .runAppleScript: return "applescript"
        }
    }

    public var category: Category {
        switch self {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .openApp: return .apps
        case .closeFrontWindow, .minimizeFrontWindow, .snapWindow: return .windows
        case .sendShortcut: return .keyboard
        case .openURL, .system: return .system
        case .runShell, .runAppleScript: return .scripts
        case .showHUD, .delay: return .flow
        }
    }

    public var parameter: Parameter {
        switch self {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow: return .none
        case .snapWindow: return .snapPosition
        case .sendShortcut: return .keyCombo
        case .openApp: return .app
        case .openURL: return .url
        case .system: return .systemCommand
        case .showHUD: return .text
        case .delay: return .seconds
        case .runShell: return .shellCommand
        case .runAppleScript: return .appleScript
        }
    }

    /// Whether the action runs arbitrary code (`Action.executesCode`).
    public var executesCode: Bool { makeDefault().executesCode }

    /// A new action of this kind as added from the list. Text parameters start empty, so the editor
    /// asks for them before the rule can be saved.
    public func makeDefault() -> Action {
        switch self {
        case .quitFrontApp: return .quitFrontApp
        case .forceQuitFrontApp: return .forceQuitFrontApp
        case .hideFrontApp: return .hideFrontApp
        case .closeFrontWindow: return .closeFrontWindow
        case .minimizeFrontWindow: return .minimizeFrontWindow
        case .snapWindow: return .snapWindow(position: .leftHalf)
        case .sendShortcut: return .sendShortcut(combo: KeyCombo(key: "", modifiers: []))
        case .openApp: return .openApp(bundleID: "")
        case .openURL: return .openURL(url: "")
        case .system: return .system(command: .missionControl)
        case .showHUD: return .showHUD(text: "")
        case .delay: return .delay(seconds: 0.5)
        case .runShell: return .runShell(command: "")
        case .runAppleScript: return .runAppleScript(source: "")
        }
    }
}

public enum ActionCatalog {
    /// Kinds in list order: by category, then as declared.
    public static let kinds: [ActionKind] = ActionKind.Category.allCases.flatMap { category in
        ActionKind.allCases.filter { $0.category == category }
    }

    public static func search(_ query: String) -> [ActionKind] {
        kinds.filter { CatalogSearch.matches(query, title: $0.title, keywords: $0.keywords + [$0.category.title]) }
    }

    /// The longest wait the action queue honours (`ActionExecutor` clamps to it).
    public static let maxDelay: Double = 30
    public static let minDelay: Double = 0.1

    /// Why the action cannot be saved as it is, or nil if it can.
    public static func problem(in action: Action) -> String? {
        switch action {
        case .sendShortcut(let combo):
            return combo.key.isEmpty ? "Record the keys to press" : nil
        case .openApp(let bundleID):
            return bundleID.trimmed.isEmpty ? "Choose an app to open" : nil
        case .openURL(let url):
            let text = url.trimmed
            if text.isEmpty { return "Enter a link to open" }
            guard let parsed = URL(string: text), let scheme = parsed.scheme, !scheme.isEmpty else {
                return "“\(text)” is not a full link, such as https://example.com"
            }
            return nil
        case .runShell(let command):
            return command.trimmed.isEmpty ? "Enter a shell command" : nil
        case .runAppleScript(let source):
            return source.trimmed.isEmpty ? "Enter an AppleScript" : nil
        case .showHUD(let text):
            return text.trimmed.isEmpty ? "Enter the text to show" : nil
        case .delay(let seconds):
            return (minDelay...maxDelay).contains(seconds)
                ? nil
                : "Wait between \(String(format: "%g", minDelay)) and \(Int(maxDelay)) seconds"
        default:
            return nil
        }
    }
}

// MARK: - Editing parameters

extension Action {
    public var kind: ActionKind {
        switch self {
        case .quitFrontApp: return .quitFrontApp
        case .forceQuitFrontApp: return .forceQuitFrontApp
        case .hideFrontApp: return .hideFrontApp
        case .closeFrontWindow: return .closeFrontWindow
        case .minimizeFrontWindow: return .minimizeFrontWindow
        case .sendShortcut: return .sendShortcut
        case .openApp: return .openApp
        case .openURL: return .openURL
        case .runShell: return .runShell
        case .runAppleScript: return .runAppleScript
        case .snapWindow: return .snapWindow
        case .system: return .system
        case .showHUD: return .showHUD
        case .delay: return .delay
        }
    }

    /// The text parameter: bundle ID, link, shell command, AppleScript or HUD text. nil if there is none.
    public var textParameter: String? {
        switch self {
        case .openApp(let value): return value
        case .openURL(let value): return value
        case .runShell(let value): return value
        case .runAppleScript(let value): return value
        case .showHUD(let value): return value
        default: return nil
        }
    }

    /// The same action with its text parameter replaced. Actions without one are returned unchanged.
    public func withTextParameter(_ text: String) -> Action {
        switch self {
        case .openApp: return .openApp(bundleID: text)
        case .openURL: return .openURL(url: text)
        case .runShell: return .runShell(command: text)
        case .runAppleScript: return .runAppleScript(source: text)
        case .showHUD: return .showHUD(text: text)
        default: return self
        }
    }

    public var seconds: Double? {
        if case .delay(let value) = self { return value }
        return nil
    }

    /// Rounded to hundredths, so stepping by 0.1 never writes 0.30000000000000004 to the file.
    public func withSeconds(_ seconds: Double) -> Action {
        if case .delay = self { return .delay(seconds: (seconds * 100).rounded() / 100) }
        return self
    }

    public var snapPosition: SnapPosition? {
        if case .snapWindow(let value) = self { return value }
        return nil
    }

    public func withSnapPosition(_ position: SnapPosition) -> Action {
        if case .snapWindow = self { return .snapWindow(position: position) }
        return self
    }

    public var systemCommand: SystemCommand? {
        if case .system(let value) = self { return value }
        return nil
    }

    public func withSystemCommand(_ command: SystemCommand) -> Action {
        if case .system = self { return .system(command: command) }
        return self
    }

    public var keyCombo: KeyCombo? {
        if case .sendShortcut(let value) = self { return value }
        return nil
    }

    public func withKeyCombo(_ combo: KeyCombo) -> Action {
        if case .sendShortcut = self { return .sendShortcut(combo: combo) }
        return self
    }
}

extension Action {
    /// The action as saved: a link and a bundle ID lose surrounding spaces (they are validated trimmed).
    /// Shell commands, AppleScript and HUD text are kept exactly as typed.
    public var trimmedForSaving: Action {
        switch self {
        case .openURL(let url): return .openURL(url: url.trimmed)
        case .openApp(let bundleID): return .openApp(bundleID: bundleID.trimmed)
        default: return self
        }
    }
}

extension SnapPosition {
    /// In action titles and rule sentences: "Window left half", "Maximize window".
    public var actionTitle: String {
        switch self {
        case .maximize: return "Maximize window"
        case .center: return "Center window"
        default: return "Window " + title.lowercased()
        }
    }

    public var title: String {
        switch self {
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"
        case .topLeft: return "Top left quarter"
        case .topRight: return "Top right quarter"
        case .bottomLeft: return "Bottom left quarter"
        case .bottomRight: return "Bottom right quarter"
        case .maximize: return "Maximize"
        case .center: return "Center"
        }
    }
}

extension SystemCommand {
    public var title: String {
        switch self {
        case .missionControl: return "Mission Control"
        case .lockScreen: return "Lock screen"
        case .sleepDisplay: return "Turn display off"
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
