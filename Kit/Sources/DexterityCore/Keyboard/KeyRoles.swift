import Foundation

/// What a key does, as the Keyboard section says it (#149, ADR-0058), and how to change it. Nothing new is stored: a role is read
/// from the remaps and the rules and written back as such. Pure.

public enum KeyRole: Equatable, Sendable {
    case asUsual
    /// The next keyboard layout.
    case language
    /// A remap for every keyboard to this key.
    case otherKey(UInt32)
    /// A rule with anything else.
    case action(Rule)
}

/// Why a key is set up in a way the window does not change (ADR-0058 point 3).
public enum KeyElsewhere: Hashable, Sendable {
    case hyperSuper, tapHold, layer
    case oneKeyboardRemap, severalRemaps, remapAndRule
    case severalRules, otherTrigger, switchedOff, limited, waiting, unreadable
    /// Caps Lock with a language or an action is a remap to F19 and a rule on F19: something else already uses F19.
    case f19Taken
    /// F19 itself while Caps Lock's rule is on it.
    case usedByCapsLock

    public enum Place: Hashable, Sendable { case rules, waiting, unreadable, keyRemaps, settings }

    public var place: Place {
        switch self {
        case .hyperSuper, .tapHold, .layer: return .settings
        case .oneKeyboardRemap, .severalRemaps, .remapAndRule: return .keyRemaps
        case .severalRules, .otherTrigger, .switchedOff, .limited, .f19Taken, .usedByCapsLock: return .rules
        case .waiting: return .waiting
        case .unreadable: return .unreadable
        }
    }

    public var message: String {
        switch self {
        case .hyperSuper: return Loc.string("This key is the Hyper or Super key.", comment: "Keyboard section: why a key cannot be changed here. Hyper and Super are names.")
        case .tapHold: return Loc.string("This key is set up to work differently when it is held.", comment: "Keyboard section: why a key cannot be changed here (a tap-hold key).")
        case .layer: return Loc.string("A layer uses this key.", comment: "Keyboard section: why a key cannot be changed here. A layer: while a key is held, other keys work as different keys.")
        case .oneKeyboardRemap: return Loc.string("This key is changed for one keyboard only.", comment: "Keyboard section: why a key cannot be changed here.")
        case .severalRemaps: return Loc.string("This key is changed in more than one way.", comment: "Keyboard section: why a key cannot be changed here (two remaps of one key).")
        case .remapAndRule: return Loc.string("This key works as another key and also has a rule.", comment: "Keyboard section: why a key cannot be changed here.")
        case .severalRules: return Loc.string("Several rules use this key.", comment: "Keyboard section: why a key cannot be changed here.")
        case .otherTrigger: return Loc.string("A rule for a double press, keys together or a key sequence uses this key.", comment: "Keyboard section: why a key cannot be changed here.")
        case .switchedOff: return Loc.string("A rule for this key is switched off.", comment: "Keyboard section: why a key cannot be changed here.")
        case .limited: return Loc.string("A rule for this key works only in some apps or modes.", comment: "Keyboard section: why a key cannot be changed here.")
        case .waiting: return Loc.string("A rule for this key waits for your approval.", comment: "Keyboard section: why a key cannot be changed here.")
        case .unreadable: return Loc.string("A rule for this key cannot be read by this version of Dexterity.", comment: "Keyboard section: why a key cannot be changed here.")
        case .f19Taken: return Loc.string("Caps Lock needs the F19 key for this, and something else already uses F19.", comment: "Keyboard section: why Caps Lock cannot be changed here. F19 is a key's name.")
        case .usedByCapsLock: return Loc.string("Caps Lock uses this key.", comment: "Keyboard section: why the F19 key cannot be changed here.")
        }
    }
}

public enum KeyReading: Equatable, Sendable {
    case role(KeyRole)
    /// `rule`: the rule to show in the Rules window, if there is one.
    case elsewhere(KeyElsewhere, rule: UUID? = nil, unreadable: UnreadableRuleID? = nil)

