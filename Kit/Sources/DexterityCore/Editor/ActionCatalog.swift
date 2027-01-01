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
    case snapToArea
    case restoreLayout
    case sendShortcut
    case openApp
    case openURL
    case system
    case showHUD
    case delay
    case runShell
    case runAppleScript
    case adjustLevel
    case middleClick
    case switchWindows
    case pressKeys
    case setVariable
    case toggleVariable
    case showSnippets
    case switchLayout
    case lockForCleaning
    case playMacro
    case keepAwake
    case showMenuShortcuts

    /// What the editor shows inline to edit the action.
    public enum Parameter: Hashable, Sendable {
        case none
        case keyCombo
        case app
        case url
        case shellCommand
        case appleScript
        case snapPosition
        case gridArea
        case windowLayout
        case systemCommand
        case text
        case seconds
        /// Brightness or volume (`SystemLevel`).
        case level
        /// How a window switch ends (`WindowSwitchPick`).
        case windowPick
        /// The list of key combinations of Press several keys (#108).
        case keyComboList
        /// A variable's name and what it is set to: On, Off or a value of one's own (#108).
        case variableValue
        /// A variable's name only (#108).
        case variableName
        /// The steps of a macro and where its clicks are placed from (#114).
        case macro
        /// A keyboard layout: one of those switched on, or the next or previous one (#110).
        case layout
        /// For how long the Mac is kept awake, or off (`KeepAwakeRequest`).
        case keepAwake
    }

    public enum Category: String, CaseIterable, Sendable {
        case apps, windows, keyboard, mouse, system, scripts, flow, modes

        public var title: String {
            switch self {
            case .apps: return Loc.string("Apps", comment: "Section of the action list: actions on apps.")
            case .windows: return Loc.string("Windows", comment: "Section of the action list: actions on windows.")
            case .keyboard: return Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.")
            case .mouse: return Loc.string("Mouse", comment: "Section of the action list: mouse clicks. Use the macOS word for the mouse.")
            case .system: return Loc.string("System", comment: "Section of the action list: system commands and links.")
            case .scripts: return Loc.string("Scripts", comment: "Section of the action list: shell commands and AppleScript.")
            case .modes: return Loc.string("Modes", comment: "Section of the action list: variables, named switches that rules set and test (a mode of the keyboard such as “navigation”).")
            case .flow: return Loc.string("Other", comment: "Section of the action list: show text, wait.")
            }
        }
    }

    /// The action's name in the list, the rule sentence and new rule names. Imperative, like a menu command.
    public var title: String {
        switch self {
        case .quitFrontApp: return Loc.string("Quit app", comment: "Action: quit the app in front. Like the Quit menu command.")
        case .forceQuitFrontApp: return Loc.string("Force quit app", comment: "Action: force quit the app in front. Use the macOS term for Force Quit.")
        case .hideFrontApp: return Loc.string("Hide app", comment: "Action: hide the app in front. Like the Hide menu command.")
        case .closeFrontWindow: return Loc.string("Close window", comment: "Action: close the front window.")
        case .minimizeFrontWindow: return Loc.string("Minimize window", comment: "Action: minimize the front window into the Dock. Use the macOS term for Minimize.")
        case .restoreLayout: return Loc.string("Restore window layout", comment: "Action: put windows back where a saved layout had them.")
        case .snapToArea: return Loc.string("Move window to an area", comment: "Action: move and resize the front window to an area picked on a grid.")
        case .snapWindow: return Loc.string("Move window", comment: "Action: move and resize the front window to a half, a quarter, maximize or center.")
        case .sendShortcut: return Loc.string("Press keys", comment: "Action: press a key combination, as if typed.")
        case .openApp: return Loc.string("Open app", comment: "Action: open (launch) an app.")
        case .openURL: return Loc.string("Open link", comment: "Action: open a link (URL).")
        case .system: return Loc.string("System command", comment: "Action: a system command such as Mission Control or Lock Screen.")
        case .showHUD: return Loc.string("Show text", comment: "Action: show a short text on screen.")
        case .delay: return Loc.string("Wait", comment: "Action: wait a number of seconds before the next action.")
        case .runShell: return Loc.string("Run shell command", comment: "Action: run a command in the shell (zsh).")
        case .runAppleScript: return Loc.string("Run AppleScript", comment: "Action: run an AppleScript. “AppleScript” is a name.")
        case .adjustLevel: return Loc.string("Adjust level", comment: "Action: the display brightness or the volume follows a finger sliding along an edge of the trackpad. The level is chosen next to it.")
        case .switchWindows: return Loc.string("Switch windows", comment: "Action: a list of the open windows follows the fingers and the one chosen comes to the front. Use the macOS word for windows. Also the action's title in rules.")
        case .pressKeys: return Loc.string("Press several keys", comment: "Action: press a number of key combinations one after the other, in order (up to 32), each one down and up, as if typed. Not the same as “Press keys”, which presses one.")
        case .setVariable: return Loc.string("Set variable", comment: "Action: a variable, a named switch that rules set and test (“navigation”), gets a value: On, Off or a value of one's own.")
        case .toggleVariable: return Loc.string("Switch variable on or off", comment: "Action: a variable, a named switch that rules set and test, goes from off to on, or from on to off.")
        case .switchLayout: return Loc.string("Switch keyboard layout", comment: "Action: select another keyboard layout (input source): a chosen one, the next or the previous one. Use the macOS terms for input source and keyboard layout.")
        case .showSnippets: return Loc.string("Show snippets", comment: "Action: open the panel of snippets (saved texts) to find one and insert it into the app in front. Also the action's title in rules.")
        case .lockForCleaning: return Loc.string("Lock for cleaning", comment: "Action: lock the keyboard (and if set the trackpad and mouse) for a while, so the Mac can be wiped. Also the action's title in rules.")
        case .playMacro: return Loc.string("Play macro", comment: "Action: play a macro, a list of key presses, clicks and pauses, one after the other.")
        case .keepAwake: return Loc.string("Keep awake", comment: "Action: keep the Mac from going to sleep by itself, for a time or until switched off. Also the feature's name. Use the macOS word for sleep.")
        case .showMenuShortcuts: return Loc.string("Show menu shortcuts", comment: "Action: show a panel with the keyboard shortcuts that are in the menus of the app in front. Also the action's title in rules.")
        case .middleClick: return Loc.string("Middle click", comment: "Action: click the middle mouse button (the wheel) where the pointer is. Opens a link in a new tab in browsers. Also a default rule name.")
        }
    }

    /// Extra words the search knows: the translated ones and the English ones, so an English word still
    /// finds the action in any language.
    public var keywords: [String] {
        let localized = localizedKeywords
        let english = Loc.inEnglish { localizedKeywords }
        return localized == english ? localized : localized + english
    }

    private var localizedKeywords: [String] {
        let words: String
        switch self {
        case .quitFrontApp: words = Loc.string("close exit front", comment: "Search words for the Quit app action, separated by spaces. Not shown. Add synonyms users of your language would type.")
        case .forceQuitFrontApp: words = Loc.string("kill terminate front", comment: "Search words for the Force quit app action, separated by spaces. Not shown.")
        case .hideFrontApp, .closeFrontWindow: words = Loc.string("front", comment: "Search word for actions on the front app or window. Not shown.")
        case .minimizeFrontWindow: words = Loc.string("front dock minimise", comment: "Search words for the Minimize window action, separated by spaces. Not shown.")
        case .restoreLayout: words = Loc.string("layout windows restore arrange saved", comment: "Search words for the action Restore window layout, separated by spaces. Not shown.")
        case .snapToArea: words = Loc.string("grid area snap resize place custom", comment: "Search words for the action Move window to an area, separated by spaces. Not shown.")
        case .snapWindow: words = Loc.string("snap half maximize center left right resize", comment: "Search words for the Move window action, separated by spaces. Not shown.")
        case .sendShortcut: words = Loc.string("shortcut send keyboard combo", comment: "Search words for the Press keys action, separated by spaces. Not shown.")
        case .openApp: words = Loc.string("launch start application", comment: "Search words for the Open app action, separated by spaces. Not shown.")
        case .openURL: words = Loc.string("url web website browser", comment: "Search words for the Open link action, separated by spaces. Not shown.")
        case .system: words = Loc.string("mission control lock sleep display dark mode appearance eject disk trash empty", comment: "Search words for the System command action, separated by spaces. Not shown. Add the words people use for these commands.")
        case .showHUD: words = Loc.string("hud message notify", comment: "Search words for the Show text action, separated by spaces. Not shown.")
        case .delay: words = Loc.string("delay pause seconds", comment: "Search words for the Wait action, separated by spaces. Not shown.")
        case .runShell: words = Loc.string("terminal bash zsh script", comment: "Search words for the Run shell command action, separated by spaces. Not shown.")
        case .runAppleScript: words = Loc.string("script osascript", comment: "Search words for the Run AppleScript action, separated by spaces. Not shown.")
        case .adjustLevel: words = Loc.string("brightness volume sound display slider edge", comment: "Search words for the Adjust level action, separated by spaces. Not shown.")
        case .switchWindows: words = Loc.string("window windows switch switcher alt tab cycle list", comment: "Search words for the Switch windows action, separated by spaces. Not shown. Add the words people use for switching between windows, e.g. what the app switcher is called.")
        case .pressKeys: words = Loc.string("keys sequence macro type several in order", comment: "Search words for the Press several keys action, separated by spaces. Not shown.")
        case .setVariable: words = Loc.string("variable mode state flag set on off", comment: "Search words for the Set variable action, separated by spaces. Not shown.")
        case .toggleVariable: words = Loc.string("variable mode state flag toggle switch on off", comment: "Search words for the Switch variable on or off action, separated by spaces. Not shown.")
        case .showSnippets: words = Loc.string("snippet text template phrase insert paste search", comment: "Search words for the Show snippets action, separated by spaces. Not shown. Add the words people use for saved texts.")
        case .switchLayout: words = Loc.string("keyboard layout input source language change", comment: "Search words for the Switch keyboard layout action, separated by spaces. Not shown. Add the words people use for changing the keyboard language.")
        case .lockForCleaning: words = Loc.string("clean wipe lock keyboard trackpad screen", comment: "Search words for the Lock for cleaning action, separated by spaces. Not shown. Add the words people use for cleaning a keyboard or screen.")
        case .playMacro: words = Loc.string("macro record replay automate steps clicks", comment: "Search words for the Play macro action, separated by spaces. Not shown. Add the words people use for automating keys and clicks.")
        case .keepAwake: words = Loc.string("awake sleep caffeine insomnia display battery", comment: "Search words for the Keep awake action, separated by spaces. Not shown. Add the words people use for stopping a computer from sleeping.")
        case .showMenuShortcuts: words = Loc.string("menu shortcuts keys cheat sheet list commands help", comment: "Search words for the Show menu shortcuts action, separated by spaces. Not shown. Add the words people use for a list of keyboard shortcuts.")
        case .middleClick: words = Loc.string("mouse button wheel third tab", comment: "Search words for the Middle click action, separated by spaces. Not shown.")
        }
        return words.split(separator: " ").map(String.init)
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
        case .snapToArea: return "rectangle.split.3x3"
        case .restoreLayout: return "uiwindow.split.2x1"
        case .sendShortcut: return "command"
        case .openApp: return "app"
        case .openURL: return "link"
        case .system: return "gearshape"
        case .showHUD: return "text.bubble"
        case .delay: return "timer"
        case .runShell: return "terminal"
        case .runAppleScript: return "applescript"
        case .adjustLevel: return "slider.vertical.3"
        case .switchWindows: return "macwindow.on.rectangle"
        case .middleClick: return "computermouse"
        case .pressKeys: return "keyboard"
        case .setVariable: return "switch.2"
        case .toggleVariable: return "togglepower"
        case .showSnippets: return "text.quote"
        case .switchLayout: return "globe"
        case .lockForCleaning: return "sparkles"
        case .playMacro: return "play.rectangle"
        case .keepAwake: return "cup.and.saucer"
        case .showMenuShortcuts: return "command.square"
        }
    }

    public var category: Category {
        switch self {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .openApp: return .apps
        case .closeFrontWindow, .minimizeFrontWindow, .snapWindow, .snapToArea, .restoreLayout, .switchWindows: return .windows
        case .sendShortcut, .pressKeys, .playMacro, .showSnippets, .switchLayout, .lockForCleaning, .showMenuShortcuts: return .keyboard
        case .middleClick: return .mouse
        case .setVariable, .toggleVariable: return .modes
        case .openURL, .system, .adjustLevel, .keepAwake: return .system
        case .runShell, .runAppleScript: return .scripts
        case .showHUD, .delay: return .flow
        }
    }

    public var parameter: Parameter {
        switch self {
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow, .middleClick, .showSnippets, .lockForCleaning, .showMenuShortcuts:
            return .none
        case .snapWindow: return .snapPosition
        case .snapToArea: return .gridArea
        case .restoreLayout: return .windowLayout
        case .sendShortcut: return .keyCombo
        case .openApp: return .app
        case .openURL: return .url
        case .system: return .systemCommand
        case .showHUD: return .text
        case .delay: return .seconds
        case .runShell: return .shellCommand
        case .runAppleScript: return .appleScript
        case .adjustLevel: return .level
        case .switchWindows: return .windowPick
        case .pressKeys: return .keyComboList
        case .setVariable: return .variableValue
        case .toggleVariable: return .variableName
        case .switchLayout: return .layout
        case .playMacro: return .macro
        case .keepAwake: return .keepAwake
        }
    }

    /// The action follows the fingers instead of running once (`Action.isContinuous`): Adjust level, Switch windows.
    public var isContinuous: Bool { makeDefault().isContinuous }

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
        case .snapToArea: return .snapToArea(area: GridArea())
        case .restoreLayout: return .restoreLayout(name: "")
        case .sendShortcut: return .sendShortcut(combo: KeyCombo(key: "", modifiers: []))
        case .openApp: return .openApp(bundleID: "")
        case .openURL: return .openURL(url: "")
        case .system: return .system(command: .missionControl)
        case .showHUD: return .showHUD(text: "")
        case .delay: return .delay(seconds: 0.5)
        case .runShell: return .runShell(command: "")
        case .runAppleScript: return .runAppleScript(source: "")
        case .adjustLevel: return .adjustLevel(level: .brightness)
        case .middleClick: return .middleClick
        case .showSnippets: return .showSnippets
        case .lockForCleaning: return .lockForCleaning
        case .switchLayout: return .switchLayout(target: .next)
        case .switchWindows: return .switchWindows(style: .windows, pick: .lift)
        case .pressKeys: return .pressKeys(combos: [KeyCombo(key: "", modifiers: [])])
        case .setVariable: return .setVariable(name: "", value: VariableRules.on)
        case .toggleVariable: return .toggleVariable(name: "")
        // No step yet: the editor asks for one before the rule can be saved.
        case .playMacro: return .playMacro(macro: Macro())
        case .keepAwake: return .keepAwake(request: .untilOff)
        case .showMenuShortcuts: return .showMenuShortcuts
        }
    }
}

