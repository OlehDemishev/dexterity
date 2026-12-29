import Foundation

/// Layers (#107, ADR-0048, ADR-0050, ADR-0051): while a key is held, other keys are turned into keys of their own (H J K L become
/// the arrows, the number row becomes F1 to F12). A property of a key, like Hyper and tap-hold, not a rule: the keyboard module's
/// option `layers` (lenient JSON, none = no layer, no schema change).
///
/// How it works, in one place:
/// - **The layer key** is a recognizer (`LayerRecognizer`), decided like tap-hold's safe default: it waits (swallowed) for another
///   key to be pressed **and let go** while it is held, or for its hold time; then the layer is on. Tapped alone it does its tap
///   action (nothing, the key itself, Escape). Rolling letters stay letters.
/// - **A mapped key** is decided by the arbiter itself, not by a recognizer: while a layer is on, a key down that the layer maps
///   goes out as the mapped key (with its modifiers), its repeats repeat the mapped key, and its up lets the mapped key up, whatever
///   happened to the layer key meanwhile (the fate of a key code is kept until its up). Keys the layer does not map go on as typed.
/// - **Every end** lets go of the mapped keys that are down (one up each, once), as for every key Dexterity holds.

/// A key a layer turns another key into: the key and the modifiers it is pressed with.
public struct LayerKey: Hashable, Sendable {
    public var code: UInt16
    public var modifiers: ModifierKeys
    /// Mouse keys (#114): the key works the pointer instead of becoming a key; `code` means nothing then.
    public var mouse: MouseKeyTarget?

    public init(code: UInt16, modifiers: ModifierKeys = []) {
        self.code = code
        self.modifiers = modifiers
    }

    public init(mouse: MouseKeyTarget) {
        code = .max
        modifiers = []
        self.mouse = mouse
    }
}

/// What a layer key does when it is pressed and let go alone.
public enum LayerTap: String, Codable, CaseIterable, Sendable {
    case nothing
    /// The key as it is typed. Not for Caps Lock (it is F19 to Dexterity, which would only type F19).
    case itself
    case escape
}

/// One remap of a layer: a key becomes another key, with optional modifiers, or works the mouse (`MouseKeyTarget`'s raw value in
/// `to`, no modifiers).
public struct LayerRemap: Codable, Hashable, Sendable, Identifiable {
    /// `KeyCodes` names.
    public var from: String
    public var to: String
    public var modifiers: ModifierKeys

    public var id: String { from.lowercased() }

    public var mouseTarget: MouseKeyTarget? { MouseKeyTarget(rawValue: to.lowercased()) }

    public init(from: String, to: String, modifiers: ModifierKeys = []) {
        self.from = from.lowercased()
        self.to = to.lowercased()
        self.modifiers = modifiers
    }

    private enum CodingKeys: String, CodingKey { case from, to, modifiers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decode(String.self, forKey: .from).lowercased()
        to = try c.decode(String.self, forKey: .to).lowercased()
        modifiers = (try? c.decodeIfPresent(ModifierKeys.self, forKey: .modifiers)) ?? []
    }
}

/// One layer: the key that holds it on, what that key does when tapped, and its remaps.
public struct Layer: Codable, Hashable, Sendable, Identifiable {
    /// A `KeyCodes` name, or `capslock` (Caps Lock, remapped to F19 as for Hyper), `f13`, `f16`, `f17`, `f20`.
    public var key: String
    public var tap: LayerTap
    public var remaps: [LayerRemap]
    /// Also switched on and off by a tap of its key (#114); off: on only while the key is held.
    public var toggles: Bool
    /// How long a switched-on layer stays without a key of it (seconds).
    public var offAfter: Double

    public var id: String { key.lowercased() }

    public static let maxRemaps = 64
    public static let offAfterRange: ClosedRange<Double> = 5...300
    public static let defaultOffAfter = 30.0

    public init(key: String, tap: LayerTap = .itself, remaps: [LayerRemap] = [], toggles: Bool = false,
                offAfter: Double = defaultOffAfter) {
        self.key = key.lowercased()
        // A tap that switches the layer types nothing, whatever the file says (as Caps Lock's "itself" is coerced).
        self.tap = toggles ? .nothing : Self.coerced(tap, key: self.key)
        self.toggles = toggles
        self.offAfter = MouseKeySpeed.clamped(offAfter, Self.offAfterRange, Self.defaultOffAfter)
        self.remaps = Array(LayerSettings.cleaned(remaps).prefix(Self.maxRemaps))
    }