    public var isAsUsual: Bool { self == .role(.asUsual) }
}

/// What the role of a key is read from: the engine's lists as they are now.
public struct KeyRoleSources: Equatable, Sendable {
    public var rules: [Rule]
    public var waiting: Set<UUID>
    public var unreadable: [UnreadableRule]
    public var remaps: [KeyRemap]
    public var hyperSuper: HyperSuperSettings
    public var keyPresses: KeyPressSettings
    public var layers: LayerSettings

    public init(rules: [Rule] = [], waiting: Set<UUID> = [], unreadable: [UnreadableRule] = [], remaps: [KeyRemap] = [],
                hyperSuper: HyperSuperSettings = HyperSuperSettings(), keyPresses: KeyPressSettings = KeyPressSettings(),
                layers: LayerSettings = LayerSettings()) {
        self.rules = rules
        self.waiting = waiting
        self.unreadable = unreadable
        self.remaps = remaps
        self.hyperSuper = hyperSuper
        self.keyPresses = keyPresses
        self.layers = layers
    }
}

/// What the user chose for a key.
public enum KeyRoleChoice: Equatable, Sendable {
    case asUsual, language
    case otherKey(UInt32)
    case action([Action])
}

/// One write, sent as the command of the same meaning.
public enum KeyWrite: Equatable, Sendable {
    case upsertRule(Rule, basedOn: String?)
    case deleteRule(UUID)
    case saveRemaps([KeyRemap])
}

public struct KeyWriteStep: Equatable, Sendable {
    public var write: KeyWrite
    /// Takes `write` back when a later step fails (ADR-0058 point 4).
    public var undo: KeyWrite
}

public enum KeyPlanError: Error, Equatable {
    /// The key is set up elsewhere.
    case elsewhere
    /// The change would switch off Hyper, a tap-hold key or a layer.
    case wouldSwitchOff
    /// No key of this kind (Fn, or a key a rule cannot name).
    case notPossible
    /// Caps Lock needs F19 for this and it is taken.
    case f19Taken
    /// Another key cannot be F19: Caps Lock's rule is on it.
    case usedByCapsLock
    /// The list of remaps as it would be saved is one the engine refuses.
    case remaps(KeyRemapProblem)

    public var message: String {
        switch self {
        case .elsewhere: return Loc.string("This key was set up elsewhere in the meantime, so nothing was changed.", comment: "Keyboard section: error after a click.")
        case .wouldSwitchOff: return Loc.string("This would switch off Hyper, a tap-hold key or a layer, so nothing was changed.", comment: "Keyboard section: error after a click. Hyper is a name.")
        case .notPossible: return Loc.string("This key cannot do that.", comment: "Keyboard section: error after a click.")
        case .f19Taken: return KeyElsewhere.f19Taken.message
        case .usedByCapsLock: return KeyElsewhere.usedByCapsLock.message
        case .remaps(.tooMany): return KeyRemapProblem.tooMany.message
        case .remaps(let problem):
            // What this window writes is in order: the fault is in an entry that was there before.
            return Loc.format("Another entry in Key Remaps is wrong: %@", problem.message, comment: "Keyboard section: why a key cannot be changed. The value is what is wrong, a sentence. “Key Remaps” is the name of a list.")
        }
    }
}

public enum KeyRoles {
    private static let capsUsage = HIDKeyRemap.capsLock
    private static let f19Code = HyperKeyChoice.f19Code
    private static let f19Usage = HyperKeyChoice.f19Usage

    // MARK: Reading

