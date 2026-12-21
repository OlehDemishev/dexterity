import Foundation

/// The Hyper key and the Super key (#105, ADR-0048, ADR-0050): a key that, held, acts as a set of modifiers, and pressed
/// alone does something of its own. Both are settings of the keyboard module, not rules. Nothing here knows what the user types:
/// the recognizer sees only its own key and, while it decides, the next key's coming (never which).

/// Which of the two a setting or a problem is about.
public enum HyperSuperRole: String, Codable, Sendable {
    case hyper
    case `super`
}

/// A key that can be Hyper or Super. Only keys that are no modifier: a modifier key's state is known to the system, which would put
/// it on every key typed, whatever Dexterity does. Caps Lock is a toggle with a light and a delay, so it is remapped (hidutil, the
/// same way as every simple remap, #67) to F18, which nothing uses, and Dexterity looks for F18 (ADR-0008).
public enum HyperKeyChoice: String, Codable, CaseIterable, Sendable {
    case capsLock, f13, f16, f17, f20

    /// The key code of the event the key engine sees.
    public var eventCode: UInt16 {
        switch self {
        case .capsLock: return Self.f18Code
        case .f13: return 105
        case .f16: return 106
        case .f17: return 64
        case .f20: return 90
        }
    }

    /// The key on the keyboard page (7) that the keyboard sends, which a user remap may change.
    public var usage: UInt32 {
        switch self {
        case .capsLock: return HIDKeyRemap.capsLock
        case .f13: return 0x68
        case .f16: return 0x6B
        case .f17: return 0x6C
        case .f20: return 0x6F
        }
    }

    /// Caps Lock only: the key it is remapped to, which nothing else uses (F18). It is never a choice itself.
    public var remappedTo: HIDKeyRemap? {
        self == .capsLock ? HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: Self.f18Usage) : nil
    }

    public static let f18Usage: UInt32 = 0x6D
    public static let f18Code: UInt16 = 79

    public var title: String {
        switch self {
        case .capsLock: return Loc.string("Caps Lock", comment: "Hyper and Super keys: the Caps Lock key, as macOS names it.")
        case .f13: return "F13"
        case .f16: return "F16"
        case .f17: return "F17"
        case .f20: return "F20"
        }
    }
}

/// What a Hyper key does when it is pressed and let go alone.
public enum HyperTap: String, Codable, CaseIterable, Sendable {
    case escape, nothing
    /// The key as it is typed (F13 and so on). Not for Caps Lock, which becomes F18: that would only type F18.
    case itself
}

public struct HyperSettings: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var key: HyperKeyChoice
    public var tap: HyperTap
    /// How long a key held alone waits before it acts as the modifiers anyway (seconds), `holdTimeRange`. Config file only.
    public var holdTime: Double

    public static let holdTimeRange: ClosedRange<Double> = 0.1...1.0
    public static let defaultHoldTime = 0.5

    public init(enabled: Bool = false, key: HyperKeyChoice = .capsLock, tap: HyperTap = .escape, holdTime: Double = defaultHoldTime) {
        self.enabled = enabled
        self.key = key
        self.tap = tap
        self.holdTime = Self.clamped(holdTime)
    }

    static func clamped(_ time: Double) -> Double {
        time.isFinite ? min(max(time, holdTimeRange.lowerBound), holdTimeRange.upperBound) : defaultHoldTime
    }

    private enum CodingKeys: String, CodingKey { case enabled, key, tap, holdTime }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        key = (try? c.decodeIfPresent(HyperKeyChoice.self, forKey: .key)) ?? .capsLock
        var tap = (try? c.decodeIfPresent(HyperTap.self, forKey: .tap)) ?? .escape
        if tap == .itself, key == .capsLock { tap = .escape }
        self.tap = tap
        holdTime = Self.clamped((try? c.decodeIfPresent(Double.self, forKey: .holdTime)) ?? Self.defaultHoldTime)
    }
}