    /// Caps Lock is F19 to the engine: typing "itself" would only type F19, so a tap does Escape there (as Hyper does).
    static func coerced(_ tap: LayerTap, key: String) -> LayerTap {
        tap == .itself && key == "capslock" ? .escape : tap
    }

    private enum CodingKeys: String, CodingKey { case key, tap, remaps, toggles, offAfter }

    private struct Slot: Decodable {
        var remap: LayerRemap?
        init(from decoder: Decoder) throws { remap = try? LayerRemap(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let key = try c.decode(String.self, forKey: .key)
        let tap = (try? c.decodeIfPresent(LayerTap.self, forKey: .tap)) ?? .itself
        let slots = (try? c.decodeIfPresent([Slot].self, forKey: .remaps)) ?? []
        self.init(key: key, tap: tap, remaps: slots.compactMap(\.remap),
                  toggles: (try? c.decodeIfPresent(Bool.self, forKey: .toggles)) ?? false,
                  offAfter: (try? c.decodeIfPresent(Double.self, forKey: .offAfter)) ?? Self.defaultOffAfter)
    }

    /// The key code the engine sees for this layer's key, or nil for a name that is no key a layer can sit on.
    public var code: UInt16? { LayerSettings.holderCode(for: key) }
}

/// The ready-made mouse layers (#114): each is an ordinary layer afterwards.
public enum MouseLayerPreset: CaseIterable, Sendable {
    case ijkl, arrows, numberPad

    private var keys: [(String, MouseKeyTarget)] {
        switch self {
        case .ijkl:
            return [("i", .moveUp), ("j", .moveLeft), ("k", .moveDown), ("l", .moveRight), ("u", .leftClick), ("o", .rightClick),
                    ("h", .scrollUp), ("n", .scrollDown), ("f", .slower)]
        case .arrows:
            return [("up", .moveUp), ("left", .moveLeft), ("down", .moveDown), ("right", .moveRight), ("d", .leftClick),
                    ("f", .rightClick), ("e", .scrollUp), ("c", .scrollDown), ("s", .slower)]
        case .numberPad:
            // The keys of the number pad, by their codes: 8 4 2 6 move, 5 clicks, + is the right button, 9 and 3 scroll, 0 is slower.
            return [("keycode:91", .moveUp), ("keycode:86", .moveLeft), ("keycode:84", .moveDown), ("keycode:88", .moveRight),
                    ("keycode:87", .leftClick), ("keycode:69", .rightClick), ("keycode:92", .scrollUp), ("keycode:85", .scrollDown),
                    ("keycode:82", .slower)]
        }
    }

    public var title: String {
        switch self {
        case .ijkl: return Loc.string("Mouse on I J K L", comment: "Layers: menu item that adds a ready-made layer where the keys I, J, K, L move the pointer.")
        case .arrows: return Loc.string("Mouse on the Arrow Keys", comment: "Layers: menu item that adds a ready-made layer where the arrow keys move the pointer.")
        case .numberPad: return Loc.string("Mouse on the Number Pad", comment: "Layers: menu item that adds a ready-made layer where the keys of the number pad move the pointer.")
        }
    }

    public func layer(key: String) -> Layer {
        Layer(key: key, remaps: keys.map { LayerRemap(from: $0.0, to: $0.1.rawValue) })
    }
}

/// What is wrong with a layer, or with one of its remaps. Shown, never fixed silently (#67).
public struct LayerProblem: Hashable, Codable, Sendable {
    public enum Reason: String, Hashable, Codable, Sendable {
        // The layer's key
        /// The name is no key Dexterity knows.
        case unknownKey
        /// A modifier key or Fn: the system knows their state, nothing can wait for them (ADR-0050).
        case notOrdinaryKey
        /// One of the user's key remaps changes this key.
        case keyRemapped
        /// Hyper or Super uses this key.
        case usedByHyperOrSuper
        /// A tap-hold key is on this key.
        case usedByTapHold
        /// An earlier layer is on the same key.
        case duplicateKey
        /// The layer has no remap that works: it would only make its key wait.
        case noRemaps
        // A remap
        /// The key to map, or the key it becomes, is none Dexterity knows (or a modifier).
        case remapUnknownKey
        /// The key to map is the key of a layer, Hyper, Super or a tap-hold key.
        case remapKeyInUse
        /// One of the user's key remaps changes the key to map.
        case remapKeyRemapped
        /// An earlier remap of this layer is for the same key.
        case remapDuplicate
        /// A remap that works the mouse has modifiers (only a file can give it some).
        case mouseModifiers
    }

