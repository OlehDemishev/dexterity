import Foundation

/// Leader sequences (#107, ADR-0052 part 2): a leader key, then one to four keys, run a rule. The leader swallows itself and starts a
/// mode that lives in the `KeyArbiter` (not in a recognizer's wait, so the 1 s cap of ADR-0048 is untouched): while it is on the keys
/// that follow are not typed, they are matched against the sequences of the rules that can run in the app in front. Nothing here
/// knows what the user types: only the keys of rules are looked at, and only while the mode is on.

/// The key that begins a sequence: a key and exactly these modifiers (Hyper is all four).
public struct SequenceLeader: Hashable, Sendable {
    public var code: UInt16
    public var modifiers: ModifierKeys

    public init(code: UInt16, modifiers: ModifierKeys) {
        self.code = code
        self.modifiers = modifiers
    }
}

/// One sequence of one rule, as the arbiter matches it. `trigger` is the rule's canonical trigger.
public struct SequenceEntry: Hashable, Sendable {
    public var leader: SequenceLeader
    public var keys: [UInt16]
    public var trigger: Trigger

    public init(leader: SequenceLeader, keys: [UInt16], trigger: Trigger) {
        self.leader = leader
        self.keys = keys
        self.trigger = trigger
    }
}

/// The sequences the key engine is armed with and the time each key has.
public struct SequenceSet: Equatable, Sendable {
    public static let none = SequenceSet(entries: [], timeout: SequenceLimits.defaultTimeout)

    public var entries: [SequenceEntry]
    /// Seconds each key has, counted from the leader and from every key after it.
    public var timeout: TimeInterval

    public init(entries: [SequenceEntry], timeout: TimeInterval) {
        self.entries = entries
        self.timeout = SequenceLimits.clamped(timeout)
    }

    /// Names the armed set: numbers only, never a key name; changes with every sequence and with the time.
    public var ids: [String] {
        guard !entries.isEmpty else { return [] }
        let list = entries.map { entry in
            "sequence-\(entry.leader.code)-\(entry.leader.modifiers.rawValue)-" + entry.keys.map(String.init).joined(separator: "_")
        }
        return list + ["sequence-timeout-\(Int((timeout * 1000).rounded()))"]
    }
}

public enum SequenceLimits {
    public static let timeoutRange: ClosedRange<Double> = 0.5...5.0
    public static let defaultTimeout = 2.0
    public static let maxKeys = 4
    /// How many rows the hint shows; the others are counted.
    public static let hintRows = 10

    public static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(max(value, timeoutRange.lowerBound), timeoutRange.upperBound) : defaultTimeout
    }
}

/// What can follow now: the keys of the sequences that can still run, and what each leads to. Never a key that is not in a rule.
public struct SequenceStep: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public var code: UInt16
        /// The rule's trigger when this key completes a sequence (it runs at once).
        public var trigger: Trigger?
        /// How many rules are still below this key when it does not complete one.
        public var below: Int
    }

    public var leader: SequenceLeader
    /// The keys typed after the leader so far.
    public var typed: [UInt16]
    public var options: [Option]
}