public enum ActionCatalog {
    /// Kinds in list order: by category, then as declared.
    public static let kinds: [ActionKind] = ActionKind.Category.allCases.flatMap { category in
        ActionKind.allCases.filter { $0.category == category }
    }

    /// Finds actions by their translated words and by the English ones (#41).
    public static func search(_ query: String) -> [ActionKind] {
        kinds.filter { kind in
            let english = Loc.inEnglish { [kind.title, kind.category.title] }
            return CatalogSearch.matches(query, title: kind.title, keywords: kind.keywords + [kind.category.title] + english)
        }
    }

    /// What the list offers for a rule with `trigger` (ADR-0044): the actions that follow the fingers only under a
    /// trigger that does, as the rule needs; otherwise `search`'s result without them.
    public static func search(_ query: String, trigger: Trigger?) -> [ActionKind] {
        let found = search(query)
        return trigger?.isContinuous == true ? found : found.filter { !$0.isContinuous }
    }

    /// The longest wait the action queue honours (`ActionExecutor` clamps to it).
    public static let maxDelay: Double = 30
    public static let minDelay: Double = 0.1

    /// Why the action cannot be saved as it is, or nil if it can.
    public static func problem(in action: Action) -> String? {
        switch action {
        case .sendShortcut(let combo):
            return combo.key.isEmpty ? Loc.string("Record the keys to press", comment: "Why a rule cannot be saved: a Press keys action has no keys yet. Shown after “Action 1: ”.") : nil
        case .openApp(let bundleID):
            return bundleID.trimmed.isEmpty ? Loc.string("Choose an app to open", comment: "Why a rule cannot be saved: an Open app action has no app yet.") : nil
        case .openURL(let url):
            let text = url.trimmed
            if text.isEmpty { return Loc.string("Enter a link to open", comment: "Why a rule cannot be saved: an Open link action has no link yet.") }
            guard let parsed = URL(string: text), let scheme = parsed.scheme, !scheme.isEmpty else {
                return Loc.format("“%@” is not a full link, such as https://example.com", text, comment: "Why a rule cannot be saved: the text typed is not a complete link. %@ is the text typed. Keep https://example.com as it is.")
            }
            return nil
        case .runShell(let command):
            return command.trimmed.isEmpty ? Loc.string("Enter a shell command", comment: "Why a rule cannot be saved: a Run shell command action is empty.") : nil
        case .runAppleScript(let source):
            return source.trimmed.isEmpty ? Loc.string("Enter an AppleScript", comment: "Why a rule cannot be saved: a Run AppleScript action is empty.") : nil
        case .showHUD(let text):
            return text.trimmed.isEmpty ? Loc.string("Enter the text to show", comment: "Why a rule cannot be saved: a Show text action has no text.") : nil
        case .delay(let seconds):
            return (minDelay...maxDelay).contains(seconds)
                ? nil
                : Loc.format("Wait between %1$@ and %2$@ seconds", Loc.number(minDelay), Loc.number(maxDelay), comment: "Why a rule cannot be saved: the wait is too short or too long. %1$@ and %2$@ are numbers (0.1 and 30).")
        case .pressKeys(let combos):
            if combos.isEmpty || combos.contains(where: { $0.key.isEmpty }) {
                return Loc.string("Record every key to press", comment: "Why a rule cannot be saved: a Press several keys action has an empty place, or no keys. Shown after “Action 1: ”.")
            }
            if combos.count > VariableRules.maxPressedKeys {
                return Loc.format("Press at most %lld keys", VariableRules.maxPressedKeys, comment: "Why a rule cannot be saved: a Press several keys action has too many keys. %lld is the most allowed (32).")
            }
            return nil
        case .playMacro(let macro):
            return macroProblem(macro)
        case .setVariable(let name, let value):
            if let problem = variableProblem(name: name) { return problem }
            return valueProblem(value)
        case .toggleVariable(let name):
            return variableProblem(name: name)
        case .switchLayout(let target):
            return target.isStorable ? nil : Loc.string("Choose a keyboard layout", comment: "Why a rule cannot be saved: a Switch keyboard layout action has no layout. Shown after “Action 1: ”.")
        default:
            return nil
        }
    }

