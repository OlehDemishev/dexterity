import Foundation

/// The settings of tap-hold keys and of the timing of double presses and keys together (#106, ADR-0051), as the keyboard module's
/// option `keyPresses` (a JSON object). Lenient: anything that cannot be read is the default (no tap-hold key, default times),
/// and the old text stays in the file until the next save. No option at all means the defaults, so no migration (ADR-0004).
public struct KeyPressSettings: Codable, Hashable, Sendable {
    public static let optionKey = "keyPresses"

    public static let holdTimeRange: ClosedRange<Double> = 0.1...1.0
    public static let defaultHoldTime = 0.2
    public static let chordWindowRange: ClosedRange<Double> = 0.02...0.15
    public static let defaultChordWindow = 0.05
    public static let doublePressWindowRange: ClosedRange<Double> = 0.15...0.6
    public static let defaultDoublePressWindow = 0.3
    public static let maxKeys = 24

    public var tapHold: [TapHoldKey]
    /// How long a tap-hold key held alone waits before it acts as its modifiers (seconds).
    public var holdTime: Double
    public var decision: TapHoldDecision
    /// How close two keys go down to be pressed together (seconds).
    public var chordWindow: Double
    /// How soon the second press of a double press must go down after the first (seconds).
    public var doublePressWindow: Double

    public init(tapHold: [TapHoldKey] = [], holdTime: Double = defaultHoldTime, decision: TapHoldDecision = .onRelease,
                chordWindow: Double = defaultChordWindow, doublePressWindow: Double = defaultDoublePressWindow) {
        self.tapHold = Array(Self.cleaned(tapHold).prefix(Self.maxKeys))
        self.holdTime = Self.clampedHoldTime(holdTime)
        self.decision = decision
        self.chordWindow = Self.clamp(chordWindow, Self.chordWindowRange, Self.defaultChordWindow)
        self.doublePressWindow = Self.clamp(doublePressWindow, Self.doublePressWindowRange, Self.defaultDoublePressWindow)
    }

