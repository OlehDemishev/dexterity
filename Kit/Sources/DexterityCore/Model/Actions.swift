import Foundation

public enum SnapPosition: String, Codable, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize, center
    /// ADR-0066 point 1. A file of this version with one of these is unreadable (kept) for an older one.
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case topLeftSixth, topCenterSixth, topRightSixth, bottomLeftSixth, bottomCenterSixth, bottomRightSixth
    case nextDisplay, previousDisplay
    /// Back to where the window was before Dexterity moved it.
    case restore
}

public enum SystemCommand: String, Codable, CaseIterable, Sendable {
    case missionControl, lockScreen, sleepDisplay
    /// Quick actions (#172, ADR-0062 point 6). A file of this version with one of them is unreadable (kept) for an older one.
    case toggleDarkMode, ejectDisks, emptyTrash
    /// The fans (ADR-0065 point 7). Unreadable (kept) for an older version too.
    case fanBoost, fansMacOS, fansSilent, fansAdaptive, fansTurbo
    /// The Space to the left or right, by macOS's own shortcut (ADR-0066 point 8). Unreadable (kept) for an older version too.
    case previousSpace, nextSpace
    /// Mutes or unmutes the microphone. Unreadable (kept) for an older version too.
    case toggleMicrophone
    /// Takes the tracking parameters off the link on the clipboard. Unreadable (kept) for an older version too.
    case cleanLink
    /// Opens a utility's window (ADR-0075). Unreadable (kept) for an older version too.
    case showClipboardHistory, showShelf, showScratchpad, showPorts, showUninstaller, showCleaner, showHomebrew
    /// Finder: cut, paste what was cut, a new text file. Unreadable (kept) for an older version too.
    case finderCut, finderPaste, finderNewFile
    case showCommandBar
    /// Screenshots, screen recording, text from the screen and the colour picker (roadmap step 6). Unreadable (kept) for
    /// an older version too.
    case screenshotToClipboard, screenshotToFile, recordScreen, copyTextFromScreen, pickColor
    /// Opens the radial menu. Unreadable (kept) for an older version too.
    case showRadialMenu

    public var isCapture: Bool {
        switch self {
        case .screenshotToClipboard, .screenshotToFile, .recordScreen, .copyTextFromScreen, .pickColor: return true
        default: return false
        }
    }

    public var isSpaceCommand: Bool { self == .previousSpace || self == .nextSpace }

    public var isFanCommand: Bool {
        switch self {
        case .fanBoost, .fansMacOS, .fansSilent, .fansAdaptive, .fansTurbo: return true
        case .missionControl, .lockScreen, .sleepDisplay, .toggleDarkMode, .ejectDisks, .emptyTrash, .previousSpace, .nextSpace, .toggleMicrophone, .cleanLink, .screenshotToClipboard, .screenshotToFile, .recordScreen, .copyTextFromScreen, .pickColor, .showClipboardHistory, .showShelf, .showScratchpad, .showPorts, .showUninstaller, .showCleaner, .showHomebrew, .finderCut, .finderPaste, .finderNewFile, .showCommandBar, .showRadialMenu: return false
        }
    }

    /// One of those three: the engine performs them itself, and they stop while Dexterity is paused.
    public var isQuickAction: Bool {
        switch self {
        case .toggleDarkMode, .ejectDisks, .emptyTrash: return true
        case .missionControl, .lockScreen, .sleepDisplay, .fanBoost, .fansMacOS, .fansSilent, .fansAdaptive, .fansTurbo, .previousSpace, .nextSpace, .toggleMicrophone, .cleanLink, .screenshotToClipboard, .screenshotToFile, .recordScreen, .copyTextFromScreen, .pickColor, .showClipboardHistory, .showShelf, .showScratchpad, .showPorts, .showUninstaller, .showCleaner, .showHomebrew, .finderCut, .finderPaste, .finderNewFile, .showCommandBar, .showRadialMenu: return false
        }
    }
}

/// A level of the system that a continuous gesture can follow (#65, ADR-0036): the same levels as the
/// brightness and volume keys.
public enum SystemLevel: String, Codable, CaseIterable, Sendable {
    /// Brightness of the Mac's built-in display.
    case brightness
    /// Volume of the current sound output.
    case volume

    /// In the level picker and the indicator: "Brightness", "Volume".
    public var title: String {
        switch self {
        case .brightness: return Loc.string("Brightness", comment: "A level an edge slide can change: the display brightness, as in Control Center. Also the indicator's name.")
        case .volume: return Loc.string("Volume", comment: "A level an edge slide can change: the sound volume, as in Control Center. Also the indicator's name.")
        }
    }