    private static func macroProblem(_ macro: Macro) -> String? {
        if macro.steps.isEmpty {
            return Loc.string("Add at least one step", comment: "Why a rule cannot be saved: a Play macro action has no steps. Shown after “Action 1: ”.")
        }
        if macro.steps.count > Macro.maxSteps {
            return Loc.format("Use at most %lld steps", Macro.maxSteps, comment: "Why a rule cannot be saved: a macro has too many steps. %lld is the most allowed (200).")
        }
        if macro.steps.contains(where: { if case .key(let combo, _) = $0 { return combo.key.isEmpty } else { return false } }) {
            return Loc.string("Record every key to press", comment: "Why a rule cannot be saved: a Press several keys action has an empty place, or no keys. Shown after “Action 1: ”.")
        }
        if macro.steps.contains(where: { !$0.isStorable }) || macro.totalPause > Macro.maxTotalPause {
            return Loc.format("A pause is at most %1$lld seconds, all pauses together at most %2$lld minutes, and a click’s place at most %3$lld points away", Int(Macro.maxPause), Int(Macro.maxTotalPause / 60), Int(Macro.maxPlace), comment: "Why a rule cannot be saved: a value of a macro is out of range. %1$lld is 30, %2$lld is 10, %3$lld is 100000.")
        }
        return nil
    }

