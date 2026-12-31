import Foundation

/// The list of the section Keyboard Shortcuts (#113): Dexterity's rules with a keyboard trigger and macOS's own shortcuts, with what
/// uses the same keys marked. Pure: rules and shortcuts in, rows out. Rows hold rule names and keys, so they are for the
/// window only: never logged, stored or reported (ADR-0015).
public struct ShortcutRow: Codable, Hashable, Identifiable, Sendable {
    public enum ID: Codable, Hashable, Sendable {
        case rule(UUID)
        case system(Int)
    }

    public var id: ID
    /// The keys as the list shows them: "⌃⌥⌘T", or the trigger in words for one that is not one combination.
    public var keys: String
    /// What it does: the rule's name, or macOS's name of the shortcut.
    public var name: String
    public var isOn: Bool
    /// A rule that waits for approval (ADR-0034): it does not run until then.
    public var isWaiting: Bool
    /// Bundle IDs; both empty: every app.
    public var onlyInApps: [String]
    public var exceptApps: [String]
    /// One plain sentence for each thing that uses the same keys.
    public var conflicts: [String]
    /// The keys' names in rule files ("left", "space", "j"), so a search finds them however they are drawn.
    public var keyNames: [String]
    /// What the row's modifiers are called. Kept apart: a search finds them only from their start.
    public var modifierWords: [String] = []

    public var isDexterity: Bool {
        if case .rule = id { return true }
        return false
    }
}

public enum ShortcutFilter: String, CaseIterable, Hashable, Sendable {
    case all, dexterity, macOS, conflicts

    public func includes(_ row: ShortcutRow) -> Bool {
        switch self {
        case .all: return true
        case .dexterity: return row.isDexterity
        case .macOS: return !row.isDexterity
        case .conflicts: return !row.conflicts.isEmpty
        }
    }
}

public enum ShortcutSheet {
    /// The keys of a macOS shortcut, or of one combination: "⌃⇧F4", "fn ⌃←".
    public static func keys(code: UInt16, modifiers: ModifierKeys, globe: Bool = false) -> String {
        (globe ? "fn " : "") + modifiers.symbols + keyName(code)
    }

    /// The punctuation keys as their character, as macOS's menus draw them, not as a rule file spells them.
    private static let characters: [String: String] = [
        "grave": "`", "minus": "-", "equal": "=", "leftbracket": "[", "rightbracket": "]", "backslash": "\\",
        "semicolon": ";", "quote": "'", "comma": ",", "period": ".", "slash": "/"
    ]

    private static func keyName(_ code: UInt16) -> String {
        let name = KeyCodes.name(for: code)
        if let character = characters[name] { return character }
        let shown = KeyCodes.displayName(for: name)
        // A key with no name of its own comes back as its file spelling, in capitals.
        guard shown.hasPrefix("KEYCODE:") else { return shown }
        return Loc.format("Key %lld", Int(code), comment: "A key Dexterity has no name for, in the list of the section Keyboard Shortcuts. %lld is its number (the macOS key code).")
    }

    /// At most this many sentences on a row; one more then says how many are left out.
    static let maxSentences = 5