    /// The layer's key as the user wrote it.
    public var layerKey: String
    /// The key of the remap this is about (its `from`), nil for a problem of the layer's key.
    public var remapKey: String?
    public var reason: Reason

    public init(layerKey: String, remapKey: String? = nil, reason: Reason) {
        self.layerKey = layerKey
        self.remapKey = remapKey
        self.reason = reason
    }

    public var message: String {
        let layer = LayerSettings.displayName(for: layerKey)
        let remap = remapKey.map { LayerSettings.displayName(for: $0) } ?? ""
        switch reason {
        case .unknownKey:
            return Loc.format("The layer on “%@” is off: Dexterity does not know this key.", layer, comment: "Layers: shown when the key chosen for a layer is none Dexterity knows. %@ is the key as it was written.")
        case .notOrdinaryKey:
            return Loc.format("The layer on “%@” is off: it is a modifier key.", layer, comment: "Layers: shown when the key chosen for a layer is a modifier key or Fn, which cannot hold a layer. %@ is the key.")
        case .keyRemapped:
            return Loc.format("The layer on “%@” is off: one of your key remaps already changes this key.", layer, comment: "Layers: shown when a key remap of the user's changes the key of the layer. %@ is the key.")
        case .usedByHyperOrSuper:
            return Loc.format("The layer on “%@” is off: Hyper or Super uses this key.", layer, comment: "Layers: shown when the Hyper key or the Super key is the same key as the layer's. %@ is the key.")
        case .usedByTapHold:
            return Loc.format("The layer on “%@” is off: a tap-hold key is on this key.", layer, comment: "Layers: shown when a tap-hold key is the same key as the layer's. %@ is the key.")
        case .duplicateKey:
            return Loc.format("The layer on “%@” is off: another layer is already on this key.", layer, comment: "Layers: shown when two layers are on the same key. Only the first is used. %@ is the key.")
        case .noRemaps:
            return Loc.format("The layer on “%@” is off: it has no remap that works.", layer, comment: "Layers: shown when a layer has no remap that can be used. %@ is the key.")
        case .remapUnknownKey:
            return Loc.format("In the layer on “%1$@”, the remap of “%2$@” is off: Dexterity does not know one of its keys.", layer, remap, comment: "Layers: shown when a remap of a layer names a key Dexterity does not know. %1$@ is the layer's key, %2$@ the key that is remapped.")
        case .remapKeyInUse:
            return Loc.format("In the layer on “%1$@”, the remap of “%2$@” is off: Hyper, Super, a tap-hold key or a layer already uses this key.", layer, remap, comment: "Layers: shown when the key a remap turns into another is the key of Hyper, Super, a tap-hold key or a layer. %1$@ is the layer's key, %2$@ the key that is remapped.")
        case .remapKeyRemapped:
            return Loc.format("In the layer on “%1$@”, the remap of “%2$@” is off: one of your key remaps already changes this key.", layer, remap, comment: "Layers: shown when a key remap of the user's changes the key a layer remaps. %1$@ is the layer's key, %2$@ the key that is remapped.")
        case .mouseModifiers:
            return Loc.format("In the layer on “%1$@”, the remap of “%2$@” is off: a mouse action takes no modifier keys.", layer, remap, comment: "Layers: shown when the settings file gives modifier keys (Command, Shift) to a remap that works the mouse. %1$@ is the layer's key, %2$@ the key that is remapped.")
        case .remapDuplicate:
            return Loc.format("In the layer on “%1$@”, the remap of “%2$@” is off: another remap is already for this key.", layer, remap, comment: "Layers: shown when two remaps of a layer are for the same key. Only the first is used. %1$@ is the layer's key, %2$@ the key that is remapped.")
        }
    }
}

/// The settings of the layers (the keyboard module's option `layers`). Lenient: anything that cannot be read is the default (no
/// layer), and the old text stays in the file until the next save. No option at all means none, so no migration (ADR-0004).
public struct LayerSettings: Codable, Hashable, Sendable {
    public static let optionKey = "layers"
    public static let maxLayers = 8
    public static let holdTimeRange: ClosedRange<Double> = 0.1...1.0
    public static let defaultHoldTime = 0.2