    public static func reading(of usage: UInt32, in sources: KeyRoleSources) -> KeyReading {
        guard usage != BoardKey.fnUsage else { return .role(.asUsual) }
        let code = KeyNames.code(of: usage)
        let isCaps = usage == capsUsage
        if holds(sources.hyperSuper, usage: usage, code: code) { return .elsewhere(.hyperSuper) }
        if let code, sources.keyPresses.tapHold.contains(where: { KeyCodes.code(for: $0.key) == code }) {
            return .elsewhere(.tapHold)
        }
        if usedByLayer(sources.layers, usage: usage, code: code) { return .elsewhere(.layer) }

        let mine = sources.remaps.filter { $0.enabled && $0.fromUsage == usage && $0.toUsage != usage }
        if mine.contains(where: { $0.keyboards != .all }) { return .elsewhere(.oneKeyboardRemap) }
        if mine.count > 1 { return .elsewhere(.severalRemaps) }
        let remap = mine.first

        // Caps Lock with a language or an action is a remap to F19 and a rule on F19, shown as one (ADR-0058 point 2).
        let capsOnF19 = isCaps && remap?.toUsage == f19Usage
        // A rule on F19 is Caps Lock's only while Caps Lock is remapped to F19; otherwise it is a real F19 key's (and only the
        // roles that would need F19 are refused, by `plan`).
        let codes: [UInt16] = (capsOnF19 ? [f19Code] : []) + (code.map { [$0] } ?? [])
        if let found = sources.unreadable.first(where: { mentions($0, codes: codes, usage: usage) }) {
            return .elsewhere(.unreadable, unreadable: found.id)
        }
        // F19 held by a setting: what Caps Lock does then is not what a rule on F19 says.
        if capsOnF19, settingsUseF19(sources) {
            return .elsewhere(.f19Taken, rule: sources.rules.first { touches($0.trigger, codes: [f19Code], modifier: nil) }?.id)
        }
        let modifier = KeyNames.modifier(of: usage)
        let rules = sources.rules.filter { touches($0.trigger, codes: codes, modifier: modifier) }

        // An F19 remapped to another key is said as such below, not hidden behind Caps Lock.
        if usage == f19Usage, remap == nil, sources.remaps.contains(where: { $0.enabled && $0.fromUsage == capsUsage && $0.toUsage == f19Usage }),
           let rule = rules.first {
            return .elsewhere(.usedByCapsLock, rule: rule.id)
        }
        if capsOnF19, rules.isEmpty { return .role(.otherKey(f19Usage)) }
        if capsOnF19, sources.remaps.contains(where: { $0.enabled && $0.fromUsage != capsUsage && $0.toUsage == f19Usage }) {
            return .elsewhere(.f19Taken, rule: rules.first?.id)
        }
        if let remap, !capsOnF19 {
            // For Caps Lock only rules that name Caps Lock matter here: F19's rules are another key's.
            let own = isCaps ? rules.filter { !touches($0.trigger, codes: [f19Code], modifier: nil) } : rules
            if let rule = own.first { return .elsewhere(.remapAndRule, rule: rule.id) }
            return .role(.otherKey(remap.toUsage))
        }
        guard let rule = rules.first else { return .role(.asUsual) }
        if rules.count > 1 { return .elsewhere(.severalRules, rule: rule.id) }
        if sources.waiting.contains(rule.id) { return .elsewhere(.waiting, rule: rule.id) }
        if !rule.enabled { return .elsewhere(.switchedOff, rule: rule.id) }
        if !rule.conditions.isEmpty || !(rule.onlyInApps ?? []).isEmpty || !(rule.exceptApps ?? []).isEmpty {
            return .elsewhere(.limited, rule: rule.id)
        }
        switch rule.trigger {
        case .modifierTap where modifier != nil: break
        case .keyboardShortcut where modifier == nil: break
        default: return .elsewhere(.otherTrigger, rule: rule.id)
        }
        // A rule on the Caps Lock key itself is not how this window gives Caps Lock a role.
        if isCaps, !(capsOnF19 && touches(rule.trigger, codes: [f19Code], modifier: nil)) {
            return .elsewhere(capsOnF19 ? .remapAndRule : .otherTrigger, rule: rule.id)
        }
        guard rule.isWellFormed else { return .elsewhere(.otherTrigger, rule: rule.id) }
        if rule.actions == [.switchLayout(target: .next)] { return .role(.language) }
        return .role(.action(rule))
    }