    /// The rows: Dexterity's in the order of the file, then macOS's by name. `waiting`: the ids of the rules that wait for
    /// an approval. A rule uses the same keys as another, as macOS or as a snippet only if both are on and can apply
    /// together; which of the two acts is said only where the engine fixes it. Snippets are no rows.
    public static func rows(rules: [Rule], waiting: Set<UUID>, system: [SystemShortcut], snippets: [Snippet] = []) -> [ShortcutRow] {
        let listed = rules.filter { isKeyboard($0.trigger) }
        // A rule that waits for approval does not run: it takes no keys from the others.
        let conflicts = ShortcutConflicts(rules: listed.filter { canRun($0) && !waiting.contains($0.id) }, system: system, snippets: snippets)
        let words = ModifierWords()
        let own = listed.map { rule -> ShortcutRow in
            let keys: String
            if case .keyboardShortcut(let combo) = rule.trigger {
                // A spelling the key tap never asks for ("keycode:49") is shown as written, not as the key it names.
                var code: UInt16?
                if case .keyboardShortcut(let asked) = rule.trigger.matchKey, let found = KeyCodes.code(for: asked.key),
                   KeyCodes.name(for: found) == asked.key.lowercased() { code = found }
                keys = code.map { self.keys(code: $0, modifiers: ModifierKeys(combo.modifiers)) } ?? visible(combo.title)
            } else {
                keys = visible(rule.trigger.title)
            }
            return ShortcutRow(id: .rule(rule.id), keys: keys, name: visible(rule.name), isOn: rule.enabled,
                               isWaiting: waiting.contains(rule.id), onlyInApps: rule.onlyInApps ?? [], exceptApps: rule.exceptApps ?? [],
                               conflicts: conflicts.sentences(for: rule), keyNames: keyNames(rule.trigger),
                               modifierWords: words.of(rule.trigger))
        }
        let macOS = system.map { shortcut -> ShortcutRow in
            ShortcutRow(id: .system(shortcut.id), keys: keys(code: shortcut.code, modifiers: shortcut.modifiers, globe: shortcut.globe),
                        name: title(of: shortcut.id), isOn: shortcut.enabled, isWaiting: false, onlyInApps: [], exceptApps: [],
                        conflicts: conflicts.sentences(for: shortcut),
                        keyNames: [KeyCodes.name(for: shortcut.code)],
                        modifierWords: words.of(shortcut.modifiers, globe: shortcut.globe))
        }
        // Stable: shortcuts of one name stay in the order of their ids.
        return own + macOS.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The rows the filter lets through that have every word of the query. A word that begins a modifier's name finds the
    /// rows with that modifier, or a word of a name that begins so; one character is a key, or the start of a word; every
    /// other word is found anywhere in the name, keys and apps. `appName`: what a bundle ID is called.
    public static func filtered(_ rows: [ShortcutRow], by filter: ShortcutFilter, query: String,
                                appName: (String) -> String) -> [ShortcutRow] {
        let words = query.split(whereSeparator: \.isWhitespace).map { folded(String($0)) }
        let modifiers = ModifierWords()
        let named = modifiers.distinct(of: modifiers.all).map(folded)
        return rows.filter { row in
            guard filter.includes(row) else { return false }
            guard !words.isEmpty else { return true }
            let apps = (row.onlyInApps + row.exceptApps).map(appName)
            let labels = folded(([row.name] + apps).joined(separator: "\n"))
            let starts = labels.split { !$0.isLetter && !$0.isNumber }
            let keys = folded(row.keys), keyNames = row.keyNames.map(folded)
            let text = ([labels, keys] + keyNames).joined(separator: "\n")
            let own = modifiers.distinct(of: row.modifierWords).map(folded)
            return words.allSatisfy { word in
                let beginsAWord = starts.contains { $0.hasPrefix(word) }
                if word.count == 1, let character = word.first {
                    // A sign (⌘, ←, a comma) is looked for in the drawn keys.
                    return keyNames.contains(word) || beginsAWord
                        || (!character.isLetter && !character.isNumber && keys.contains(word))
                }
                if named.contains(where: { $0.hasPrefix(word) }) {
                    // A whole key name too: "comma" begins "command" and is a key of its own.
                    return beginsAWord || keyNames.contains(word) || own.contains { $0.hasPrefix(word) }
                }
                return text.contains(word)
            }
        }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Loc.locale)
    }

    public static func title(of systemID: Int) -> String {
        SystemShortcutMap.name(of: systemID)
            ?? Loc.string("Another macOS shortcut", comment: "In the list of the section Keyboard Shortcuts: a keyboard shortcut of macOS whose meaning Dexterity does not know.")
    }