    public var layers: [Layer]
    /// How long a layer key held alone waits before the layer is on anyway (seconds).
    public var holdTime: Double
    /// When a held layer key turns the layer on before its time is up: another key pressed and let go (safe), or pressed.
    public var decision: TapHoldDecision
    /// Mouse keys (#114): the pointer's top speed (points a second) and the time to reach it, once for all layers.
    public var pointerSpeed: Double
    public var pointerRamp: Double

    public var mouseSpeed: MouseKeySpeed { MouseKeySpeed(top: pointerSpeed, ramp: pointerRamp) }
    /// Whether a remap of any layer works the mouse.
    public var usesMouse: Bool { layers.contains { $0.remaps.contains { $0.mouseTarget != nil } } }

    public init(layers: [Layer] = [], holdTime: Double = defaultHoldTime, decision: TapHoldDecision = .onRelease,
                pointerSpeed: Double = MouseKeySpeed.defaultTop, pointerRamp: Double = MouseKeySpeed.defaultRamp) {
        self.pointerSpeed = MouseKeySpeed(top: pointerSpeed).top
        self.pointerRamp = MouseKeySpeed(ramp: pointerRamp).ramp
        var seen = Set<String>()
        self.layers = Array(layers.filter { !$0.key.isEmpty && seen.insert($0.id).inserted }.prefix(Self.maxLayers))
        self.holdTime = Self.clampedHoldTime(holdTime)
        self.decision = decision
    }

    public static func clampedHoldTime(_ value: Double) -> Double {
        value.isFinite ? min(max(value, holdTimeRange.lowerBound), holdTimeRange.upperBound) : defaultHoldTime
    }

    /// A key only once (the first), none with an empty name.
    static func cleaned(_ remaps: [LayerRemap]) -> [LayerRemap] {
        var seen = Set<String>()
        return remaps.filter { !$0.from.isEmpty && !$0.to.isEmpty && seen.insert($0.id).inserted }
    }

    private enum CodingKeys: String, CodingKey { case layers, holdTime, decision, pointerSpeed, pointerRamp }

    private struct Slot: Decodable {
        var layer: Layer?
        init(from decoder: Decoder) throws { layer = try? Layer(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let slots = (try? c.decodeIfPresent([Slot].self, forKey: .layers)) ?? []
        self.init(layers: slots.compactMap(\.layer),
                  holdTime: (try? c.decodeIfPresent(Double.self, forKey: .holdTime)) ?? Self.defaultHoldTime,
                  decision: (try? c.decodeIfPresent(TapHoldDecision.self, forKey: .decision)) ?? .onRelease,
                  pointerSpeed: (try? c.decodeIfPresent(Double.self, forKey: .pointerSpeed)) ?? MouseKeySpeed.defaultTop,
                  pointerRamp: (try? c.decodeIfPresent(Double.self, forKey: .pointerRamp)) ?? MouseKeySpeed.defaultRamp)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(LayerSettings.self, from: Data($0.utf8)) }
            ?? LayerSettings()
    }

    /// Writes the option. The defaults leave no option, as a file that never had it.
    public func write(into settings: inout ModuleSettings) {
        if self == LayerSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    /// The settings as a file would give them back: times in range, keys cleaned.
    public var normalized: LayerSettings {
        guard let data = try? JSONEncoder().encode(self), let back = try? JSONDecoder().decode(LayerSettings.self, from: data)
        else { return LayerSettings() }
        return back
    }

    // MARK: Keys

    /// The keys a layer can sit on: the keys of tap-hold, Caps Lock and the function keys nothing else uses.
    public static let holderKeys: [String] = {
        var keys = ["capslock", "f13", "f16", "f17", "f20"]
        keys.append(contentsOf: KeyPressSettings.tapHoldKeys)
        return keys
    }()

    /// The keys a remap can start from and end in: every key a person picks for this, arrows and the navigation keys too.
    public static let remapKeys: [String] = {
        var keys = KeyPressSettings.tapHoldKeys
        keys.append(contentsOf: ["left", "right", "up", "down", "home", "end", "pageup", "pagedown", "forwarddelete"])
        keys.append(contentsOf: keypadKeys)
        return keys
    }()

    /// The keys of the number pad. They have no name of their own in `KeyCodes`, so they are written by their code.
    public static let keypadKeys: [String] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 65, 67, 69, 75, 78, 81, 76, 71].map { "keycode:\($0)" }