/// The two ways the arbiter's mode is told to the app: what the hint panel shows. Rule names only (ADR-0015): a key that matches
/// nothing is never shown, and ends the mode with a short neutral notice.
public enum SequenceHintContent: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        /// The key as a menu shows it (a letter, ⎋, Space).
        public var key: String
        /// The name of the rule this key runs, or nil when more keys follow.
        public var name: String?
        /// How many rules are below the key (when `name` is nil).
        public var count: Int

        public init(key: String, name: String?, count: Int) {
            self.key = key
            self.name = name
            self.count = count
        }
    }

    case closed
    case open(leader: String, typed: [String], rows: [Row], more: Int)
    /// A key that matched nothing ended the mode. The panel says so for a moment and closes itself.
    case noMatch

    public var isOpen: Bool { self != .closed }

    /// What VoiceOver reads when the panel opens or changes.
    public var accessibilityLabel: String {
        switch self {
        case .closed: return ""
        case .noMatch: return Self.noMatchText
        case .open(let leader, let typed, let rows, let more):
            let head = ([leader] + typed).joined(separator: " ")
            let list = rows.map { row -> String in
                if let name = row.name { return Loc.format("%1$@: %2$@", row.key, name, comment: "Read by VoiceOver in the leader hint: a key, then the name of the rule it runs. %1$@ is the key, %2$@ the rule's name.") }
                return Loc.format("%1$@: more keys follow (%2$lld)", row.key, row.count, comment: "Read by VoiceOver in the leader hint: a key that leads to more keys. %1$@ is the key, %2$lld how many rules are below it.")
            }.joined(separator: ", ")
            let tail = more > 0 ? " " + Loc.format("Not shown: %lld.", more, comment: "Read by VoiceOver at the end of the leader hint's list when it was cut off. %lld is how many keys are not listed.") : ""
            return Loc.format("Leader sequence %1$@. %2$@%3$@", head, list, tail, comment: "Read by VoiceOver when the leader hint opens or changes. %1$@ is the keys typed so far (the leader first), %2$@ the keys that can follow with what each does, %3$@ is empty or says how many more there are.")
        }
    }

    public static var noMatchText: String {
        Loc.string("No sequence for that key", comment: "Shown for a moment in the leader hint when the key that was pressed matches none of the sequences, so the leader mode ended and nothing was typed. Never names the key.")
    }
}

/// What the app gets: the content and a number that only grows, so an old "open" can never arrive after a "close".
public struct SequenceHintState: Equatable, Sendable {
    public var generation: UInt64
    public var content: SequenceHintContent

    public init(generation: UInt64, content: SequenceHintContent) {
        self.generation = generation
        self.content = content
    }
}

extension SequenceHintContent {
    /// The content for a step: the leader and the keys typed as a menu shows them, one row for each key that can follow, the rows
    /// cut at `SequenceLimits.hintRows` with the rest counted. `name`: the rule's name for a trigger, nil when no rule would run it.
    public static func make(step: SequenceStep, name: (Trigger) -> String?) -> SequenceHintContent {
        func shown(_ code: UInt16) -> String { KeyCodes.displayName(for: KeyCodes.name(for: code)) }
        let leader = step.leader.modifiers.symbols + shown(step.leader.code)
        // A key whose rule would not run any more, with nothing below it, has no row.
        let rows = step.options.sorted { shown($0.code) < shown($1.code) }.compactMap { option -> Row? in
            let ruleName = option.trigger.flatMap(name)
            return ruleName == nil && option.below == 0 ? nil : Row(key: shown(option.code), name: ruleName, count: option.below)
        }
        if rows.isEmpty { return .closed }
        return .open(leader: leader, typed: step.typed.map(shown), rows: Array(rows.prefix(SequenceLimits.hintRows)),
                     more: max(0, rows.count - SequenceLimits.hintRows))
    }
}

// MARK: - The trigger

extension Trigger {
    /// A leader sequence in canonical spelling.
    public static func sequence(leader: KeyCombo, keys: [String]) -> Trigger {
        Trigger.keySequence(leader: leader, keys: keys).canonical
    }

    /// Hyper + Space, then L: what the editor starts from (Hyper, ⌃⌥⇧⌘, is the ready-made leader). Not Hyper + W: macOS may take some
    /// ⌃⌥⇧⌘ letter combinations for its own use (W is suspected, not verified, #130), and Space is no letter. W stays a normal choice.
    public static var defaultSequence: Trigger {
        .sequence(leader: KeyCombo(key: "space", modifiers: KeyModifier.allCases), keys: ["l"])
    }

    public var isKeySequence: Bool {
        if case .keySequence = self { return true }
        return false
    }