public struct SuperSettings: Codable, Hashable, Sendable {
    /// The keys a tap may type in the picker: the ones that are used for this, not the whole keyboard.
    public static let tapKeys: [String] = {
        // Built in steps: one long `+` chain is too slow for the type checker of older compilers (CI).
        var keys: [String] = ["escape", "return", "tab", "space", "delete", "forwarddelete", "left", "right", "up", "down",
                              "home", "end", "pageup", "pagedown"]
        let functionKeys: [String] = (1...12).map { (n: Int) -> String in "f" + String(n) }
        let letters: [String] = "abcdefghijklmnopqrstuvwxyz".map { (c: Character) -> String in String(c) }
        let digits: [String] = (0...9).map { (n: Int) -> String in String(n) }
        keys.append(contentsOf: functionKeys)
        keys.append(contentsOf: letters)
        keys.append(contentsOf: digits)
        return keys
    }()

    /// The picker's keys, and a valid key the file already has that is not among them (else it would show nothing selected).
    public static func tapKeyChoices(including current: String) -> [String] {
        tapKeys.contains(current) || KeyCodes.byName[current] == nil ? tapKeys : tapKeys + [current]
    }

    public var enabled: Bool
    public var key: HyperKeyChoice
    /// The ready combination the key acts as while it is held. At least one.
    public var modifiers: ModifierKeys
    /// Pressed and let go alone: this key (with its modifiers), or nothing.
    public var tap: KeyCombo?
    /// Bundle IDs of the apps where the key stays an ordinary key: no waiting, no modifiers, no tap action.
    public var ordinaryApps: [String]
    public var holdTime: Double

    public static let defaultModifiers: ModifierKeys = [.ctrl, .opt, .cmd]
    public static let maxApps = 64

    public init(enabled: Bool = false, key: HyperKeyChoice = .f13, modifiers: ModifierKeys = defaultModifiers, tap: KeyCombo? = nil,
                ordinaryApps: [String] = [], holdTime: Double = HyperSettings.defaultHoldTime) {
        self.enabled = enabled
        self.key = key
        self.modifiers = modifiers
        self.tap = tap
        self.ordinaryApps = Self.cleaned(ordinaryApps)
        self.holdTime = HyperSettings.clamped(holdTime)
    }

    /// No repeats, no empty names, at most `maxApps`; bundle IDs are compared without regard to case.
    static func cleaned(_ apps: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for app in apps {
            let text = app.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, seen.insert(text.lowercased()).inserted else { continue }
            result.append(text)
        }
        return Array(result.prefix(maxApps))
    }

    public func staysOrdinary(in bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return ordinaryApps.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    private enum CodingKeys: String, CodingKey { case enabled, key, modifiers, tap, ordinaryApps, holdTime }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        key = (try? c.decodeIfPresent(HyperKeyChoice.self, forKey: .key)) ?? .f13
        modifiers = (try? c.decodeIfPresent(ModifierKeys.self, forKey: .modifiers)) ?? Self.defaultModifiers
        tap = try? c.decodeIfPresent(KeyCombo.self, forKey: .tap)
        ordinaryApps = Self.cleaned((try? c.decodeIfPresent([String].self, forKey: .ordinaryApps)) ?? [])
        holdTime = HyperSettings.clamped((try? c.decodeIfPresent(Double.self, forKey: .holdTime)) ?? HyperSettings.defaultHoldTime)
    }
}

/// Why Hyper or Super is off although it is switched on. Shown, never fixed silently (#67).
public struct HyperSuperProblem: Hashable, Codable, Sendable {
    public enum Reason: String, Hashable, Codable, Sendable {
        /// One of the user's key remaps changes this key (or, for Caps Lock, the key it becomes).
        case keyRemapped
        /// Super uses the key Hyper uses.
        case sameKey
        /// Super has no modifier.
        case noModifiers
        /// The tap key of Super names a key Dexterity does not know.
        case unknownTapKey
    }

    public var role: HyperSuperRole
    public var reason: Reason

    public init(role: HyperSuperRole, reason: Reason) {
        self.role = role
        self.reason = reason
    }

    public var message: String {
        switch (role, reason) {
        case (.hyper, .keyRemapped):
            return Loc.string("Hyper is off: one of your key remaps already changes its key.", comment: "Hyper and Super keys: shown when the key chosen for Hyper is changed by a key remap of the user's.")
        case (.super, .keyRemapped):
            return Loc.string("Super is off: one of your key remaps already changes its key.", comment: "Hyper and Super keys: shown when the key chosen for Super is changed by a key remap of the user's.")
        case (_, .sameKey):
            return Loc.string("Super is off: it uses the same key as Hyper.", comment: "Hyper and Super keys: shown when both are given the same key.")
        case (_, .noModifiers):
            return Loc.string("Super is off: choose at least one modifier for it.", comment: "Hyper and Super keys: shown when Super has no modifier chosen.")
        case (_, .unknownTapKey):
            return Loc.string("Super is off: the key it types when tapped is not one Dexterity knows.", comment: "Hyper and Super keys: shown when the tap key of Super names a key that does not exist.")
        }
    }
}