    private static func holds(_ settings: HyperSuperSettings, usage: UInt32, code: UInt16?) -> Bool {
        var keys: [HyperKeyChoice] = []
        if settings.hyper.enabled { keys.append(settings.hyper.key) }
        if settings.super.enabled { keys.append(settings.super.key) }
        return keys.contains { $0.usage == usage || $0.eventCode == code }
    }

    /// F19 as a tap-hold key, a layer's key or a key a layer changes. The Hyper, Super and layer keys that are Caps Lock are sent
    /// as F19 and are not another use of it.
    private static func settingsUseF19(_ sources: KeyRoleSources) -> Bool {
        sources.keyPresses.tapHold.contains { KeyCodes.code(for: $0.key) == f19Code }
            || sources.layers.layers.contains { layer in
                if layer.code == f19Code, LayerSettings.usage(forHolder: layer.key) != capsUsage { return true }
                return layer.remaps.contains { LayerSettings.remapCode(for: $0.from) == f19Code }
            }
    }

    private static func usedByLayer(_ settings: LayerSettings, usage: UInt32, code: UInt16?) -> Bool {
        settings.layers.contains { layer in
            if LayerSettings.usage(forHolder: layer.key) == usage { return true }
            if let code, layer.code == code { return true }
            return layer.remaps.contains { LayerSettings.remapCode(for: $0.from).map { $0 == code } ?? false }
        }
    }

    /// Whether a rule with this trigger uses the key on its own: what a role for the key would change or be changed by.
    /// A shortcut with modifiers is not the key's own rule.
    private static func touches(_ trigger: Trigger, codes: [UInt16], modifier: ModifierTapKey?) -> Bool {
        switch trigger {
        case .modifierTap(let key):
            return key == modifier
        case .keyboardShortcut(let combo):
            return combo.modifiers.isEmpty && KeyCodes.code(for: combo.key).map(codes.contains) == true
        case .keyDoublePress:
            switch trigger.doublePressKey {
            case .key(let code)?: return codes.contains(code)
            case .modifier(let name)?: return name == modifier?.modifier
            case nil: return false
            }
        case .keyChord:
            guard let (a, b) = trigger.chordCodes else { return false }
            return codes.contains(a) || codes.contains(b)
        case .keySequence(let leader, _):
            return leader.modifiers.isEmpty && KeyCodes.code(for: leader.key).map(codes.contains) == true
        default:
            return false
        }
    }

    /// Best effort for a rule this version cannot read: the keys its trigger names, as far as they are understood.
    private static func mentions(_ rule: UnreadableRule, codes: [UInt16], usage: UInt32) -> Bool {
        guard case .object(let root)? = rule.json, case .object(var trigger)? = root["trigger"] else { return false }
        if case .object(let conditional)? = trigger["conditional"], case .object(let inner)? = conditional["trigger"] { trigger = inner }
        var names: [String] = []
        for (kind, value) in trigger {
            guard case .object(let fields) = value else { continue }
            if kind == "modifierTap", case .string(let key)? = fields["key"], let tap = ModifierTapKey(rawValue: key) {
                if tap == KeyNames.modifier(of: usage) { return true }
                continue
            }
            if case .string(let key)? = fields["key"] { names.append(key) }
            if case .array(let keys)? = fields["keys"], kind == "keyChord" {
                for case .string(let key) in keys { names.append(key) }
            }
            for field in ["combo", "leader"] {
                if case .object(let combo)? = fields[field], case .string(let key)? = combo["key"] {
                    if case .array(let modifiers)? = combo["modifiers"], !modifiers.isEmpty { continue }
                    names.append(key)
                }
            }
        }
        return names.contains { name in KeyCodes.code(for: name).map(codes.contains) == true }
    }