    /// The key's usage on the keyboard page, for a number-pad key written by its code.
    static func usage(ofCode code: UInt16) -> UInt32? {
        (UInt32(0x53)...0x67).first { KeyNames.code(of: $0) == code }
    }

    /// The picker's keys, and the key the file already has when it is not among them (shown as such, so the row never pretends to be
    /// another key).
    public static func choices(_ list: [String], including current: String) -> [String] {
        current.isEmpty || list.contains(current) ? list : list + [current]
    }

    /// The key code of a layer's key: the key the engine sees. Caps Lock is F19 there (remapped by hidutil, ADR-0050).
    public static func holderCode(for name: String) -> UInt16? {
        switch name.lowercased() {
        case "capslock": return HyperKeyChoice.capsLock.eventCode
        case "f13": return HyperKeyChoice.f13.eventCode
        case "f16": return HyperKeyChoice.f16.eventCode
        case "f17": return HyperKeyChoice.f17.eventCode
        case "f20": return HyperKeyChoice.f20.eventCode
        default:
            guard PressedKey.modifier(named: name) == nil, let code = KeyCodes.code(for: name), PressedKey.usableCode(code) else { return nil }
            return code
        }
    }

    /// The key the keyboard sends for a name, on the keyboard page (7), for finding a key remap of the user's that changes it.
    static func usage(forHolder name: String) -> UInt32? {
        switch name.lowercased() {
        case "capslock": return HyperKeyChoice.capsLock.usage
        case "f13": return HyperKeyChoice.f13.usage
        case "f16": return HyperKeyChoice.f16.usage
        case "f17": return HyperKeyChoice.f17.usage
        case "f20": return HyperKeyChoice.f20.usage
        default: return HIDKeyRemap.usage(forKeyName: name)
        }
    }

    /// The code of a key a remap starts from or ends in: a key `KeyCodes` knows that is no modifier, Caps Lock or Fn.
    public static func remapCode(for name: String) -> UInt16? {
        guard PressedKey.modifier(named: name) == nil, let code = KeyCodes.code(for: name), PressedKey.usableCode(code) else { return nil }
        return code
    }

    public static func displayName(for name: String) -> String {
        if let target = MouseKeyTarget(rawValue: name.lowercased()) { return target.title }
        if keypadKeys.contains(name.lowercased()), let code = KeyCodes.code(for: name), let usage = usage(ofCode: code) {
            return KeyNames.name(of: usage)
        }
        return KeyCodes.displayName(for: name)
    }

    /// A layer key's name in the sign of a switched-on layer: Caps Lock by its full name.
    public static func signName(for name: String) -> String {
        name.lowercased() == "capslock" ? KeyNames.name(of: HIDKeyRemap.capsLock) : displayName(for: name)
    }

    /// The hidutil remaps layers need (Caps Lock → F19), for the layers that are on.
    public var remaps: [HIDKeyRemap] {
        layers.contains { $0.key == "capslock" } ? HyperKeyChoice.capsLock.remappedTo.map { [$0] } ?? [] : []
    }

    // MARK: Problems

    /// What is wrong with the layers. `remaps`: the user's key remaps that are on; `holders`: the key codes Hyper and Super use (the
    /// ones that are on); `tapHold`: the key codes of the tap-hold keys that work.
    public func problems(remaps userRemaps: [KeyRemap], holders: [UInt16], tapHold: [UInt16]) -> [LayerProblem] {
        resolve(remaps: userRemaps, holders: holders, tapHold: tapHold).problems
    }