/// Hyper and Super as the keyboard module's options `hyper` and `super` (a JSON object each). Lenient: anything that cannot be
/// read is the default (off), and the old text stays in the file until the next save. Format unchanged for older files: no options
/// at all means both are off, so no migration (ADR-0004).
public struct HyperSuperSettings: Codable, Hashable, Sendable {
    public static let hyperOption = "hyper"
    public static let superOption = "super"

    public var hyper: HyperSettings
    public var `super`: SuperSettings

    public init(hyper: HyperSettings = HyperSettings(), super: SuperSettings = SuperSettings()) {
        self.hyper = hyper
        self.super = `super`
    }

    public init(settings: ModuleSettings) {
        func read<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            settings.options[key].flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
        }
        self.init(hyper: read(HyperSettings.self, Self.hyperOption) ?? HyperSettings(),
                  super: read(SuperSettings.self, Self.superOption) ?? SuperSettings())
    }

    /// Writes both options. Switched off and unchanged from the defaults leaves no option, as a file that never had them.
    public func write(into settings: inout ModuleSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func put<T: Encodable & Equatable>(_ value: T, default fallback: T, key: String) {
            if value == fallback {
                settings.options[key] = nil
            } else if let data = try? encoder.encode(value) {
                settings.options[key] = String(decoding: data, as: UTF8.self)
            }
        }
        put(hyper, default: HyperSettings(), key: Self.hyperOption)
        put(self.super, default: SuperSettings(), key: Self.superOption)
    }

    /// The settings as a file would give them back: times in range, app lists cleaned, a tap that makes no sense reset.
    public var normalized: HyperSuperSettings {
        guard let data = try? JSONEncoder().encode(self), let back = try? JSONDecoder().decode(HyperSuperSettings.self, from: data)
        else { return HyperSuperSettings() }
        return back
    }

    /// What is wrong with the ones that are switched on. `remaps`: the user's key remaps that are on (`KeyRemapList.active`).
    public func problems(remaps: [KeyRemap]) -> [HyperSuperProblem] {
        var result: [HyperSuperProblem] = []
        func remapped(_ key: HyperKeyChoice) -> Bool {
            remaps.contains { remap in
                // The key itself changed, or (Caps Lock) the key it becomes taken by another remap.
                remap.fromUsage == key.usage || (key == .capsLock && (remap.toUsage == HyperKeyChoice.f18Usage || remap.fromUsage == HyperKeyChoice.f18Usage))
            }
        }
        if hyper.enabled, remapped(hyper.key) { result.append(HyperSuperProblem(role: .hyper, reason: .keyRemapped)) }
        if self.super.enabled {
            if hyper.enabled, hyper.key == self.super.key {
                result.append(HyperSuperProblem(role: .super, reason: .sameKey))
            } else if remapped(self.super.key) {
                result.append(HyperSuperProblem(role: .super, reason: .keyRemapped))
            }
            if self.super.modifiers.isEmpty { result.append(HyperSuperProblem(role: .super, reason: .noModifiers)) }
            if let tap = self.super.tap, KeyCodes.code(for: tap.key) == nil {
                result.append(HyperSuperProblem(role: .super, reason: .unknownTapKey))
            }
        }
        return result
    }

    /// What the engine uses: the ones that are on and have no problem.
    public func effective(remaps: [KeyRemap]) -> HyperSuperSettings {
        var result = self
        for problem in problems(remaps: remaps) {
            switch problem.role {
            case .hyper: result.hyper.enabled = false
            case .super: result.super.enabled = false
            }
        }
        return result
    }

    /// The hidutil remaps Hyper and Super need (Caps Lock → F18), for the settings that are on.
    public var remaps: [HIDKeyRemap] {
        var list: [HIDKeyRemap] = []
        for (enabled, key) in [(hyper.enabled, hyper.key), (self.super.enabled, self.super.key)] {
            if enabled, let remap = key.remappedTo, !list.contains(remap) { list.append(remap) }
        }
        return list
    }

    /// The recognizers for the key engine, Hyper first. Only the ones that are on; use `effective(remaps:)` first.
    public func recognizers() -> [any KeyRecognizer] {
        var list: [any KeyRecognizer] = []
        if hyper.enabled {
            let tap: HeldModifiersRecognizer.Tap
            switch hyper.tap {
            case .escape: tap = .key(KeyCombo(key: "escape", modifiers: []))
            case .nothing: tap = .nothing
            case .itself: tap = .itself
            }
            list.append(HeldModifiersRecognizer(code: hyper.key.eventCode, modifiers: [.ctrl, .opt, .shift, .cmd], tap: tap,
                                                holdTime: hyper.holdTime))
        }
        if self.super.enabled, !self.super.modifiers.isEmpty {
            list.append(HeldModifiersRecognizer(code: self.super.key.eventCode, modifiers: self.super.modifiers,
                                                tap: self.super.tap.map { .key($0) } ?? .nothing, holdTime: self.super.holdTime))
        }
        return list
    }
}

