import Foundation

public enum SnapPosition: String, Codable, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize, center
}

public enum SystemCommand: String, Codable, CaseIterable, Sendable {
    case missionControl, lockScreen, sleepDisplay
}

/// What a rule does. Actions without parameters are written as {"quitFrontApp": {}} in JSON.
public enum Action: Codable, Hashable, Sendable {
    case quitFrontApp
    case forceQuitFrontApp
    case hideFrontApp
    case closeFrontWindow
    /// The front window of the front app goes to the Dock, through Accessibility (not Cmd-M).
    case minimizeFrontWindow
    case sendShortcut(combo: KeyCombo)
    case openApp(bundleID: String)
    case openURL(url: String)
    case runShell(command: String)
    case runAppleScript(source: String)
    case snapWindow(position: SnapPosition)
    case system(command: SystemCommand)
    case showHUD(text: String)
    case delay(seconds: Double)

    public var title: String {
        switch self {
        case .quitFrontApp: return "Quit app"
        case .forceQuitFrontApp: return "Force quit app"
        case .hideFrontApp: return "Hide app"
        case .closeFrontWindow: return "Close window"
        case .minimizeFrontWindow: return "Minimize window"
        case .sendShortcut(let combo): return "Press \(combo.title)"
        case .openApp(let bundleID): return "Open \(bundleID)"
        case .openURL(let url): return "Open \(url)"
        case .runShell: return "Run shell command"
        case .runAppleScript: return "Run AppleScript"
        case .snapWindow(let position): return position.actionTitle
        case .system(let command): return command.title
        case .showHUD(let text): return "Show “\(text)”"
        case .delay(let seconds): return "Wait \(String(format: "%g", seconds)) s"
        }
    }

    /// Actions that run arbitrary code. They raise the risk of any command that contains them (ADR-0016).
    /// A link other than a web page or a new mail counts too: `file:` opens programs and scripts
    /// (`.app`, `.command`), and other schemes hand their text to whatever app claims them.
    public var executesCode: Bool {
        switch self {
        case .runShell, .runAppleScript: return true
        case .openURL(let url): return !Self.opensOnlyAPage(url)
        default: return false
        }
    }

    /// Schemes that only show a page or start a new mail. Anything else, or text that is not a link,
    /// counts as running code.
    public static let pageSchemes: Set<String> = ["http", "https", "mailto"]

    static func opensOnlyAPage(_ url: String) -> Bool {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        // An action not filled in yet runs nothing (the editor refuses to save it).
        if text.isEmpty { return true }
        guard let scheme = URL(string: text)?.scheme?.lowercased() else { return false }
        return pageSchemes.contains(scheme)
    }
}