    /// The layers that work, each with the remaps that work, and everything that is wrong. A layer whose remaps are all refused is
    /// dropped (`noRemaps`): it installs nothing (no Caps Lock → F19) and keeps no key for itself, so what its key meant for the
    /// remaps of the others is let go and they are looked at again, until nothing changes.
    private func resolve(remaps userRemaps: [KeyRemap], holders: [UInt16], tapHold: [UInt16]) -> (layers: [Layer], problems: [LayerProblem]) {
        var (valid, problems) = checkLayers(remaps: userRemaps, holders: holders, tapHold: tapHold)
        var working: [Layer] = []
        var remapProblems: [LayerProblem] = []
        while true {
            let taken = Set(holders).union(tapHold).union(valid.compactMap(\.code))
            working = []
            remapProblems = []
            var dropped: [Layer] = []
            for layer in valid {
                let checked = checkRemaps(of: layer, userRemaps: userRemaps, taken: taken)
                if checked.working.isEmpty { dropped.append(layer); continue }
                var kept = layer
                kept.remaps = checked.working
                working.append(kept)
                remapProblems += checked.problems
            }
            if dropped.isEmpty { break }
            // A layer is dropped only if it would still have nothing without the keys of the other layers that are empty too (those
            // are going away): two layers that each refuse the other's key do not both go when one of them can stay. If each would
            // work once the others went, the first of them goes.
            var gone = dropped.filter { layer in
                let others = Set(dropped.filter { $0.key != layer.key }.compactMap(\.code))
                let freed = Set(holders).union(tapHold).union(valid.compactMap(\.code)).subtracting(others)
                return checkRemaps(of: layer, userRemaps: userRemaps, taken: freed).working.isEmpty
            }
            if gone.isEmpty { gone = [dropped[0]] }
            for layer in gone {
                problems.append(LayerProblem(layerKey: layer.key, reason: .noRemaps))
                problems += checkRemaps(of: layer, userRemaps: userRemaps, taken: taken).problems  // why each one does not work
            }
            valid.removeAll { layer in gone.contains { $0.key == layer.key } }
        }
        return (working, problems + remapProblems)
    }

    private func checkLayers(remaps userRemaps: [KeyRemap], holders: [UInt16], tapHold: [UInt16]) -> (valid: [Layer], problems: [LayerProblem]) {
        var problems: [LayerProblem] = []
        var valid: [Layer] = []
        var seen = Set<UInt16>()
        for layer in layers {
            func problem(_ reason: LayerProblem.Reason) { problems.append(LayerProblem(layerKey: layer.key, reason: reason)) }
            if PressedKey.modifier(named: layer.key) != nil { problem(.notOrdinaryKey); continue }
            guard let code = layer.code else {
                problem(KeyCodes.code(for: layer.key) == nil ? .unknownKey : .notOrdinaryKey)
                continue
            }
            if !seen.insert(code).inserted { problem(.duplicateKey); continue }
            if let usage = Self.usage(forHolder: layer.key), userRemaps.contains(where: { remap in
                remap.fromUsage == usage || (layer.key == "capslock" && (remap.toUsage == HyperKeyChoice.f19Usage || remap.fromUsage == HyperKeyChoice.f19Usage))
            }) { problem(.keyRemapped); continue }
            if holders.contains(code) { problem(.usedByHyperOrSuper); continue }
            if tapHold.contains(code) { problem(.usedByTapHold); continue }
            let checked = checkRemaps(of: layer, userRemaps: userRemaps, taken: [])
            if checked.working.isEmpty { problem(.noRemaps); problems += checked.problems; continue }
            valid.append(layer)
        }
        return (valid, problems)
    }

    /// The remaps of a layer that work, and what is wrong with the others. `taken`: the codes that hold a key of their own
    /// (Hyper, Super, tap-hold keys, layers).
    private func checkRemaps(of layer: Layer, userRemaps: [KeyRemap], taken: Set<UInt16>) -> (working: [LayerRemap], problems: [LayerProblem]) {
        var working: [LayerRemap] = []
        var problems: [LayerProblem] = []
        var seen = Set<UInt16>()
        for remap in layer.remaps {
            func problem(_ reason: LayerProblem.Reason) { problems.append(LayerProblem(layerKey: layer.key, remapKey: remap.from, reason: reason)) }
            guard let from = Self.remapCode(for: remap.from), remap.mouseTarget != nil || Self.remapCode(for: remap.to) != nil else {
                problem(.remapUnknownKey)
                continue
            }
            if !seen.insert(from).inserted { problem(.remapDuplicate); continue }
            if taken.contains(from) || from == layer.code { problem(.remapKeyInUse); continue }
            if let usage = HIDKeyRemap.usage(forKeyName: KeyCodes.name(for: from)) ?? Self.usage(ofCode: from), userRemaps.contains(where: { $0.fromUsage == usage }) {
                problem(.remapKeyRemapped)
                continue
            }
            // Shown, never taken off silently.
            if remap.mouseTarget != nil, !remap.modifiers.isEmpty { problem(.mouseModifiers); continue }
            working.append(remap)
        }
        return (working, problems)
    }