/// What the Hyper / Super section of Settings shows (`CommandResult.hyperSuper`).
public struct HyperSuperState: Codable, Hashable, Sendable {
    public var settings: HyperSuperSettings
    public var problems: [HyperSuperProblem]
    public var moduleRunning: Bool

    public init(settings: HyperSuperSettings, problems: [HyperSuperProblem], moduleRunning: Bool) {
        self.settings = settings
        self.problems = problems
        self.moduleRunning = moduleRunning
    }
}

/// A key that, held, is a set of modifiers, and pressed alone does something of its own (#105). One recognizer for Hyper (all four
/// modifiers) and for Super (the user's combination).
///
/// - The key goes down: it waits (swallowed) for the next key, at most `holdTime`.
/// - Another key goes down first, or the time runs out: the modifiers go down and stay down until the key comes up
///   (`carriesHeldModifiers`: every key typed meanwhile carries them). A modifier that is already down is left alone.
/// - The key comes up first, with nothing pressed between: the tap, a key of its own (or nothing, or the key itself).
public struct HeldModifiersRecognizer: KeyRecognizer {
    public enum Tap: Equatable, Sendable {
        case nothing
        case itself
        case key(KeyCombo)
    }

    public let code: UInt16
    public let modifiers: ModifierKeys
    public let tap: Tap
    public let holdTime: TimeInterval

    public init(code: UInt16, modifiers: ModifierKeys, tap: Tap, holdTime: TimeInterval = HyperSettings.defaultHoldTime) {
        self.code = code
        self.modifiers = modifiers
        self.tap = tap
        self.holdTime = holdTime
    }

    /// Numbers only, never a key name. Changes with every parameter.
    public var id: String {
        let tapID: String
        switch tap {
        case .nothing: tapID = "n"
        case .itself: tapID = "i"
        case .key(let combo): tapID = "k\(KeyCodes.code(for: combo.key) ?? 0)m\(ModifierKeys(combo.modifiers).rawValue)"
        }
        return "held-modifiers-\(code)-\(modifiers.rawValue)-\(tapID)-\(Int(holdTime * 1000))"
    }

    public var maxWait: TimeInterval { holdTime }

    public func evaluate(_ window: [KeyEvent]) -> KeyVerdict { evaluate(window, held: []) }

    public func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict {
        guard let first = window.first, first.code == code, first.isDown == true, !first.isRepeat else { return .no }
        for (index, event) in window.enumerated().dropFirst() {
            switch event.isDown {
            case true?:
                return .matched(activate(window, upTo: index, deciding: event, held: held))
            case false?:
                if event.code == code {
                    // The key itself: it cannot be anything else now, so it goes on as typed, in its place among the others.
                    if tap == .itself { return .no }
                    return .matched(tapped(upIndex: index, window: window, held: held))
                }
            case nil:
                continue
            }
        }
        return .maybe
    }

    public func timedOut(_ window: [KeyEvent]) -> KeyMatch? { timedOut(window, held: []) }

    public func timedOut(_ window: [KeyEvent], held: KeyFlags) -> KeyMatch? {
        guard let first = window.first, first.code == code, first.isDown == true else { return nil }
        // Everything that came before the time is up and is not a key going down is taken with it, in its order.
        let time = first.time + holdTime
        var taken = 1
        for event in window.dropFirst() {
            guard event.isDown != true, event.time <= time + 1e-9 else { break }
            taken += 1
        }
        return activate(window, upTo: taken, deciding: nil, at: time, held: held)
    }

