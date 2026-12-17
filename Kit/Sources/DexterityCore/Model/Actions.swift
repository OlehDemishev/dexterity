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

    /// The action as the rule list and the rule sentence show it, in the app's language (#41).
    public var title: String {
        switch self {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
             .runShell, .runAppleScript:
            return kind.title
        case .sendShortcut(let combo):
            return Loc.format("Press %@", combo.title, comment: "Action title: press these keys, e.g. “Press ⌘C”. %@ is the key combo in symbols.")
        case .openApp(let bundleID):
            return Loc.format("Open %@", bundleID, comment: "Action title: open an app or a link. %@ is an app name, a bundle ID or a link.")
        case .openURL(let url):
            return Loc.format("Open %@", url, comment: "Action title: open an app or a link. %@ is an app name, a bundle ID or a link.")
        case .snapWindow(let position): return position.actionTitle
        case .system(let command): return command.title
        case .showHUD(let text):
            return Loc.format("Show “%@”", text, comment: "Action title: show this text on screen. Use the quotation marks of your language.")
        case .delay(let seconds):
            return Loc.format("Wait %@ s", Loc.number(seconds), comment: "Action title: wait this many seconds, e.g. “Wait 0.5 s”. %@ is a number; “s” is the abbreviation for seconds.")
        }
    }

    /// Actions that run arbitrary code. They raise the risk of any command that contains them (ADR-0016).
    /// A link other than a web page or a new mail counts too: `file:` opens programs and scripts
    /// (`.app`, `.command`), and other schemes hand their text to whatever app claims them.
    public var executesCode: Bool {
        // No `default`: a new action does not compile until it says whether it runs code.
        switch self {
        case .runShell, .runAppleScript: return true
        case .openURL(let url): return !Self.opensOnlyAPage(url)
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
             .sendShortcut, .openApp, .snapWindow, .system, .showHUD, .delay:
            return false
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