    /// The keys that can follow a leader: no modifier, no Caps Lock, no Fn, and not Escape (it leaves the mode).
    static func isSequenceKey(_ name: String) -> UInt16? {
        guard PressedKey.modifier(named: name) == nil, let code = KeyCodes.code(for: name), PressedKey.usableCode(code),
              code != KeyCodes.escapeCode else { return nil }
        return code
    }

    /// The leader and the key codes of a sequence that can be used, else nil: a leader key that is no modifier, Caps Lock or Fn (a
    /// plain Escape cannot be a leader: it leaves the mode), one to four keys that can follow it.
    public var sequenceParts: (leader: SequenceLeader, keys: [UInt16])? {
        guard case .keySequence(let leader, let keys) = self, (1...SequenceLimits.maxKeys).contains(keys.count),
              PressedKey.modifier(named: leader.key) == nil, let code = KeyCodes.code(for: leader.key), PressedKey.usableCode(code) else { return nil }
        let modifiers = ModifierKeys(leader.modifiers)
        if modifiers.isEmpty, code == KeyCodes.escapeCode { return nil }
        let codes = keys.compactMap(Self.isSequenceKey)
        guard codes.count == keys.count else { return nil }
        return (SequenceLeader(code: code, modifiers: modifiers), codes)
    }

    /// Why a leader sequence cannot be used, for the editor: nil if it can (or this is no sequence).
    public var sequenceUnusable: SequenceUnusable? {
        guard case .keySequence(let leader, let keys) = self, sequenceParts == nil else { return nil }
        if keys.isEmpty { return .noKeys }
        if keys.count > SequenceLimits.maxKeys { return .tooManyKeys }
        let escape = KeyCodes.name(for: KeyCodes.escapeCode)
        func isEscape(_ name: String) -> Bool { KeyCodes.code(for: name).map { KeyCodes.name(for: $0) == escape } ?? false }
        if isEscape(leader.key), ModifierKeys(leader.modifiers).isEmpty { return .escapeLeader }
        if keys.contains(where: isEscape) { return .escapeKey }
        return .otherKeys
    }

    var sequenceCanonical: Trigger? {
        guard case .keySequence(let leader, let keys) = self else { return nil }
        func name(_ text: String) -> String { KeyCodes.code(for: text).map { KeyCodes.name(for: $0) } ?? text.lowercased() }
        return .keySequence(leader: KeyCombo(key: name(leader.key), modifiers: leader.modifiers), keys: keys.map(name))
    }

    /// "⌃⌥⇧⌘W, then L R": whole text, the keys as a menu shows them (never glued words).
    var sequenceTitle: String {
        guard case .keySequence(let leader, let keys) = canonical, sequenceParts != nil else {
            return Loc.string("Key sequence", comment: "Trigger: a leader key followed by other keys, in a way that no rule can use (a hand-edited file). A noun phrase.")
        }
        return Loc.format("Sequence: %1$@, then %2$@", leader.title, keys.map { KeyCodes.displayName(for: $0) }.joined(separator: " "), comment: "Trigger: a leader key, then one to four more keys, one after the other (a leader sequence). %1$@ is the leader key with its modifier symbols (⌃⌥⇧⌘W), %2$@ the keys that follow, separated by spaces (L R), which are not translated. A noun phrase: it also stands first in the rule sentence.")
    }

    /// Whether the leader of a sequence is a key that types something: a letter, a digit, a symbol, with no modifier but Shift or Option
    /// (it types a capital or another character). That leader could never be typed again where the rule runs.
    public var sequenceLeaderTypes: Bool {
        guard let (leader, _) = sequenceParts else { return false }
        if !leader.modifiers.isDisjoint(with: [.ctrl, .cmd]) { return false }
        return !Self.nonTypingCodes.contains(leader.code)
    }