    /// What is said of a name or value with blanks at either end: it is never trimmed behind the user's back (a rule's condition and the
    /// action that sets it must keep matching), so it has to be fixed.
    static var paddedProblem: String {
        Loc.string("Remove the spaces before and after the text", comment: "Why a rule cannot be saved: the name or value of a variable starts or ends with a space. Spaces inside are fine.")
    }

    /// What is said of a name or value with a character that is not allowed: which one it is (made visible, with its code point), and
    /// what is allowed.
    static func charactersProblem(_ scalar: Unicode.Scalar) -> String {
        let shown = VisibleText.make(String(Character(scalar))).text
        var hex = String(scalar.value, radix: 16, uppercase: true)
        while hex.count < 4 { hex = "0" + hex }
        return Loc.format("%1$@ (U+%2$@) is not allowed here. Use only letters, digits, single spaces, apostrophes inside a word, and - _ . : / +", shown, hex, comment: "Why a rule cannot be saved: the name or value of a variable holds a character that is not allowed. %1$@ is that character (an invisible one is shown as a code point), %2$@ its Unicode number, e.g. 201D. The characters after “and” are shown as they are.")
    }

    private static func lengthProblem(_ what: Problem) -> String {
        switch what {
        case .name: return Loc.format("Enter a name of 1 to %lld characters for the variable", VariableRules.maxLength, comment: "Why a rule cannot be saved: the name of a variable is empty or too long. %lld is the most characters (40).")
        case .value: return Loc.format("Enter a value of 1 to %lld characters", VariableRules.maxLength, comment: "Why a rule cannot be saved: the value a variable is set to is empty or too long. %lld is the most characters (40).")
        }
    }

