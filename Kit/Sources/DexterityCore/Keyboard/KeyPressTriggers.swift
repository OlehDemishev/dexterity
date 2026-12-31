import Foundation

/// The key a double press is about (#106, ADR-0051): a modifier key (either side of the keyboard) or any other key by its code.
public enum PressedKey: Hashable, Sendable {
    case modifier(KeyModifier)
    case key(UInt16)

    /// The key codes of a modifier key, left and right.
    public static func codes(of modifier: KeyModifier) -> [UInt16] {
        switch modifier {
        case .ctrl: return [59, 62]
        case .opt: return [58, 61]
        case .shift: return [56, 60]
        case .cmd: return [55, 54]
        }
    }

    /// The word a rule file uses for a modifier key: `command`, `shift`, `option`, `control`.
    public static func name(of modifier: KeyModifier) -> String {
        switch modifier {
        case .ctrl: return "control"
        case .opt: return "option"
        case .shift: return "shift"
        case .cmd: return "command"
        }
    }

    /// A rule file's word for a modifier key, however it is spelled (`cmd`, `Command`, `ctrl`, …).
    public static func modifier(named text: String) -> KeyModifier? {
        switch text.lowercased() {
        case "command", "cmd": return .cmd
        case "shift": return .shift
        case "option", "opt", "alt": return .opt
        case "control", "ctrl": return .ctrl
        default: return nil
        }
    }

    /// The key a name stands for, for a double press: a modifier by word, or a key `KeyCodes` knows that is no modifier and
    /// no toggle (Caps Lock has no down and up of its own, ADR-0050). nil: not usable.
    public static func forDoublePress(_ name: String) -> PressedKey? {
        if let modifier = modifier(named: name) { return .modifier(modifier) }
        guard let code = KeyCodes.code(for: name), usableCode(code) else { return nil }
        return .key(code)
    }

    /// Caps Lock and Fn: they send a modifier change, never a key down and up of their own (ADR-0050), so nothing can wait for them.
    static let capsLockCode: UInt16 = 57
    static let fnCode: UInt16 = 63

    /// A key code that is an ordinary key: no modifier, no Caps Lock, no Fn (none of them sends a key down and up).
    static func usableCode(_ code: UInt16) -> Bool {
        KeyFlags.deviceBit(forModifierCode: code) == nil && code != capsLockCode && code != fnCode
    }
}

extension Trigger {
    /// A double press of the key `key` (a modifier by word, else a `KeyCodes` name), in canonical spelling.
    public static func doublePress(_ key: String) -> Trigger {
        Trigger.keyDoublePress(key: key).canonical
    }

    /// Two keys pressed together, in canonical spelling (sorted by key code).
    public static func chord(_ first: String, _ second: String) -> Trigger {
        Trigger.keyChord(keys: [first, second]).canonical
    }

    /// The key of a double press, if this is one that can be used.
    public var doublePressKey: PressedKey? {
        guard case .keyDoublePress(let key) = self else { return nil }
        return PressedKey.forDoublePress(key)
    }

    /// The two key codes of keys pressed together, sorted, if this is one that can be used: exactly two different keys, none a
    /// modifier.
    public var chordCodes: (UInt16, UInt16)? {
        guard case .keyChord(let keys) = self, keys.count == 2,
              let a = KeyCodes.code(for: keys[0]), let b = KeyCodes.code(for: keys[1]),
              a != b, PressedKey.usableCode(a), PressedKey.usableCode(b) else { return nil }
        return (min(a, b), max(a, b))
    }

    /// The key of "a modifier pressed alone", else nil.
    public var modifierTapKey: ModifierTapKey? {
        if case .modifierTap(let key) = self { return key }
        return nil
    }

    /// The same "pressed alone" of another key. Other triggers are returned unchanged.
    public func withModifierTapKey(_ key: ModifierTapKey) -> Trigger {
        guard case .modifierTap = self else { return self }
        return .modifierTap(key: key)
    }

    /// Whether the keys of a double press or keys-together trigger can be used; true for every other trigger. One that cannot
    /// (a hand-edited file) is kept, but never armed and its rule never runs.
    public var hasUsableKeys: Bool {
        switch self {
        case .keyDoublePress: return doublePressKey != nil
        case .keyChord: return chordCodes != nil
        case .keySequence: return sequenceParts != nil
        case .typedText(let text, _, _): return Abbreviation.isValid(text)
        case .systemEvent(let kind, let app): return !kind.needsApp || app?.isEmpty == false
        default: return true
        }
    }