    /// The rule a new user gets for this level, and the edge the editor suggests it for.
    public var defaultEdge: TrackpadEdge {
        switch self {
        case .brightness: return .left
        case .volume: return .right
        }
    }
}

/// What a rule does. Actions without parameters are written as {"quitFrontApp": {}} in JSON.
public enum Action: Hashable, Sendable {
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
    /// Moves the front window to an area of a grid over its display (ADR-0066 point 1). `{"snapToArea":{"area":{…}}}`.
    case snapToArea(area: GridArea)
    /// Puts windows back where a saved layout had them (ADR-0066 point 5). `{"restoreLayout":{"name":"Work"}}`.
    case restoreLayout(name: String)
    case system(command: SystemCommand)
    case showHUD(text: String)
    case delay(seconds: Double)
    /// Follows a continuous gesture with a system level (ADR-0036). Only under a continuous trigger, alone.
    case adjustLevel(level: SystemLevel)
    /// A click of the middle mouse button where the pointer is (#56, ADR-0040): down and up, at once.
    case middleClick
    /// Follows a continuous gesture through the open windows (#88, ADR-0044): a panel shows them while the fingers
    /// go on, and how it ends picks one. Only under a continuous trigger, alone. `{"switchWindows":{"style":"windows",
    /// "pick":"lift"}}`; a missing key means its default, an unknown value makes the rule unreadable.
    case switchWindows(style: WindowSwitchStyle, pick: WindowSwitchPick)
    /// Several keys, one after the other, each down and up (#108, ADR-0053): 1 to 32 combinations, posted in order in one go.
    /// `{"pressKeys":{"combos":[…]}}`; a file with none or more than 32 makes the rule unreadable. "Send shortcut" stays as it is.
    case pressKeys(combos: [KeyCombo])
    /// A variable gets a value (#108, ADR-0053). It happens when the rule is decided, on the thread that decided it, before the
    /// rule's other actions are queued. Runs no code and presses no key.
    case setVariable(name: String, value: String)
    /// A variable that is `off` becomes `on`, any other value becomes `off` (#108, ADR-0053).
    case toggleVariable(name: String)
    /// Opens the panel of snippets (#109, ADR-0054 point 9): `{"showSnippets":{}}`. It runs no code and presses no key; only
    /// a snippet the user picks in the panel, one that is approved, is inserted.
    case showSnippets
    /// Switches the keyboard layout (#110, ADR-0055): to a chosen one, the next or the previous one. Only layouts switched on in
    /// System Settings; none is added or removed. It runs no code and presses no key. `{"switchLayout":{"to":"next"}}` or
    /// `{"switchLayout":{"id":"com.apple.keylayout.US"}}`.
    case switchLayout(target: KeyboardLayoutTarget)
    /// Locks the keyboard for cleaning (#112, ADR-0060), as the menu item does: `{"lockForCleaning":{}}`. It takes the
    /// keyboard away, so a rule with it waits for approval.
    case lockForCleaning
    /// Plays steps of keys, clicks and pauses (#114, ADR-0061 part 2). It types and clicks, so a rule with it waits for
    /// approval. `{"playMacro":{"origin":"window","steps":[…]}}`; anything out of its limits or unknown inside makes the rule
    /// unreadable.
    case playMacro(macro: Macro)
    /// Starts, ends or switches the hold by hand of the module "Keep Awake" (#172, ADR-0062). `{"keepAwake":{"mode":"hour"}}`;
    /// an unknown mode or anything else inside makes the rule unreadable.
    case keepAwake(request: KeepAwakeRequest)
    /// Shows the shortcuts of the front app's menus (#113, ADR-0057): `{"showMenuShortcuts":{}}`. It reads titles to the screen,
    /// runs no code and presses no key. Older versions keep a rule with it as unreadable.
    case showMenuShortcuts

    /// Whether the action can be written to a rules file and read back: Press several keys has 1 to 32 keys, a variable's name and a
    /// value have 1 to 40 characters. A file that breaks this is unreadable (ADR-0053), so a rule that does is never saved.
    public var canBeStored: Bool {
        switch self {
        case .pressKeys(let combos): return (1...VariableRules.maxPressedKeys).contains(combos.count)
        case .setVariable(let name, let value): return VariableRules.isValid(name) && VariableRules.isValid(value)
        case .toggleVariable(let name): return VariableRules.isValid(name)
        case .switchLayout(let target): return target.isStorable
        case .snapToArea(let area): return area.isValid
        case .playMacro(let macro): return macro.isStorable
        default: return true
        }
    }