    static let order: [(key: ModifierKeys, code: UInt16, flag: KeyFlags)] = [
        (.ctrl, 59, .control), (.opt, 58, .option), (.shift, 56, .shift), (.cmd, 55, .command)
    ]

    /// The modifiers the keyboard really shows at `time`: the flags of the last event of the window that is not later than it. What
    /// the first key showed when it went down is stale: a Shift may have been let go, or put down, since.
    static func real(_ window: [KeyEvent], at time: TimeInterval) -> KeyFlags {
        var flags = window.first?.flags ?? []
        for event in window where event.time <= time + 1e-9 { flags = event.flags }
        return flags
    }

    /// The modifiers of `wanted` that are not down yet, put down in order with the flags the keyboard would show. `base`: the
    /// modifiers already down, the user's and other holders'. A modifier that is down is never put down again.
    static func modifierEvents(_ wanted: ModifierKeys, base: KeyFlags, time: TimeInterval) -> (downs: [KeyEvent], ups: [KeyEvent]) {
        var flags = base
        var downs: [KeyEvent] = []
        var codes: [UInt16] = []
        for item in order where wanted.contains(item.key) && !base.contains(item.flag) {
            flags.formUnion(KeyFlags.flags(forModifierCode: item.code) ?? [])
            downs.append(KeyEvent(code: item.code, kind: .flagsChanged, flags: flags, time: time))
            codes.append(item.code)
        }
        var ups: [KeyEvent] = []
        for code in codes.reversed() {
            flags = flags.releasing(modifierCode: code)
            ups.append(KeyEvent(code: code, kind: .flagsChanged, flags: flags, time: time))
        }
        return (downs, ups)
    }

    /// The flags of every modifier this holder stands for.
    var carried: KeyFlags {
        var flags: KeyFlags = []
        for item in Self.order where modifiers.contains(item.key) { flags.formUnion(KeyFlags.flags(forModifierCode: item.code) ?? []) }
        return flags
    }

    /// The modifiers go down after everything that came before the deciding key, in its order (a user's modifier let go meanwhile
    /// is decided first, never after what Dexterity put down). `upTo`: how many waiting events are taken, the first included.
    /// A user's modifier going down that is the deciding event goes on first, as it is, and the rest go down after it.
    func activate(_ window: [KeyEvent], upTo count: Int, deciding: KeyEvent?, at time: TimeInterval? = nil, held: KeyFlags,
                  alsoDown: KeyFlags = []) -> KeyMatch {
        let at = time ?? deciding?.time ?? window[0].time
        let events = Self.modifierEvents(modifiers, base: Self.real(window, at: at).union(held).union(alsoDown), time: at)
        if let deciding, deciding.kind == .flagsChanged, deciding.isDown == true {
            return KeyMatch(consumed: count + 1, output: [deciding] + events.downs, release: events.ups, carries: carried)
        }
        return KeyMatch(consumed: count, output: events.downs, release: events.ups, carries: carried)
    }

    private func tapped(upIndex: Int, window: [KeyEvent], held: KeyFlags) -> KeyMatch {
        let up = window[upIndex]
        let consumed = upIndex + 1
        switch tap {
        case .nothing:
            return KeyMatch(consumed: consumed, output: [])
        case .itself:
            return KeyMatch(consumed: consumed, output: [])  // not reached: `evaluate` says no for it
        case .key(let combo):
            guard let keyCode = KeyCodes.code(for: combo.key) else { return KeyMatch(consumed: consumed, output: []) }
            let time = up.time
            let wanted = ModifierKeys(combo.modifiers)
            // The modifiers as they are when the key is let go: the up's own flags, and what other holders hold.
            let base = up.flags.union(held)
            let events = Self.modifierEvents(wanted, base: base, time: time)
            let pressed = events.downs.last?.flags ?? base
            let output = events.downs
                + [KeyEvent(code: keyCode, kind: .down, flags: pressed, time: time), KeyEvent(code: keyCode, kind: .up, flags: pressed, time: time)]
                + events.ups
            return KeyMatch(consumed: consumed, output: output)
        }
    }
}