    var keyPressCanonical: Trigger? {
        switch self {
        case .keySequence: return sequenceCanonical
        case .keyDoublePress(let key):
            switch PressedKey.forDoublePress(key) {
            case .modifier(let modifier)?: return .keyDoublePress(key: PressedKey.name(of: modifier))
            case .key(let code)?: return .keyDoublePress(key: KeyCodes.name(for: code))
            case nil: return .keyDoublePress(key: key.lowercased())
            }
        case .keyChord(let keys):
            if let (a, b) = chordCodes { return .keyChord(keys: [KeyCodes.name(for: a), KeyCodes.name(for: b)]) }
            return .keyChord(keys: keys.map { $0.lowercased() })
        default:
            return nil
        }
    }

    /// "Double press of ⎋", "J and K pressed together": whole texts, never glued words.
    var keyPressTitle: String {
        switch self {
        case .keyDoublePress(let key):
            switch PressedKey.forDoublePress(key) {
            case .modifier(let modifier)?:
                switch modifier {
                case .cmd: return Loc.string("Double press of the Command key", comment: "Trigger: the Command key (either one) pressed twice in a row. A noun phrase: it also stands first in the rule sentence. Use the macOS name of the key.")
                case .shift: return Loc.string("Double press of the Shift key", comment: "Trigger: the Shift key (either one) pressed twice in a row. A noun phrase: it also stands first in the rule sentence. Use the macOS name of the key.")
                case .opt: return Loc.string("Double press of the Option key", comment: "Trigger: the Option key (either one) pressed twice in a row. A noun phrase: it also stands first in the rule sentence. Use the macOS name of the key.")
                case .ctrl: return Loc.string("Double press of the Control key", comment: "Trigger: the Control key (either one) pressed twice in a row. A noun phrase: it also stands first in the rule sentence. Use the macOS name of the key.")
                }
            case .key(let code)?:
                return Loc.format("Double press of %@", KeyCodes.displayName(for: KeyCodes.name(for: code)), comment: "Trigger: a key pressed twice in a row. %@ is the key as a menu shows it (a letter, ⎋, Space). A noun phrase: it also stands first in the rule sentence.")
            case nil:
                return Loc.string("Double press of a key", comment: "Trigger: a key pressed twice in a row, in a way that no rule can use (a hand-edited file). A noun phrase.")
            }
        case .keySequence:
            return sequenceTitle
        case .keyChord:
            guard let (a, b) = chordCodes else {
                return Loc.string("Keys pressed together", comment: "Trigger: two keys pressed together, in a way that no rule can use (a hand-edited file). A noun phrase.")
            }
            return Loc.format("%1$@ and %2$@ pressed together", KeyCodes.displayName(for: KeyCodes.name(for: a)), KeyCodes.displayName(for: KeyCodes.name(for: b)), comment: "Trigger: two keys pressed at the same time. %1$@ and %2$@ are the keys as a menu shows them (letters, ⎋, Space). A noun phrase: it also stands first in the rule sentence.")
        default:
            return ""
        }
    }
}

extension Trigger {
    /// A double press of a key, or keys together (#106): the editor's pickers sit beside it.
    public var isKeyPress: Bool {
        switch self {
        case .keyDoublePress, .keyChord, .keySequence, .modifierTap: return true
        default: return false
        }
    }

    /// The keys a double press can be of, for the editor's picker: the four modifier keys, then the keys a person picks for this
    /// (`SuperSettings.tapKeys`), and a valid key the file already has that is none of them.
    public static func doublePressChoices(including current: String) -> [String] {
        let modifiers = KeyModifier.allCases.map { PressedKey.name(of: $0) }
        let keys = SuperSettings.tapKeys.filter { name in KeyCodes.code(for: name).map(PressedKey.usableCode) == true }
        let all = modifiers + keys
        return all.contains(current) || PressedKey.forDoublePress(current) == nil ? all : all + [current]
    }

    /// The keys keys-together can be made of: the keys a person picks, without any modifier.
    public static func chordChoices(including current: String) -> [String] {
        let keys = SuperSettings.tapKeys.filter { name in KeyCodes.code(for: name).map(PressedKey.usableCode) == true }
        return keys.contains(current) || KeyCodes.code(for: current).map(PressedKey.usableCode) != true ? keys : keys + [current]
    }

    /// The same double press of another key. Other triggers are returned unchanged.
    public func withDoublePressKey(_ key: String) -> Trigger {
        guard case .keyDoublePress = self else { return self }
        return .doublePress(key)
    }

    /// The same keys together with one key changed (`index` 0 or 1 of the canonical order shown to the person); the second key
    /// is moved if the first would equal it. Other triggers are returned unchanged.
    public func withChordKey(at index: Int, _ key: String) -> Trigger {
        guard case .keyChord(let keys) = canonical, keys.count == 2, (0...1).contains(index) else { return self }
        var next = keys
        next[index] = key
        // The same key twice is no chord: the other one gives way to the key that was changed away from.
        if KeyCodes.code(for: next[0]) == KeyCodes.code(for: next[1]) { next[1 - index] = keys[index] }
        return .chord(next[0], next[1])
    }
}