    /// Keys that type nothing by themselves: the function keys (also F13 to F20), the arrows and the navigation keys.
    static let nonTypingCodes: Set<UInt16> = {
        var codes: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121, 117]
        for number in 1...20 { if let code = KeyCodes.code(for: "f\(number)") { codes.insert(code) } }
        return codes
    }()

    /// The leader as the rule editor pickers offer it: a function key from F13 to F20 types nothing and is the usual plain leader.
    public static let sequenceLeaderChoices: [String] = {
        var keys = (13...20).compactMap { KeyCodes.code(for: "f\($0)").map { KeyCodes.name(for: $0) } }
        keys += KeyPressSettings.tapHoldKeys.filter { $0 != "escape" }
        return keys
    }()

    /// The keys that can follow the leader, as the pickers offer them (never a modifier, never Escape).
    public static let sequenceKeyChoices: [String] = KeyPressSettings.tapHoldKeys.filter { $0 != "escape" }

    public static func sequenceLeaderChoices(including current: String) -> [String] {
        sequenceLeaderChoices.contains(current) || KeyCodes.code(for: current) == nil ? sequenceLeaderChoices : sequenceLeaderChoices + [current]
    }

    public static func sequenceKeyChoices(including current: String) -> [String] {
        sequenceKeyChoices.contains(current) || current.isEmpty ? sequenceKeyChoices : sequenceKeyChoices + [current]
    }

    /// The same sequence with another leader key, modifiers, or one key changed, added or taken away (the editor's pickers). Other
    /// triggers are returned unchanged. The keys are kept between one and `SequenceLimits.maxKeys`.
    public func withSequenceLeader(key: String, modifiers: ModifierKeys) -> Trigger {
        guard case .keySequence(_, let keys) = self else { return self }
        return .sequence(leader: KeyCombo(key: key, modifiers: modifiers.modifiers), keys: keys)
    }

    public func withSequenceKey(at index: Int, _ key: String) -> Trigger {
        guard case .keySequence(let leader, var keys) = canonical, keys.indices.contains(index) else { return self }
        keys[index] = key
        return .sequence(leader: leader, keys: keys)
    }

    public func addingSequenceKey(_ key: String) -> Trigger {
        guard case .keySequence(let leader, var keys) = canonical, keys.count < SequenceLimits.maxKeys else { return self }
        keys.append(key)
        return .sequence(leader: leader, keys: keys)
    }

    public func removingSequenceKey(at index: Int) -> Trigger {
        guard case .keySequence(let leader, var keys) = canonical, keys.count > 1, keys.indices.contains(index) else { return self }
        keys.remove(at: index)
        return .sequence(leader: leader, keys: keys)
    }
}

extension KeyFlags {
    /// The four modifiers a flags value shows (Caps Lock, Fn and the keypad are not modifiers for a sequence).
    var modifierKeys: ModifierKeys {
        var keys = ModifierKeys()
        if contains(.control) { keys.insert(.ctrl) }
        if contains(.option) { keys.insert(.opt) }
        if contains(.shift) { keys.insert(.shift) }
        if contains(.command) { keys.insert(.cmd) }
        return keys
    }
}

// MARK: - Arming

extension KeyPressSettings {
    /// The sequences of the rules, for the key engine, in a fixed order (leader, modifiers, keys): only triggers that can be used, and
    /// not a plain leader that a key of Hyper, Super, tap-hold or a layer already is (`keyHolders`: their key codes; a leader that is
    /// the same key could never start). All of them: nothing needs a limit (only the first key of a leader is looked at per press).
    public func sequenceSet(triggers: Set<Trigger>, keyHolders: Set<UInt16> = []) -> SequenceSet {
        var entries: [SequenceEntry] = []
        var seen = Set<Trigger>()
        for trigger in triggers.map(\.canonical) where seen.insert(trigger).inserted {
            guard let (leader, keys) = trigger.sequenceParts else { continue }
            if leader.modifiers.isEmpty, keyHolders.contains(leader.code) { continue }
            entries.append(SequenceEntry(leader: leader, keys: keys, trigger: trigger))
        }
        func order(_ entry: SequenceEntry) -> [Int] { [Int(entry.leader.code), entry.leader.modifiers.rawValue] + entry.keys.map(Int.init) }
        entries.sort { order($0).lexicographicallyPrecedes(order($1)) }
        return SequenceSet(entries: entries, timeout: sequenceTimeout)
    }
}