    // MARK: Writing

    /// The trigger of a language or action rule for this key.
    public static func trigger(for usage: UInt32) -> Trigger? {
        if let modifier = KeyNames.modifier(of: usage) { return .modifierTap(key: modifier) }
        let code = usage == capsUsage ? f19Code : KeyNames.code(of: usage)
        guard let code else { return nil }
        return .keyboardShortcut(combo: KeyCombo(key: KeyCodes.name(for: code), modifiers: []))
    }

    /// The rule that is the key's own role: the one of a language or an action. nil otherwise.
    public static func rule(of usage: UInt32, in sources: KeyRoleSources) -> Rule? {
        guard case .role(let role) = reading(of: usage, in: sources) else { return nil }
        switch role {
        case .action(let rule): return rule
        case .language:
            let code = usage == capsUsage ? f19Code : KeyNames.code(of: usage)
            return sources.rules.first { touches($0.trigger, codes: code.map { [$0] } ?? [], modifier: KeyNames.modifier(of: usage)) }
        case .asUsual, .otherKey: return nil
        }
    }

    /// Whether going to `choice` removes or replaces a rule the user would miss: ask first. An action rule always; a rule that
    /// switches the language only when it is deleted and has a name of the user's or may be run from outside. Replacing an action
    /// with an action is what Save does, and it asks nothing: the window only saves over the rule its draft was made from.
    public static func asksFirst(for usage: UInt32, to choice: KeyRoleChoice, in sources: KeyRoleSources) -> Bool {
        guard case .role(let role) = reading(of: usage, in: sources), let rule = rule(of: usage, in: sources) else { return false }
        switch choice {
        case .action: return false
        case .asUsual, .otherKey:
            if case .action = role { return true }
            return rule.allowExternalRun || (!rule.name.isEmpty && rule.name != automaticName(of: rule.actions))
        case .language:
            if case .action = role { return true }
            return false
        }
    }

    private static func automaticName(of actions: [Action]) -> String {
        RuleDraft(actions: actions.map { DraftAction(action: $0) }).effectiveName
    }

    /// Caps Lock is remapped to F19 and no rule that can run takes F19: the key does nothing.
    public static func capsLockDoesNothing(in sources: KeyRoleSources) -> Bool {
        guard remapsCapsToF19(sources), !settingsUseF19(sources) else { return false }
        return !sources.rules.contains { rule in
            touches(rule.trigger, codes: [f19Code], modifier: nil) && rule.enabled && !sources.waiting.contains(rule.id) && rule.isWellFormed
        }
    }

    private static func remapsCapsToF19(_ sources: KeyRoleSources) -> Bool {
        let mine = sources.remaps.filter { $0.enabled && $0.fromUsage == capsUsage && $0.toUsage != capsUsage }
        return mine.count == 1 && mine[0].keyboards == .all && mine[0].toUsage == f19Usage
    }

    /// Puts a Caps Lock that does nothing back: only its remap goes, every rule stays. Empty if there is no such remap.
    public static func releaseCapsLock(in sources: KeyRoleSources) -> [KeyWriteStep] {
        guard remapsCapsToF19(sources) else { return [] }
        let remaps = sources.remaps.filter { !($0.enabled && $0.fromUsage == capsUsage && $0.toUsage == f19Usage) }
        return [KeyWriteStep(write: .saveRemaps(remaps), undo: .saveRemaps(sources.remaps))]
    }

