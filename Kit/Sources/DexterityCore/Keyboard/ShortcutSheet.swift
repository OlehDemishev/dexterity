import Foundation

/// The list of the Shortcuts window (#113): Dexterity's rules with a keyboard trigger and macOS's own shortcuts, with what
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
        return Loc.format("Key %lld", Int(code), comment: "A key Dexterity has no name for, in the list of the Shortcuts window. %lld is its number (the macOS key code).")
    }

    /// The rows: Dexterity's in the order of the file, then macOS's by name. `waiting`: the ids of the rules that wait for
    /// an approval. A rule uses the same keys as another, or as macOS, only if both are on; which of the two acts is not
    /// claimed.
    public static func rows(rules: [Rule], waiting: Set<UUID>, system: [SystemShortcut]) -> [ShortcutRow] {
        let listed = rules.filter { isKeyboard($0.trigger) }
        var conflicts: [ShortcutRow.ID: [String]] = [:]
        func add(_ sentence: String, to id: ShortcutRow.ID) {
            if conflicts[id]?.contains(sentence) != true { conflicts[id, default: []].append(sentence) }
        }
        let live = listed.filter(canRun)
        for rule in live {
            // The same trigger where both can apply: the one question the rule editor asks (`RuleWarnings`).
            for other in RuleWarnings.conflicting(trigger: rule.trigger, scope: AppScope(rule: rule), excluding: rule.id, in: live) {
                add(sameTrigger(other), to: .rule(rule.id))
            }
            // A leader sequence that begins with a shortcut's keys.
            guard let (leader, keys) = rule.trigger.sequenceParts else { continue }
            for neighbour in RuleWarnings.sequenceNeighbours(leader: leader, keys: keys, scope: AppScope(rule: rule), excluding: rule.id, in: live) {
                guard case .shortcut = neighbour.kind else { continue }
                add(sameKeys(neighbour.rule), to: .rule(rule.id))
                add(sameKeys(rule), to: .rule(neighbour.rule.id))
            }
        }
        for shortcut in system where shortcut.enabled && shortcut.reachesRules {
            for rule in live {
                guard let (code, modifiers) = combination(rule.trigger), code == shortcut.code, modifiers == shortcut.modifiers else { continue }
                guard !shortcut.globe else {
                    add(Loc.format("macOS uses these keys together with fn: %@.", title(of: shortcut.id), comment: "Conflict in the list of the Shortcuts window, on one of the user's rules: the rule also runs while the fn (Globe) key is held, and macOS has a shortcut with fn and the same keys. %@ is the name of that macOS shortcut."), to: .rule(rule.id))
                    add(Loc.format("The rule “%@” also runs while fn is held.", visible(rule.name), comment: "Conflict in the list of the Shortcuts window, on a macOS shortcut that is made with the fn (Globe) key. %@ is the name of the user's rule with the same keys without fn. Use the quotation marks of your language."), to: .system(shortcut.id))
                    continue
                }
                add(Loc.format("macOS uses the same keys: %@.", title(of: shortcut.id), comment: "Conflict in the list of the Shortcuts window, on one of the user's rules. %@ is the name of the macOS keyboard shortcut with the same keys."), to: .rule(rule.id))
                add(sameKeys(rule), to: .system(shortcut.id))
            }
        }
        let own = listed.map { rule -> ShortcutRow in
            let id = ShortcutRow.ID.rule(rule.id)
            let keys: String
            if case .keyboardShortcut(let combo) = rule.trigger {
                keys = KeyCodes.code(for: combo.key).map { self.keys(code: $0, modifiers: ModifierKeys(combo.modifiers)) } ?? visible(combo.title)
            } else {
                keys = visible(rule.trigger.title)
            }
            return ShortcutRow(id: id, keys: keys, name: visible(rule.name), isOn: rule.enabled, isWaiting: waiting.contains(rule.id),
                               onlyInApps: rule.onlyInApps ?? [], exceptApps: rule.exceptApps ?? [],
                               conflicts: conflicts[id] ?? [], keyNames: keyNames(rule.trigger))
        }
        let macOS = system.map { shortcut -> ShortcutRow in
            let id = ShortcutRow.ID.system(shortcut.id)
            return ShortcutRow(id: id, keys: keys(code: shortcut.code, modifiers: shortcut.modifiers, globe: shortcut.globe),
                               name: title(of: shortcut.id), isOn: shortcut.enabled, isWaiting: false, onlyInApps: [], exceptApps: [],
                               conflicts: conflicts[id] ?? [], keyNames: [KeyCodes.name(for: shortcut.code)])
        }
        // Stable: shortcuts of one name stay in the order of their ids.
        return own + macOS.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The rows the filter lets through whose name, keys or apps have every word of the query. `appName`: what a bundle ID
    /// is called.
    public static func filtered(_ rows: [ShortcutRow], by filter: ShortcutFilter, query: String,
                                appName: (String) -> String) -> [ShortcutRow] {
        let words = query.split(whereSeparator: \.isWhitespace).map { folded(String($0)) }
        return rows.filter { row in
            guard filter.includes(row) else { return false }
            guard !words.isEmpty else { return true }
            let text = folded(([row.name, row.keys] + row.keyNames + (row.onlyInApps + row.exceptApps).map(appName))
                .joined(separator: "\n"))
            return words.allSatisfy { text.contains($0) }
        }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Loc.locale)
    }

    public static func title(of systemID: Int) -> String {
        SystemShortcutMap.name(of: systemID)
            ?? Loc.string("Another macOS shortcut", comment: "In the list of the Shortcuts window: a keyboard shortcut of macOS whose meaning Dexterity does not know.")
    }

    static func isKeyboard(_ trigger: Trigger) -> Bool {
        switch trigger {
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText: return true
        default: return false
        }
    }

    /// On, and able to run at all: its parts fit, its keys can be used and its conditions can hold.
    private static func canRun(_ rule: Rule) -> Bool {
        rule.enabled && rule.isWellFormed && rule.trigger.hasUsableKeys
            && AppScope(rule: rule).overlaps(AppScope(only: nil, except: nil))
    }

    /// The one combination a shortcut, or the leader of a sequence, is made of.
    private static func combination(_ trigger: Trigger) -> (UInt16, ModifierKeys)? {
        if case .keyboardShortcut(let combo) = trigger {
            return KeyCodes.code(for: combo.key).map { ($0, ModifierKeys(combo.modifiers)) }
        }
        return trigger.sequenceParts.map { ($0.leader.code, $0.leader.modifiers) }
    }

    private static func keyNames(_ trigger: Trigger) -> [String] {
        switch trigger {
        case .keyboardShortcut(let combo): return [combo.key]
        case .keyDoublePress(let key): return [key]
        case .keyChord(let keys): return keys
        case .keySequence(let leader, let keys): return [leader.key] + keys
        default: return []
        }
    }

    private static func sameKeys(_ other: Rule) -> String {
        Loc.format("The rule “%@” uses the same keys.", visible(other.name), comment: "Conflict in the list of the Shortcuts window. %@ is the name of another of the user's rules with the same keys. Use the quotation marks of your language.")
    }

    private static func sameTrigger(_ other: Rule) -> String {
        guard other.trigger.typedParts != nil else { return sameKeys(other) }
        return Loc.format("The rule “%@” has the same abbreviation.", visible(other.name), comment: "Conflict in the list of the Shortcuts window, for a rule that runs when an abbreviation is typed. %@ is the name of another rule with the same abbreviation. Use the quotation marks of your language.")
    }

    /// Names and keys come from the rules file: nothing invisible in them is obeyed (ADR-0034).
    private static func visible(_ text: String) -> String {
        VisibleText.make(text).text
    }
}