    /// What the engine uses: the layers that work, each with the remaps that work.
    public func effective(remaps userRemaps: [KeyRemap], holders: [UInt16], tapHold: [UInt16]) -> LayerSettings {
        var result = self
        result.layers = resolve(remaps: userRemaps, holders: holders, tapHold: tapHold).layers
        return result
    }

    // MARK: Arming

    /// The recognizers for the key engine: one per layer, in the order of the list. They come after Hyper, Super, keys together,
    /// double presses and tap-hold keys (ADR-0051 point 6): no key is shared with those (the problems above), so the order only
    /// matters for a key that a rule's trigger also names. Only the layers that are on and work: use `effective(...)` first.
    public func recognizers() -> [any KeyRecognizer] {
        layers.compactMap { layer in
            guard let code = layer.code else { return nil }
            var map: [UInt16: LayerKey] = [:]
            for remap in layer.remaps {
                guard let from = Self.remapCode(for: remap.from) else { continue }
                if let target = remap.mouseTarget {
                    map[from] = LayerKey(mouse: target)
                } else if let to = Self.remapCode(for: remap.to) {
                    map[from] = LayerKey(code: to, modifiers: remap.modifiers)
                }
            }
            guard !map.isEmpty else { return nil }
            return LayerRecognizer(code: code, remaps: map, tap: layer.tap, holdTime: holdTime, decision: decision,
                                   toggles: layer.toggles, offAfter: layer.offAfter)
        }
    }

    /// The key codes the layers' keys are on (for the conflict check of the others).
    public var holderCodes: [UInt16] { layers.compactMap(\.code) }
}

/// What the layers section of Settings shows (`CommandResult.layers`).
public struct LayerState: Codable, Hashable, Sendable {
    public var settings: LayerSettings
    public var problems: [LayerProblem]
    public var moduleRunning: Bool

    public init(settings: LayerSettings, problems: [LayerProblem], moduleRunning: Bool) {
        self.settings = settings
        self.problems = problems
        self.moduleRunning = moduleRunning
    }
}

/// A key that, held, turns a layer on (#107). Decided like tap-hold's safe default (`TapHoldRecognizer`), because a layer key is
/// often a key that is also typed (Space):
///
/// - The key goes down: it waits (swallowed) for at most `holdTime`.
/// - **On**: another key's press and release while it is down (`.onRelease`), or just another key's press (`.onPress`), or a
///   modifier of the user going down, or `holdTime` running out. Nothing is posted: the arbiter keeps the layer (`KeyMatch.layer`)
///   and turns the keys it maps while the layer key is down. The keys that waited behind the layer key are decided after the layer
///   is on, in order, so they are mapped too.
/// - **Tapped**: the key comes up first: its tap action (nothing, itself, Escape). A roll (another key pressed, the layer key let go
///   before that one): the tap action, then those keys as typed, every event in its order; with `.itself` it is just typed in its place.
public struct LayerRecognizer: KeyRecognizer {
    public let code: UInt16
    public let remaps: [UInt16: LayerKey]
    public let tap: LayerTap
    public let holdTime: TimeInterval
    public let decision: TapHoldDecision
    /// A tap of the key switches the layer on and off (#114); it then types nothing.
    public let toggles: Bool
    public let offAfter: TimeInterval

    public init(code: UInt16, remaps: [UInt16: LayerKey], tap: LayerTap, holdTime: TimeInterval, decision: TapHoldDecision,
                toggles: Bool = false, offAfter: TimeInterval = Layer.defaultOffAfter) {
        self.toggles = toggles
        self.offAfter = offAfter
        self.code = code
        self.remaps = remaps
        self.tap = tap
        self.holdTime = holdTime
        self.decision = decision
    }

    /// Numbers only, never a key name. Changes with every parameter (the remaps too).
    public var id: String {
        let tapID: String
        switch tap {
        case .nothing: tapID = "n"
        case .itself: tapID = "i"
        case .escape: tapID = "e"
        }
        let map = remaps.sorted { $0.key < $1.key }
            .map { "\($0.key)>\($0.value.mouse?.rawValue ?? String($0.value.code)).\($0.value.modifiers.rawValue)" }.joined(separator: ",")
        let toggle = toggles ? "t\(Int(offAfter.rounded()))" : ""
        return "layer-\(code)-\(tapID)\(toggle)-\(Int((holdTime * 1000).rounded()))-\(decision == .onRelease ? "r" : "p")-\(map)"
    }