    /// Switches the keyboard layout.
    public var isLayoutSwitch: Bool {
        if case .switchLayout = self { return true }
        return false
    }

    /// Several keys or clicks in one go (`pressKeys`, `playMacro`): a command that carries one is `execute` risk (ADR-0053).
    public var isKeySequence: Bool {
        switch self {
        case .pressKeys, .playMacro: return true
        default: return false
        }
    }

    public var isQuickAction: Bool {
        if case .system(let command) = self { return command.isQuickAction }
        return false
    }

    public var isMacro: Bool {
        if case .playMacro = self { return true }
        return false
    }

    /// Changes a variable (`VariableValues.apply`): done by the engine where the rule is decided, never by the action queue.
    public var changesVariable: Bool {
        switch self {
        case .setVariable, .toggleVariable: return true
        default: return false
        }
    }

    /// The action as the rule list and the rule sentence show it, in the app's language (#41).
    public var title: String {
        switch self {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
             .runShell, .runAppleScript, .middleClick, .showSnippets, .lockForCleaning, .showMenuShortcuts:
            return kind.title
        case .switchLayout(let target):
            // No layout's name or id: rule names, summaries and logs are made of titles (ADR-0055 point 9).
            switch target {
            case .chosen: return kind.title
            case .next: return Loc.string("Switch to the next keyboard layout", comment: "Action title: select the next keyboard layout (input source) in the list. Use the macOS terms.")
            case .previous: return Loc.string("Switch to the previous keyboard layout", comment: "Action title: select the keyboard layout (input source) that was selected before. Use the macOS terms.")
            }
        case .switchWindows(let style, _):
            switch style {
            case .windows: return kind.title
            case .apps: return Loc.string("Switch apps", comment: "Action: the app switcher of macOS (the one Command-Tab opens) follows the fingers and the app chosen comes to the front. Also the action's title in rules.")
            }
        case .keepAwake(let request):
            return request.actionTitle
        case .playMacro(let macro):
            // The count only: rule names and summaries are made of titles, and the steps are private (ADR-0015).
            return Loc.format("Play a macro of %lld steps", macro.steps.count, comment: "Action title: play a macro (a list of keys, clicks and pauses). %lld is the number of steps. Plural.")
        case .pressKeys(let combos):
            return Loc.format("Press %@ in turn", combos.map(\.title).joined(separator: " "), comment: "Action title: press several key combinations one after the other, e.g. “Press ⌘L ⌘C in turn”. %@ is the combinations in symbols, separated by spaces.")
        case .setVariable(let name, let value):
            return Loc.format("Set “%1$@” to “%2$@”", name, value, comment: "Action title: a variable (a switch of a rule that other rules test) gets a value, e.g. “Set “navigation” to “on””. %1$@ is the variable's name, %2$@ its value. Use the quotation marks of your language.")
        case .toggleVariable(let name):
            return Loc.format("Switch “%@” on or off", name, comment: "Action title: a variable (a switch of a rule that other rules test) goes from off to on, or from on to off. %@ is the variable's name. Use the quotation marks of your language.")
        case .sendShortcut(let combo):
            return Loc.format("Press %@", combo.title, comment: "Action title: press these keys, e.g. “Press ⌘C”. %@ is the key combo in symbols.")
        case .openApp(let bundleID):
            return Loc.format("Open %@", bundleID, comment: "Action title: open an app or a link. %@ is an app name, a bundle ID or a link.")
        case .openURL(let url):
            return Loc.format("Open %@", url, comment: "Action title: open an app or a link. %@ is an app name, a bundle ID or a link.")
        case .snapWindow(let position): return position.actionTitle
        case .restoreLayout:
            // No layout's name: rule names, summaries and logs are made of titles.
            return Loc.string("Restore window layout", comment: "Action: put windows back where a saved layout had them.")
        case .snapToArea(let area):
            return Loc.format("Move window to %1$lld × %2$lld cells of a grid", area.width, area.height, comment: "Action title: move the front window to an area of a grid; %1$lld is how many cells wide, %2$lld how many high.")
        case .system(let command): return command.title
        case .showHUD(let text):
            return Loc.format("Show “%@”", text, comment: "Action title: show this text on screen. Use the quotation marks of your language.")
        case .delay(let seconds):
            return Loc.format("Wait %@ s", Loc.number(seconds), comment: "Action title: wait this many seconds, e.g. “Wait 0.5 s”. %@ is a number; “s” is the abbreviation for seconds.")
        case .adjustLevel(let level):
            switch level {
            case .brightness: return Loc.string("Adjust brightness", comment: "Action title: the display brightness follows the finger. Also a default rule name.")
            case .volume: return Loc.string("Adjust volume", comment: "Action title: the sound volume follows the finger. Also a default rule name.")
            }
        }
    }