    private enum Problem { case name, value }

    private static func problem(of text: String, as what: Problem) -> String? {
        if text != text.trimmed { return paddedProblem }
        switch VariableRules.problem(text) {
        case nil: return nil
        case .empty?, .tooLong?: return lengthProblem(what)
        case .character(let scalar)?: return charactersProblem(scalar)
        }
    }

    /// Why a variable's value cannot be saved, or nil.
    public static func valueProblem(_ value: String) -> String? { problem(of: value, as: .value) }

    /// Why a variable's name cannot be saved, or nil.
    public static func variableProblem(name: String) -> String? { problem(of: name, as: .name) }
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
        case .snapToArea: return .snapToArea
        case .restoreLayout: return .restoreLayout
        case .system: return .system
        case .showHUD: return .showHUD
        case .delay: return .delay
        case .adjustLevel: return .adjustLevel
        case .middleClick: return .middleClick
        case .switchWindows: return .switchWindows
        case .pressKeys: return .pressKeys
        case .setVariable: return .setVariable
        case .toggleVariable: return .toggleVariable
        case .showSnippets: return .showSnippets
        case .switchLayout: return .switchLayout
        case .lockForCleaning: return .lockForCleaning
        case .playMacro: return .playMacro
        case .keepAwake: return .keepAwake
        case .showMenuShortcuts: return .showMenuShortcuts
        }
    }

    /// Which layout the Switch keyboard layout action asks for; nil for any other action.
    public var layoutTarget: KeyboardLayoutTarget? {
        if case .switchLayout(let target) = self { return target }
        return nil
    }

    public func withLayoutTarget(_ target: KeyboardLayoutTarget) -> Action {
        if case .switchLayout = self { return .switchLayout(target: target) }
        return self
    }

    /// What Keep awake asks for; nil for any other action.
    public var keepAwakeRequest: KeepAwakeRequest? {
        if case .keepAwake(let request) = self { return request }
        return nil
    }

    public func withKeepAwakeRequest(_ request: KeepAwakeRequest) -> Action {
        if case .keepAwake = self { return .keepAwake(request: request) }
        return self
    }

    /// The macro of Play macro; nil for any other action.
    public var macro: Macro? {
        if case .playMacro(let macro) = self { return macro }
        return nil
    }

    public func withMacro(_ macro: Macro) -> Action {
        if case .playMacro = self { return .playMacro(macro: macro) }
        return self
    }

    /// The combinations of Press several keys; nil for any other action.
    public var keyCombos: [KeyCombo]? {
        if case .pressKeys(let combos) = self { return combos }
        return nil
    }

    public func withKeyCombos(_ combos: [KeyCombo]) -> Action {
        if case .pressKeys = self { return .pressKeys(combos: combos) }
        return self
    }

    /// The variable a variable action names; nil for any other action.
    public var variableName: String? {
        switch self {
        case .setVariable(let name, _), .toggleVariable(let name): return name
        default: return nil
        }
    }

    /// What Set variable sets it to; nil for any other action.
    public var variableValue: String? {
        if case .setVariable(_, let value) = self { return value }
        return nil
    }

    public func withVariableName(_ name: String) -> Action {
        switch self {
        case .setVariable(_, let value): return .setVariable(name: name, value: value)
        case .toggleVariable: return .toggleVariable(name: name)
        default: return self
        }
    }

    public func withVariableValue(_ value: String) -> Action {
        if case .setVariable(let name, _) = self { return .setVariable(name: name, value: value) }
        return self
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

    public var layoutName: String? {
        if case .restoreLayout(let name) = self { return name }
        return nil
    }

    public func withLayoutName(_ name: String) -> Action {
        if case .restoreLayout = self { return .restoreLayout(name: name) }
        return self
    }

    public var gridArea: GridArea? {
        if case .snapToArea(let value) = self { return value }
        return nil
    }

    public func withGridArea(_ area: GridArea) -> Action {
        if case .snapToArea = self { return .snapToArea(area: area) }
        return self
    }

    public var systemLevel: SystemLevel? {
        if case .adjustLevel(let value) = self { return value }
        return nil
    }

    public func withSystemLevel(_ level: SystemLevel) -> Action {
        if case .adjustLevel = self { return .adjustLevel(level: level) }
        return self
    }

    /// How a window switch ends; nil for any other action.
    public var windowPick: WindowSwitchPick? {
        if case .switchWindows(_, let pick) = self { return pick }
        return nil
    }

    /// What a window switch switches between; nil for any other action.
    public var windowStyle: WindowSwitchStyle? {
        if case .switchWindows(let style, _) = self { return style }
        return nil
    }

    public func withWindowStyle(_ style: WindowSwitchStyle) -> Action {
        if case .switchWindows(_, let pick) = self { return .switchWindows(style: style, pick: pick) }
        return self
    }

    public func withWindowPick(_ pick: WindowSwitchPick) -> Action {
        if case .switchWindows(let style, _) = self { return .switchWindows(style: style, pick: pick) }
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
    /// The picker's groups, in its order: a divider goes between them.
    public static let groups: [[SnapPosition]] = [
        [.leftHalf, .rightHalf, .topHalf, .bottomHalf], [.topLeft, .topRight, .bottomLeft, .bottomRight],
        [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
        [.topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth],
        [.maximize, .center, .restore], [.nextDisplay, .previousDisplay],
    ]

    /// In action titles, rule sentences and default rule names: "Window left half", "Maximize window".
    public var actionTitle: String {
        switch self {
        case .leftHalf: return Loc.string("Window left half", comment: "Action title: move the front window to the left half of the screen. Also a default rule name.")
        case .rightHalf: return Loc.string("Window right half", comment: "Action title: move the front window to the right half of the screen. Also a default rule name.")
        case .topHalf: return Loc.string("Window top half", comment: "Action title: move the front window to the top half of the screen.")
        case .bottomHalf: return Loc.string("Window bottom half", comment: "Action title: move the front window to the bottom half of the screen.")
        case .topLeft: return Loc.string("Window top left quarter", comment: "Action title: move the front window to the top left quarter of the screen.")
        case .topRight: return Loc.string("Window top right quarter", comment: "Action title: move the front window to the top right quarter of the screen.")
        case .bottomLeft: return Loc.string("Window bottom left quarter", comment: "Action title: move the front window to the bottom left quarter of the screen.")
        case .bottomRight: return Loc.string("Window bottom right quarter", comment: "Action title: move the front window to the bottom right quarter of the screen.")
        case .maximize: return Loc.string("Maximize window", comment: "Action title: make the front window fill the screen (not full screen). Also a default rule name.")
        case .center: return Loc.string("Center window", comment: "Action title: move the front window to the middle of the screen. Also a default rule name.")
        case .leftThird: return Loc.string("Window left third", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .centerThird: return Loc.string("Window center third", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .rightThird: return Loc.string("Window right third", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .leftTwoThirds: return Loc.string("Window left two thirds", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .rightTwoThirds: return Loc.string("Window right two thirds", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .topLeftSixth: return Loc.string("Window top left sixth", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .topCenterSixth: return Loc.string("Window top center sixth", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .topRightSixth: return Loc.string("Window top right sixth", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .bottomLeftSixth: return Loc.string("Window bottom left sixth", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .bottomCenterSixth: return Loc.string("Window bottom center sixth", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .bottomRightSixth: return Loc.string("Window bottom right sixth", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .nextDisplay: return Loc.string("Window to the next display", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .previousDisplay: return Loc.string("Window to the previous display", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        case .restore: return Loc.string("Window back to its place", comment: "Action title: move the front window there (the position is in the text). Also a default rule name.")
        }
    }

    /// In the Move window action's position picker.
    public var title: String {
        switch self {
        case .leftHalf: return Loc.string("Left half", comment: "Window position picker: the left half of the screen.")
        case .rightHalf: return Loc.string("Right half", comment: "Window position picker: the right half of the screen.")
        case .topHalf: return Loc.string("Top half", comment: "Window position picker: the top half of the screen.")
        case .bottomHalf: return Loc.string("Bottom half", comment: "Window position picker: the bottom half of the screen.")
        case .topLeft: return Loc.string("Top left quarter", comment: "Window position picker: the top left quarter of the screen.")
        case .topRight: return Loc.string("Top right quarter", comment: "Window position picker: the top right quarter of the screen.")
        case .bottomLeft: return Loc.string("Bottom left quarter", comment: "Window position picker: the bottom left quarter of the screen.")
        case .bottomRight: return Loc.string("Bottom right quarter", comment: "Window position picker: the bottom right quarter of the screen.")
        case .maximize: return Loc.string("Maximize", comment: "Window position picker: fill the screen (not full screen).")
        case .center: return Loc.string("Center", comment: "Window position picker: the middle of the screen, size unchanged.")
        case .leftThird: return Loc.string("Left third", comment: "Window position picker: a place or a move on the screen.")
        case .centerThird: return Loc.string("Center third", comment: "Window position picker: a place or a move on the screen.")
        case .rightThird: return Loc.string("Right third", comment: "Window position picker: a place or a move on the screen.")
        case .leftTwoThirds: return Loc.string("Left two thirds", comment: "Window position picker: a place or a move on the screen.")
        case .rightTwoThirds: return Loc.string("Right two thirds", comment: "Window position picker: a place or a move on the screen.")
        case .topLeftSixth: return Loc.string("Top left sixth", comment: "Window position picker: a place or a move on the screen.")
        case .topCenterSixth: return Loc.string("Top center sixth", comment: "Window position picker: a place or a move on the screen.")
        case .topRightSixth: return Loc.string("Top right sixth", comment: "Window position picker: a place or a move on the screen.")
        case .bottomLeftSixth: return Loc.string("Bottom left sixth", comment: "Window position picker: a place or a move on the screen.")
        case .bottomCenterSixth: return Loc.string("Bottom center sixth", comment: "Window position picker: a place or a move on the screen.")
        case .bottomRightSixth: return Loc.string("Bottom right sixth", comment: "Window position picker: a place or a move on the screen.")
        case .nextDisplay: return Loc.string("Next display", comment: "Window position picker: a place or a move on the screen.")
        case .previousDisplay: return Loc.string("Previous display", comment: "Window position picker: a place or a move on the screen.")
        case .restore: return Loc.string("Previous place", comment: "Window position picker: a place or a move on the screen.")
        }
    }
}

extension SystemCommand {
    public var title: String {
        switch self {
        case .previousSpace: return Loc.string("Go to the Space on the left", comment: "System command: show the previous desktop (Space). Use macOS's word for Space.")
        case .nextSpace: return Loc.string("Go to the Space on the right", comment: "System command: show the next desktop (Space). Use macOS's word for Space.")
        case .toggleMicrophone: return Loc.string("Mute or unmute the microphone", comment: "System command: the Mac's microphone goes off or on again.")
        case .cleanLink: return Loc.string("Remove tracking from the copied link", comment: "System command: takes the tracking parameters off the web address on the clipboard.")
        case .showShelf: return Loc.string("Show the Shelf", comment: "System command: opens the window where files are put aside. Shelf is the name of the tool.")
        case .showScratchpad: return Loc.string("Show the Scratchpad", comment: "System command: opens the window for quick notes. Scratchpad is the name of the tool.")
        case .showUninstaller: return Loc.string("Uninstall an app…", comment: "System command: opens the window that removes an app and its files.")
        case .showCleaner: return Loc.string("Clean up caches and logs…", comment: "System command: opens the window that moves cache and log files to the Trash.")
        case .showHomebrew: return Loc.string("Show Homebrew packages", comment: "System command: opens the window with what Homebrew has installed.")
        case .finderCut: return Loc.string("Cut files in Finder", comment: "System command: marks the files selected in Finder to be moved.")
        case .finderPaste: return Loc.string("Paste, moving cut files in Finder", comment: "System command: pastes; files that were cut in Finder are moved instead of copied.")
        case .finderNewFile: return Loc.string("New text file in Finder", comment: "System command: makes an empty text file in the folder Finder shows.")
        case .showCommandBar: return Loc.string("Show the Command Bar", comment: "System command: opens the window with one search field for rules, tools and apps. Command Bar is the name of the tool.")
        case .showPorts: return Loc.string("Show listening ports", comment: "System command: opens the window with the network ports programs of this Mac wait on.")
        case .showClipboardHistory: return Loc.string("Show the clipboard history", comment: "System command: opens the window with what was copied lately.")
        case .showRadialMenu: return Loc.string("Show the radial menu", comment: "System command: the chosen rules appear in a circle around the pointer.")
        case .screenshotToClipboard: return Loc.string("Copy a screenshot of an area", comment: "System command: the user drags over a part of the screen; its picture goes to the clipboard.")
        case .screenshotToFile: return Loc.string("Save a screenshot of an area to the Desktop", comment: "System command: the user drags over a part of the screen; its picture becomes a file on the Desktop.")
        case .recordScreen: return Loc.string("Record the screen", comment: "System command: opens macOS's screen recording; the film is saved to the Desktop.")
        case .copyTextFromScreen: return Loc.string("Copy text from the screen", comment: "System command: the user drags over a part of the screen; the text in it is read and copied.")
        case .pickColor: return Loc.string("Pick a colour from the screen", comment: "System command: the colour picker; the colour's code is copied.")
        case .missionControl: return Loc.string("Mission Control", comment: "System command and macOS feature name. Use the name macOS uses in your language.")
        case .lockScreen: return Loc.string("Lock screen", comment: "System command: lock the screen, like Lock Screen in the Apple menu.")
        case .sleepDisplay: return Loc.string("Turn display off", comment: "System command: put the display to sleep.")
        case .toggleDarkMode: return Loc.string("Switch Dark Mode on or off", comment: "System command: the Mac's appearance goes from light to dark or back. Use the macOS name for Dark Mode.")
        case .ejectDisks: return Loc.string("Eject disks", comment: "System command: eject every external and removable disk, as Finder's Eject does. Use Finder's word for Eject.")
        case .fanBoost: return Loc.string("Fan Boost for 5 minutes", comment: "System command: the Mac's fans at full speed for five minutes; again to end it.")
        case .fansMacOS: return Loc.string("Fans: macOS", comment: "System command: macOS controls the Mac's fans again.")
        case .fansSilent: return Loc.string("Fans: Silent", comment: "System command: the fan profile that stays quiet.")
        case .fansAdaptive: return Loc.string("Fans: Adaptive", comment: "System command: the fan profile that follows the temperature.")
        case .fansTurbo: return Loc.string("Fans: Turbo", comment: "System command: the fans at full speed.")
        case .emptyTrash: return Loc.string("Empty Trash", comment: "System command: empty the Trash; Dexterity asks first. Use Finder's words, as in its menu.")
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .missionControl: return "rectangle.3.group"
        case .toggleMicrophone: return "mic.slash"
        case .cleanLink: return "link"
        case .showClipboardHistory: return "list.clipboard"
        case .showShelf: return "tray"
        case .showScratchpad: return "note.text"
        case .showPorts: return "network"
        case .showCommandBar: return "command"
        case .finderCut: return "scissors"
        case .finderPaste: return "doc.on.clipboard"
        case .finderNewFile: return "doc.badge.plus"
        case .showHomebrew: return "shippingbox"
        case .showCleaner: return "sparkles"
        case .showUninstaller: return "xmark.bin"
        case .screenshotToClipboard: return "camera.viewfinder"
        case .screenshotToFile: return "camera"
        case .recordScreen: return "record.circle"
        case .copyTextFromScreen: return "text.viewfinder"
        case .pickColor: return "eyedropper"
        case .showRadialMenu: return "circle.grid.cross"
        case .previousSpace: return "arrow.left.square"
        case .nextSpace: return "arrow.right.square"
        case .lockScreen: return "lock"
        case .sleepDisplay: return "display"
        case .toggleDarkMode: return "circle.lefthalf.filled"
        case .ejectDisks: return "eject"
        case .emptyTrash: return "trash"
        case .fanBoost: return "bolt"
        case .fansMacOS: return "gauge"
        case .fansSilent: return "leaf"
        case .fansAdaptive: return "sparkle"
        case .fansTurbo: return "fanblades"
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