    public var maxWait: TimeInterval { holdTime }

    public func evaluate(_ window: [KeyEvent]) -> KeyVerdict { evaluate(window, held: []) }

    public func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict {
        guard let first = window.first, first.code == code, first.kind == .down, !first.isRepeat,
              !isShortcut(first, held: held) else { return .no }
        var pressed: [(code: UInt16, index: Int)] = []
        for (index, event) in window.enumerated().dropFirst() {
            switch event.isDown {
            case true?:
                if event.kind == .flagsChanged {
                    // A modifier of the user going down while the key is held: the user means a combination. Keys pressed before it
                    // wait behind the layer and are mapped; the modifier goes on as typed.
                    if let start = pressed.first { return .matched(on(consuming: start.index)) }
                    return .matched(on(consuming: index + 1, output: [event]))
                }
                if event.isRepeat { continue }
                if decision == .onPress { return .matched(on(consuming: index)) }
                pressed.append((event.code, index))
            case false?:
                if event.code == code, event.kind == .up {
                    // The layer key let go before it was decided: a tap.
                    return tapped(upIndex: index, window: window, pressed: pressed.map(\.index), held: held)
                }
                if event.kind == .up, let start = pressed.first, pressed.contains(where: { $0.code == event.code }) {
                    // Another key pressed and let go while this one is down: the layer is on, and that key is mapped.
                    return .matched(on(consuming: start.index))
                }
            case nil:
                continue
            }
        }
        return .maybe
    }

    public func timedOut(_ window: [KeyEvent]) -> KeyMatch? { timedOut(window, held: []) }

    public func timedOut(_ window: [KeyEvent], held: KeyFlags) -> KeyMatch? {
        guard let first = window.first, first.code == code, first.kind == .down,
              !isShortcut(first, held: held) else { return nil }
        // Everything that came before the time is up and is not a key going down is taken with it, in its order.
        let time = first.time + holdTime
        var taken = 1
        for event in window.dropFirst() {
            guard event.isDown != true, event.time <= time + 1e-9 else { break }
            taken += 1
        }
        return on(consuming: taken)
    }

    /// The key pressed with the user's Command, Control or Option is a shortcut of its own (⌘Space) and never waits. Not Caps Lock (F19
    /// here): nobody means ⌘F19, and ⌘ held first, then the layer, then H must be ⌘← and not ⌘H, which hides the app.
    private func isShortcut(_ first: KeyEvent, held: KeyFlags) -> Bool {
        code != HyperKeyChoice.capsLock.eventCode && KeyPressGuard.isShortcut(first.flags.subtracting(held))
    }

    /// The layer is on: `consuming` waiting events are taken (the layer key's down is the first), `output` goes on as typed.
    private func on(consuming count: Int, output: [KeyEvent] = []) -> KeyMatch {
        KeyMatch(consumed: count, output: output, layer: remaps)
    }

    private func tapped(upIndex: Int, window: [KeyEvent], pressed: [Int], held: KeyFlags) -> KeyVerdict {
        if toggles {
            // Only a tap alone switches the layer. In a roll nothing is switched and the other keys are typed.
            if let first = pressed.first { return .matched(KeyMatch(consumed: first, output: [])) }
            return .matched(KeyMatch(consumed: upIndex + 1, output: [], switchOn: LayerSwitch(layer: remaps, offAfter: offAfter)))
        }
        if tap == .itself { return .no }
        let up = window[upIndex]
        var output: [KeyEvent] = []
        if tap == .escape, let escape = KeyCodes.code(for: "escape") {
            let flags = up.flags.union(held)
            output = [KeyEvent(code: escape, kind: .down, flags: flags, time: up.time), KeyEvent(code: escape, kind: .up, flags: flags, time: up.time)]
        }
        // A roll: the keys pressed while the layer key was down are typed after the tap action, with every other event in its place.
        // The layer key's own up, later in the queue, is swallowed (its down was answered with the tap action).
        // Everything before the first of those keys is taken with the layer key's down (only ups and modifier changes lie there), in its
        // order and before the tap action: an up of a key held from before is decided first, a Hyper let go meanwhile has let go.
        if let first = pressed.first { return .matched(KeyMatch(consumed: first, output: output)) }
        return .matched(KeyMatch(consumed: upIndex + 1, output: output))
    }
}