/// Why a leader sequence can never run (the editor says which).
public enum SequenceUnusable: Hashable, Sendable {
    case noKeys, tooManyKeys, escapeLeader, escapeKey
    /// A modifier key, Caps Lock, Fn or an unknown key as the leader or one of the keys.
    case otherKeys
}

/// A leader sequence that cannot start, said in Settings → Keyboard (#107): its leader, with no modifier, is a key that Hyper, Super,
/// a tap-hold key or a layer already uses. The key as the file has it (a `KeyCodes` name), never typed text.
public struct SequenceProblem: Hashable, Codable, Sendable {
    public var ruleName: String
    public var key: String

    public init(ruleName: String, key: String) {
        self.ruleName = ruleName
        self.key = key
    }

    public var message: String {
        Loc.format("The leader of the rule “%1$@” never starts: its key, %2$@, is already the key of Hyper, Super, a tap-hold key or a layer.", ruleName, KeyCodes.displayName(for: key), comment: "Settings → Keyboard → Leader sequences: shown when a rule's leader (a key with no modifier) is a key that Hyper, Super, a tap-hold key or a layer already uses. %1$@ is the name of the rule, %2$@ the key (F13, a letter). Use the quotation marks of your language.")
    }
}

extension KeyPressSettings {
    /// The enabled rules whose leader sequence cannot start: a plain leader on a key of `keyHolders`.
    public static func sequenceProblems(rules: [Rule], keyHolders: Set<UInt16>) -> [SequenceProblem] {
        rules.compactMap { rule in
            guard rule.enabled, rule.isWellFormed, let (leader, _) = rule.trigger.sequenceParts,
                  leader.modifiers.isEmpty, keyHolders.contains(leader.code) else { return nil }
            return SequenceProblem(ruleName: rule.name, key: KeyCodes.name(for: leader.code))
        }
    }
}


/// `{"keySequence":{"leader":{"key":"f13"},"keys":["l"]}}`: a leader without `modifiers` and a sequence without `keys` are read as
/// none (hand-written and AI-written files, ADR-0004). Only `Rule` falls back to it, after the exact form failed.
struct LenientKeySequence: Decodable {
    struct Leader: Decodable {
        var key: String
        var modifiers: [KeyModifier]?
    }
    struct Body: Decodable {
        var leader: Leader
        var keys: [String]?
    }
    var keySequence: Body

    /// Only the lenient form that is nothing else: the trigger object has exactly the key `keySequence`, the leader only `key` and
    /// `modifiers`, the sequence only `leader` and `keys`. A typo (`"modifier"`) or another trigger beside it stays unreadable.
    static func isExactlyOne<K: CodingKey>(in container: KeyedDecodingContainer<K>, forKey key: K) -> Bool {
        guard let trigger = try? container.nestedContainer(keyedBy: AnyName.self, forKey: key),
              trigger.allKeys.map(\.stringValue) == ["keySequence"],
              let body = try? trigger.nestedContainer(keyedBy: AnyName.self, forKey: AnyName(stringValue: "keySequence")!),
              Set(body.allKeys.map(\.stringValue)).isSubset(of: ["leader", "keys"]),
              let leader = try? body.nestedContainer(keyedBy: AnyName.self, forKey: AnyName(stringValue: "leader")!),
              Set(leader.allKeys.map(\.stringValue)).isSubset(of: ["key", "modifiers"]) else { return false }
        return true
    }

    var trigger: Trigger {
        .keySequence(leader: KeyCombo(key: keySequence.leader.key, modifiers: keySequence.leader.modifiers ?? []), keys: keySequence.keys ?? [])
    }
}

private struct AnyName: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