    static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }

    public static func clampedHoldTime(_ value: Double) -> Double { clamp(value, holdTimeRange, defaultHoldTime) }

    /// A key only once (the first), none with an empty name.
    static func cleaned(_ keys: [TapHoldKey]) -> [TapHoldKey] {
        var seen = Set<String>()
        return keys.filter { !$0.key.isEmpty && seen.insert($0.id).inserted }
    }

    /// The hold time of one key: its own, or the default.
    public func holdTime(of key: TapHoldKey) -> Double { key.holdTime ?? holdTime }

    private enum CodingKeys: String, CodingKey { case tapHold, holdTime, decision, chordWindow, doublePressWindow }

    /// One entry that is read, or nothing: a bad entry never costs the others.
    private struct Slot: Decodable {
        var key: TapHoldKey?
        init(from decoder: Decoder) throws { key = try? TapHoldKey(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let slots = (try? c.decodeIfPresent([Slot].self, forKey: .tapHold)) ?? []
        self.init(tapHold: slots.compactMap(\.key),
                  holdTime: (try? c.decodeIfPresent(Double.self, forKey: .holdTime)) ?? Self.defaultHoldTime,
                  decision: (try? c.decodeIfPresent(TapHoldDecision.self, forKey: .decision)) ?? .onRelease,
                  chordWindow: (try? c.decodeIfPresent(Double.self, forKey: .chordWindow)) ?? Self.defaultChordWindow,
                  doublePressWindow: (try? c.decodeIfPresent(Double.self, forKey: .doublePressWindow)) ?? Self.defaultDoublePressWindow)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(KeyPressSettings.self, from: Data($0.utf8)) }
            ?? KeyPressSettings()
    }

    /// Writes the option. The defaults leave no option, as a file that never had it.
    public func write(into settings: inout ModuleSettings) {
        if self == KeyPressSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    /// The settings as a file would give them back: times in range, keys cleaned.
    public var normalized: KeyPressSettings {
        guard let data = try? JSONEncoder().encode(self), let back = try? JSONDecoder().decode(KeyPressSettings.self, from: data)
        else { return KeyPressSettings() }
        return back
    }

    // MARK: Problems

    /// What is wrong with a tap-hold key. Shown, never fixed silently (#67).
    public struct Problem: Hashable, Codable, Sendable {
        public enum Reason: String, Hashable, Codable, Sendable {
            /// The name is no key Dexterity knows.
            case unknownKey
            /// A modifier key, Caps Lock or Fn: the system knows their state, they have no tap and hold (ADR-0050).
            case notOrdinaryKey
            /// No modifier chosen.
            case noModifiers
            /// One of the user's key remaps changes this key.
            case keyRemapped
            /// Hyper or Super already uses this key.
            case usedByHyperOrSuper
        }

        /// The key as the user wrote it (a `KeyCodes` name, never typed text).
        public var key: String
        public var reason: Reason

        public init(key: String, reason: Reason) {
            self.key = key
            self.reason = reason
        }

        public var message: String {
            let name = KeyCodes.displayName(for: key)
            switch reason {
            case .unknownKey:
                return Loc.format("Tap-hold on “%@” is off: Dexterity does not know this key.", name, comment: "Tap-hold keys: shown when the key chosen is none Dexterity knows. %@ is the key as it was written.")
            case .notOrdinaryKey:
                return Loc.format("Tap-hold on “%@” is off: it is a modifier key.", name, comment: "Tap-hold keys: shown when the key chosen is a modifier key, Caps Lock or Fn, which cannot be tapped and held this way. %@ is the key.")
            case .noModifiers:
                return Loc.format("Tap-hold on “%@” is off: choose at least one modifier for it.", name, comment: "Tap-hold keys: shown when no modifier is chosen for a key. %@ is the key.")
            case .keyRemapped:
                return Loc.format("Tap-hold on “%@” is off: one of your key remaps already changes this key.", name, comment: "Tap-hold keys: shown when a key remap of the user's changes the key. %@ is the key.")
            case .usedByHyperOrSuper:
                return Loc.format("Tap-hold on “%@” is off: Hyper or Super uses this key.", name, comment: "Tap-hold keys: shown when the Hyper key or the Super key is the same key. %@ is the key.")
            }
        }
    }

    /// What is wrong with the tap-hold keys. `remaps`: the user's key remaps that are on; `holders`: the key codes Hyper and Super
    /// use (the ones that are on).
    public func problems(remaps: [KeyRemap], holders: [UInt16]) -> [Problem] {
        var result: [Problem] = []
        for entry in tapHold {
            if PressedKey.modifier(named: entry.key) != nil {
                result.append(Problem(key: entry.key, reason: .notOrdinaryKey))
                continue
            }
            guard let code = KeyCodes.code(for: entry.key) else {
                result.append(Problem(key: entry.key, reason: .unknownKey))
                continue
            }
            if !PressedKey.usableCode(code) || code == HyperKeyChoice.f18Code || KeyCodes.byCode[code] == "capslock" {
                result.append(Problem(key: entry.key, reason: .notOrdinaryKey))
            } else if entry.modifiers.isEmpty {
                result.append(Problem(key: entry.key, reason: .noModifiers))
            } else if let usage = HIDKeyRemap.usage(forKeyName: KeyCodes.name(for: code)), remaps.contains(where: { $0.fromUsage == usage }) {
                result.append(Problem(key: entry.key, reason: .keyRemapped))
            } else if holders.contains(code) {
                result.append(Problem(key: entry.key, reason: .usedByHyperOrSuper))
            }
        }
        return result
    }

    /// What the engine uses: the keys without a problem.
    public func effective(remaps: [KeyRemap], holders: [UInt16]) -> KeyPressSettings {
        let bad = Set(problems(remaps: remaps, holders: holders).map { $0.key.lowercased() })
        var result = self
        result.tapHold = tapHold.filter { !bad.contains($0.key.lowercased()) }
        return result
    }

    // MARK: Arming

    /// The recognizers for the key engine (ADR-0051), in the order of precedence, which is deliberate: **keys together**
    /// (the shortest wait, 0.05 s), then **double presses** (0.3 s), then **tap-hold keys** (the longest, 0.2 s and more), each
    /// group in the order of its key codes, tap-hold in the order of the list. Hyper and Super come before all of them
    /// (`HyperSuperSettings.recognizers()`). A shorter wait first means a longer one never hides a complete match of a shorter
    /// one, and a rule's trigger (a chord, a double press) beats a property of a key (tap-hold) that shares the key.
    /// Only for rules that exist: `triggers` are the triggers of the enabled rules of the index (`RuleIndex.activeTriggers`).
    public func recognizers(triggers: Set<Trigger>) -> [any KeyRecognizer] {
        var list: [any KeyRecognizer] = []
        let chords = triggers.compactMap { trigger -> (UInt16, UInt16, Trigger)? in
            guard case .keyChord = trigger, let (a, b) = trigger.chordCodes else { return nil }
            return (a, b, trigger.canonical)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        for (a, b, trigger) in chords {
            list.append(ChordRecognizer(first: a, second: b, window: chordWindow, trigger: trigger))
        }
        let doubles = triggers.compactMap { trigger -> (UInt16, Trigger)? in
            guard case .keyDoublePress = trigger, case .key(let code)? = trigger.doublePressKey else { return nil }
            return (code, trigger.canonical)
        }.sorted { $0.0 < $1.0 }
        for (code, trigger) in doubles {
            list.append(DoublePressRecognizer(code: code, window: doublePressWindow, trigger: trigger))
        }
        for entry in tapHold {
            guard let code = KeyCodes.code(for: entry.key), !entry.modifiers.isEmpty else { continue }
            list.append(TapHoldRecognizer(code: code, modifiers: entry.modifiers, holdTime: holdTime(of: entry), decision: decision))
        }
        return list
    }

    /// The watchers for the double presses of modifier keys, one per modifier that has a rule.
    public func watchers(triggers: Set<Trigger>) -> [ModifierDoublePressWatcher] {
        let found: [(KeyModifier, Trigger)] = triggers.compactMap { trigger in
            guard case .keyDoublePress = trigger, case .modifier(let modifier)? = trigger.doublePressKey else { return nil }
            return (modifier, trigger.canonical)
        }
        return found.sorted { $0.0 < $1.0 }.map { ModifierDoublePressWatcher(modifier: $0.0, window: doublePressWindow, trigger: $0.1) }
    }
}

/// What the tap-hold section of Settings shows (`CommandResult.keyPresses`).
public struct KeyPressState: Codable, Hashable, Sendable {
    public var settings: KeyPressSettings
    public var problems: [KeyPressSettings.Problem]
    public var moduleRunning: Bool

    public init(settings: KeyPressSettings, problems: [KeyPressSettings.Problem], moduleRunning: Bool) {
        self.settings = settings
        self.problems = problems
        self.moduleRunning = moduleRunning
    }
}

extension HIDKeyRemap {
    /// The usage on the keyboard page (7) of the key a `KeyCodes` name stands for, for the keys a person puts tap-hold on:
    /// letters, digits, Space, Return, Tab, Escape, Delete. nil for a key this does not know (then no remap conflict is found).
    public static func usage(forKeyName name: String) -> UInt32? {
        let lower = name.lowercased()
        if lower.count == 1, let scalar = lower.unicodeScalars.first {
            switch scalar.value {
            case 0x61...0x7A: return 0x04 + scalar.value - 0x61
            case 0x31...0x39: return 0x1E + scalar.value - 0x31
            case 0x30: return 0x27
            default: break
            }
        }
        switch lower {
        case "return": return 0x28
        case "escape": return 0x29
        case "delete": return 0x2A
        case "tab": return 0x2B
        case "space": return 0x2C
        default: return nil
        }
    }
}