    static func isKeyboard(_ trigger: Trigger) -> Bool {
        switch trigger {
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText, .modifierTap: return true
        case .mouseButton, .screenEdge, .systemEvent: return false
        default: return false
        }
    }

    /// On, and able to run at all: its parts fit, its keys can be used and its conditions can hold.
    static func canRun(_ rule: Rule) -> Bool {
        rule.enabled && rule.isWellFormed && rule.trigger.hasUsableKeys
            && AppScope(rule: rule).overlaps(AppScope(only: nil, except: nil))
    }

    private static func keyNames(_ trigger: Trigger) -> [String] {
        switch trigger {
        case .keyboardShortcut(let combo): return [combo.key]
        case .keyDoublePress(let key): return [key]
        // In English words, so "right command" finds it in any language.
        case .modifierTap(let key): return [key.rawValue.replacingOccurrences(of: "_", with: " ")]
        case .keyChord(let keys): return keys
        case .keySequence(let leader, let keys): return [leader.key] + keys
        case .typedText(let text, _, _): return [text]
        default: return []
        }
    }

    /// Names and keys come from the rules file: nothing invisible in them is obeyed (ADR-0034).
    static func visible(_ text: String) -> String {
        VisibleText.make(text).text
    }
}

/// What the modifiers are called, so a search finds them however they are drawn: the English names, the usual short ones
/// and macOS's names in the app's language.
private struct ModifierWords {
    private let command = ["cmd", "command", Loc.string("Command", comment: "Name of the Command key (⌘), as macOS writes it. Used to search shortcuts."), Loc.string("Command key", comment: "Name of the Command key (⌘), as macOS writes it. Used to search shortcuts.")]
    private let option = ["opt", "option", "alt", Loc.string("Option", comment: "Name of the Option key (⌥), as macOS writes it. Used to search shortcuts."), Loc.string("Option key", comment: "Name of the Option key (⌥), as macOS writes it. Used to search shortcuts.")]
    private let control = ["ctrl", "control", Loc.string("Control", comment: "Name of the Control key (⌃), as macOS writes it. Used to search shortcuts."), Loc.string("Control key", comment: "Name of the Control key (⌃), as macOS writes it. Used to search shortcuts.")]
    private let shift = ["shift", Loc.string("Shift", comment: "Name of the Shift key (⇧), as macOS writes it. Used to search shortcuts."), Loc.string("Shift key", comment: "Name of the Shift key (⇧), as macOS writes it. Used to search shortcuts.")]

    private let globeWords = ["fn", "globe"]

    var all: [String] { command + option + control + shift + globeWords }

    /// The single words of these names that name one modifier only: "key" in "Command key" names none.
    func distinct(of names: [String]) -> [String] {
        let groups = [command, option, control, shift, globeWords].map { Set($0.flatMap(Self.split)) }
        return names.flatMap(Self.split).filter { word in groups.filter { $0.contains(word) }.count == 1 }
    }

    private static func split(_ name: String) -> [String] { name.split(separator: " ").map(String.init) }

    func of(_ modifiers: ModifierKeys, globe: Bool = false) -> [String] {
        (modifiers.contains(.cmd) ? command : []) + (modifiers.contains(.opt) ? option : [])
            + (modifiers.contains(.ctrl) ? control : []) + (modifiers.contains(.shift) ? shift : []) + (globe ? globeWords : [])
    }

    func of(_ trigger: Trigger) -> [String] {
        switch trigger {
        case .keyboardShortcut(let combo): return of(ModifierKeys(combo.modifiers))
        case .keySequence(let leader, _): return of(ModifierKeys(leader.modifiers))
        case .keyDoublePress(let key): return PressedKey.modifier(named: key).map { of(ModifierKeys([$0])) } ?? []
        case .modifierTap(let key): return of(ModifierKeys([key.modifier]))
        default: return []
        }
    }
}