    /// How many rules with modifiers or in a key sequence use the key and can no longer be reached once it works as another key.
    /// A modifier has a twin on the other side, so none is counted for it.
    public static func unreachableRules(of usage: UInt32, in sources: KeyRoleSources) -> Int {
        guard KeyNames.modifier(of: usage) == nil, let code = KeyNames.code(of: usage) else { return 0 }
        return sources.rules.filter { rule in
            guard rule.enabled else { return false }
            switch rule.trigger {
            case .keyboardShortcut(let combo):
                return !combo.modifiers.isEmpty && KeyCodes.code(for: combo.key) == code
            case .keySequence:
                guard let (leader, keys) = rule.trigger.sequenceParts else { return false }
                // A plain leader is the key's own rule.
                return (leader.code == code && !leader.modifiers.isEmpty) || keys.contains(code)
            default:
                return false
            }
        }.count
    }

    /// The writes that take a key from its role now to `choice`, in the order to make them: what can be taken back first, a
    /// deletion of a rule last. Empty when nothing changes.
    public static func plan(for usage: UInt32, to choice: KeyRoleChoice, in sources: KeyRoleSources,
                            newID: UUID = UUID()) -> Result<[KeyWriteStep], KeyPlanError> {
        guard usage != BoardKey.fnUsage else { return .failure(.notPossible) }
        guard case .role(let role) = reading(of: usage, in: sources) else { return .failure(.elsewhere) }
        let old: Rule?
        switch role {
        case .action(let rule): old = rule
        case .language:
            let code = usage == capsUsage ? f19Code : KeyNames.code(of: usage)
            old = sources.rules.first { touches($0.trigger, codes: code.map { [$0] } ?? [], modifier: KeyNames.modifier(of: usage)) }
        default: old = nil
        }

        var wanted: [Action]?
        var target: UInt32?
        switch choice {
        case .asUsual: if role == .asUsual { return .success([]) }
        case .language:
            if role == .language { return .success([]) }
            wanted = [.switchLayout(target: .next)]
        case .action(let actions):
            guard !actions.isEmpty else { return .failure(.notPossible) }
            if let old, old.actions == actions { return .success([]) }
            wanted = actions
        case .otherKey(let to):
            if to == usage { return plan(for: usage, to: .asUsual, in: sources, newID: newID) }
            if case .otherKey(to) = role { return .success([]) }
            guard KeyRemap.usageRange.contains(to), KeyRemap.usageRange.contains(usage) else { return .failure(.notPossible) }
            // Nor does another key become F19 while Caps Lock's rule is on it.
            if to == f19Usage, usage != capsUsage, remapsCapsToF19(sources),
               sources.rules.contains(where: { touches($0.trigger, codes: [f19Code], modifier: nil) }) {
                return .failure(.usedByCapsLock)
            }
            target = to
        }
        if wanted != nil, usage == capsUsage {
            // A new remap to F19 must not meet something that already uses F19.
            if old == nil {
                if !reading(of: f19Usage, in: sources).isAsUsual { return .failure(.f19Taken) }
                if sources.rules.contains(where: { touches($0.trigger, codes: [f19Code], modifier: nil) })
                    || sources.remaps.contains(where: { $0.enabled && $0.fromUsage != capsUsage && $0.toUsage == f19Usage }) {
                    return .failure(.f19Taken)
                }
            }
        }

        // The remaps afterwards: the key's own remap for every keyboard goes; a switched-off one stays.
        var remaps = sources.remaps.filter { !($0.enabled && $0.fromUsage == usage && $0.keyboards == .all && $0.toUsage != usage) }
        if let target {
            remaps.append(KeyRemap(fromUsage: usage, toUsage: target))
        } else if wanted != nil, usage == capsUsage {
            remaps.append(KeyRemap(fromUsage: usage, toUsage: f19Usage))
        }
        // A remap that says the same as before is the same remap.
        if let previous = sources.remaps.first(where: { $0.enabled && $0.fromUsage == usage && $0.keyboards == .all }),
           let index = remaps.firstIndex(where: { $0.enabled && $0.fromUsage == usage && $0.toUsage == previous.toUsage }) {
            remaps[index] = previous
        }
        let remapsChange = Set(remaps) != Set(sources.remaps) || remaps.count != sources.remaps.count
        if remapsChange {
            if let problem = KeyRemapList.firstProblem(in: remaps) { return .failure(.remaps(problem)) }
            if switchesOff(sources, remaps: remaps) { return .failure(.wouldSwitchOff) }
        }

        var steps: [KeyWriteStep] = []
        var rule: Rule?
        if let wanted {
            guard let trigger = trigger(for: usage) else { return .failure(.notPossible) }
            var new = old ?? Rule(id: newID, name: "", trigger: trigger, actions: [])
            // A name Dexterity made from the actions follows them; one the user typed stays.
            if old == nil || new.name == RuleDraft(actions: new.actions.map { DraftAction(action: $0) }).effectiveName {
                new.name = RuleDraft(actions: wanted.map { DraftAction(action: $0) }).effectiveName
            }
            // A rule that becomes or stops being the language rule means something else: it may no longer be run from outside,
            // and one that becomes it is not called by what it did before.
            if choice == .language || old?.actions == [.switchLayout(target: .next)] { new.allowExternalRun = false }
            if choice == .language { new.name = automaticName(of: wanted) }
            new.actions = wanted
            rule = new
            let undo: KeyWrite = old.map { .upsertRule($0, basedOn: new.fingerprint.value) } ?? .deleteRule(new.id)
            steps.append(KeyWriteStep(write: .upsertRule(new, basedOn: old?.fingerprint.value), undo: undo))
        }
        if remapsChange {
            steps.append(KeyWriteStep(write: .saveRemaps(remaps), undo: .saveRemaps(sources.remaps)))
        }
        if rule == nil, let old {
            steps.append(KeyWriteStep(write: .deleteRule(old.id), undo: .upsertRule(old, basedOn: nil)))
        }
        return .success(steps)
    }