    /// Follows a continuous gesture instead of running once (ADR-0036).
    public var isContinuous: Bool {
        switch self {
        case .adjustLevel, .switchWindows: return true
        default: return false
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
             .sendShortcut, .openApp, .snapWindow, .snapToArea, .restoreLayout, .system, .showHUD, .delay, .adjustLevel, .middleClick, .switchWindows,
             .pressKeys, .setVariable, .toggleVariable, .showSnippets, .switchLayout, .lockForCleaning, .playMacro, .keepAwake, .showMenuShortcuts:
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

// MARK: - Reading and writing

extension Action: Codable {
    /// One key per kind of action, its parameters in a nested object ({"delay":{"seconds":0.5}}), as Swift writes an
    /// enum with associated values. Written by hand since #88, because `switchWindows` reads a missing key as its
    /// default; every older action reads and writes exactly as it did (`ActionCodingTests` pins them).
    private enum Kind: String, CodingKey {
        case quitFrontApp, forceQuitFrontApp, hideFrontApp, closeFrontWindow, minimizeFrontWindow, sendShortcut
        case openApp, openURL, runShell, runAppleScript, snapWindow, system, showHUD, delay, adjustLevel, middleClick
        case switchWindows, pressKeys, setVariable, toggleVariable, showSnippets, switchLayout, lockForCleaning, playMacro, keepAwake, snapToArea, restoreLayout
        case showMenuShortcuts
    }

    private enum Parameters: String, CodingKey {
        case combo, combos, bundleID, url, command, source, position, text, seconds, level, style, pick, name, value, area
    }

    public init(from decoder: Decoder) throws {
        let outer = try decoder.container(keyedBy: Kind.self)
        guard outer.allKeys.count == 1, let kind = outer.allKeys.first else {
            throw DecodingError.typeMismatch(Action.self, DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: "Expected exactly one action key"))
        }
        if kind == .switchLayout {
            self = .switchLayout(target: try outer.decode(KeyboardLayoutTarget.self, forKey: .switchLayout))
            return
        }
        if kind == .playMacro {
            self = .playMacro(macro: try outer.decode(Macro.self, forKey: .playMacro))
            return
        }
        if kind == .keepAwake {
            self = .keepAwake(request: try outer.decode(KeepAwakeRequest.self, forKey: .keepAwake))
            return
        }
        let inner = try outer.nestedContainer(keyedBy: Parameters.self, forKey: kind)
        switch kind {
        case .quitFrontApp: self = .quitFrontApp
        case .forceQuitFrontApp: self = .forceQuitFrontApp
        case .hideFrontApp: self = .hideFrontApp
        case .closeFrontWindow: self = .closeFrontWindow
        case .minimizeFrontWindow: self = .minimizeFrontWindow
        case .middleClick: self = .middleClick
        case .showSnippets: self = .showSnippets
        case .lockForCleaning: self = .lockForCleaning
        case .switchLayout: self = .switchLayout(target: .next)  // never: read above
        case .playMacro: self = .playMacro(macro: Macro())  // never: read above
        case .keepAwake: self = .keepAwake(request: .off)  // never: read above
        case .showMenuShortcuts: self = .showMenuShortcuts
        case .sendShortcut: self = .sendShortcut(combo: try inner.decode(KeyCombo.self, forKey: .combo))
        case .openApp: self = .openApp(bundleID: try inner.decode(String.self, forKey: .bundleID))
        case .openURL: self = .openURL(url: try inner.decode(String.self, forKey: .url))
        case .runShell: self = .runShell(command: try inner.decode(String.self, forKey: .command))
        case .runAppleScript: self = .runAppleScript(source: try inner.decode(String.self, forKey: .source))
        case .snapWindow: self = .snapWindow(position: try inner.decode(SnapPosition.self, forKey: .position))
        case .snapToArea: self = .snapToArea(area: try inner.decode(GridArea.self, forKey: .area))
        case .restoreLayout: self = .restoreLayout(name: try inner.decode(String.self, forKey: .name))
        case .system: self = .system(command: try inner.decode(SystemCommand.self, forKey: .command))
        case .showHUD: self = .showHUD(text: try inner.decode(String.self, forKey: .text))
        case .delay: self = .delay(seconds: try inner.decode(Double.self, forKey: .seconds))
        case .adjustLevel: self = .adjustLevel(level: try inner.decode(SystemLevel.self, forKey: .level))
        case .switchWindows:
            self = .switchWindows(
                // A missing key is the default; an explicit null is a value nobody knows, so the rule is unreadable.
                style: inner.contains(.style) ? try inner.decode(WindowSwitchStyle.self, forKey: .style) : .windows,
                pick: inner.contains(.pick) ? try inner.decode(WindowSwitchPick.self, forKey: .pick) : .lift)
        case .pressKeys:
            // More than 32 is an unreadable rule, never a cut one (ADR-0053 point 1).
            let combos = try inner.decode([KeyCombo].self, forKey: .combos)
            guard (1...VariableRules.maxPressedKeys).contains(combos.count) else {
                throw DecodingError.dataCorruptedError(forKey: .combos, in: inner, debugDescription: "Press keys needs 1 to 32 key combinations")
            }
            self = .pressKeys(combos: combos)
        case .setVariable:
            let name = try inner.decode(String.self, forKey: .name)
            let value = try inner.decode(String.self, forKey: .value)
            guard VariableRules.isValid(name), VariableRules.isValid(value) else {
                throw DecodingError.dataCorruptedError(forKey: .name, in: inner, debugDescription: "A variable name or value is empty or too long")
            }
            self = .setVariable(name: name, value: value)
        case .toggleVariable:
            let name = try inner.decode(String.self, forKey: .name)
            guard VariableRules.isValid(name) else {
                throw DecodingError.dataCorruptedError(forKey: .name, in: inner, debugDescription: "A variable name is empty or too long")
            }
            self = .toggleVariable(name: name)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var outer = encoder.container(keyedBy: Kind.self)
        func parameters(_ kind: Kind) -> KeyedEncodingContainer<Parameters> {
            outer.nestedContainer(keyedBy: Parameters.self, forKey: kind)
        }
        switch self {
        case .quitFrontApp: _ = parameters(.quitFrontApp)
        case .forceQuitFrontApp: _ = parameters(.forceQuitFrontApp)
        case .hideFrontApp: _ = parameters(.hideFrontApp)
        case .closeFrontWindow: _ = parameters(.closeFrontWindow)
        case .minimizeFrontWindow: _ = parameters(.minimizeFrontWindow)
        case .middleClick: _ = parameters(.middleClick)
        case .showSnippets: _ = parameters(.showSnippets)
        case .lockForCleaning: _ = parameters(.lockForCleaning)
        case .showMenuShortcuts: _ = parameters(.showMenuShortcuts)
        case .switchLayout(let target): try outer.encode(target, forKey: .switchLayout)
        case .playMacro(let macro): try outer.encode(macro, forKey: .playMacro)
        case .keepAwake(let request): try outer.encode(request, forKey: .keepAwake)
        case .sendShortcut(let combo):
            var c = parameters(.sendShortcut)
            try c.encode(combo, forKey: .combo)
        case .openApp(let bundleID):
            var c = parameters(.openApp)
            try c.encode(bundleID, forKey: .bundleID)
        case .openURL(let url):
            var c = parameters(.openURL)
            try c.encode(url, forKey: .url)
        case .runShell(let command):
            var c = parameters(.runShell)
            try c.encode(command, forKey: .command)
        case .runAppleScript(let source):
            var c = parameters(.runAppleScript)
            try c.encode(source, forKey: .source)
        case .snapWindow(let position):
            var c = parameters(.snapWindow)
            try c.encode(position, forKey: .position)
        case .snapToArea(let area):
            var c = parameters(.snapToArea)
            try c.encode(area, forKey: .area)
        case .restoreLayout(let name):
            var c = parameters(.restoreLayout)
            try c.encode(name, forKey: .name)
        case .system(let command):
            var c = parameters(.system)
            try c.encode(command, forKey: .command)
        case .showHUD(let text):
            var c = parameters(.showHUD)
            try c.encode(text, forKey: .text)
        case .delay(let seconds):
            var c = parameters(.delay)
            try c.encode(seconds, forKey: .seconds)
        case .adjustLevel(let level):
            var c = parameters(.adjustLevel)
            try c.encode(level, forKey: .level)
        case .switchWindows(let style, let pick):
            var c = parameters(.switchWindows)
            try c.encode(style, forKey: .style)
            try c.encode(pick, forKey: .pick)
        case .pressKeys(let combos):
            var c = parameters(.pressKeys)
            try c.encode(combos, forKey: .combos)
        case .setVariable(let name, let value):
            var c = parameters(.setVariable)
            try c.encode(name, forKey: .name)
            try c.encode(value, forKey: .value)
        case .toggleVariable(let name):
            var c = parameters(.toggleVariable)
            try c.encode(name, forKey: .name)
        }
    }
}