    /// Whether `remaps` would give Hyper, Super, a tap-hold key or a layer a problem it does not have now.
    static func switchesOff(_ sources: KeyRoleSources, remaps: [KeyRemap]) -> Bool {
        func problems(_ list: [KeyRemap]) -> Set<String> {
            let active = KeyRemapList(remaps: list).active
            var found = Set(sources.hyperSuper.problems(remaps: active).map { "h \($0.role) \($0.reason)" })
            let hyper = sources.hyperSuper.effective(remaps: active)
            var holders: [UInt16] = []
            if hyper.hyper.enabled { holders.append(hyper.hyper.key.eventCode) }
            if hyper.super.enabled { holders.append(hyper.super.key.eventCode) }
            found.formUnion(sources.keyPresses.problems(remaps: active, holders: holders).map { "t \($0.key) \($0.reason)" })
            let tapHold = sources.keyPresses.effective(remaps: active, holders: holders).tapHold.compactMap { KeyCodes.code(for: $0.key) }
            found.formUnion(sources.layers.problems(remaps: active, holders: holders, tapHold: tapHold)
                .map { "l \($0.layerKey) \($0.remapKey ?? "") \($0.reason)" })
            return found
        }
        return !problems(remaps).subtracting(problems(sources.remaps)).isEmpty
    }

    // MARK: The list under the drawing

    /// Every key that is not as usual, in the order of the keyboard: also the ones no drawing shows.
    public static func changedKeys(in sources: KeyRoleSources) -> [(usage: UInt32, reading: KeyReading)] {
        var usages = KeyboardBoard.allUsages
        for remap in sources.remaps where remap.enabled && !usages.contains(remap.fromUsage) { usages.append(remap.fromUsage) }
        return usages.compactMap { usage in
            let reading = reading(of: usage, in: sources)
            // Caps Lock's own rule on F19 is listed once, as Caps Lock.
            if case .elsewhere(.usedByCapsLock, _, _) = reading, remapsCapsToF19(sources) { return nil }
            return reading.isAsUsual ? nil : (usage, reading)
        }
    }
}
