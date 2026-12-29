import Foundation

/// Which keyboards a remap applies to (#103). Only what hidutil's `--matching` can say: every keyboard, the built-in
/// one, or the keyboards of one vendor and product. Never a name, a serial number, a Bluetooth address or a location
/// (ADR-0035).
public enum KeyboardTarget: Hashable, Sendable {
    case all
    case builtIn
    case device(vendor: UInt32, product: UInt32)

    /// Whether the two can select the same keyboard (two remaps of one key may not).
    public func overlaps(_ other: KeyboardTarget) -> Bool {
        switch (self, other) {
        case (.all, _), (_, .all): return true
        case (.builtIn, .builtIn): return true
        // Never the same keyboard: a vendor and product never selects the built-in one, even with its numbers.
        case (.builtIn, .device), (.device, .builtIn): return false
        case (.device(let v1, let p1), .device(let v2, let p2)): return v1 == v2 && p1 == p2
        }
    }
}

/// One remap of the user's (#103): a key that becomes another, on the keyboards of `keyboards`. Written in the keyboard
/// module's option `keyRemaps` (a JSON array). An entry of the older option `hidRemaps` (`fromUsage`, `toUsage`) reads as
/// one for every keyboard, switched on.
public struct KeyRemap: Codable, Hashable, Sendable, Identifiable {
    /// The usages are on the keyboard page (7): `0x04...0xE7`.
    public static let usageRange: ClosedRange<UInt32> = 0x04...0xE7
    /// At most this many are used (hidutil's mapping is a short list per keyboard; this is far beyond a real need).
    public static let maxCount = 64

    public var id: UUID
    public var fromUsage: UInt32
    public var toUsage: UInt32
    public var keyboards: KeyboardTarget
    public var enabled: Bool

    public init(id: UUID = UUID(), fromUsage: UInt32, toUsage: UInt32, keyboards: KeyboardTarget = .all, enabled: Bool = true) {
        self.id = id
        self.fromUsage = fromUsage
        self.toUsage = toUsage
        self.keyboards = keyboards
        self.enabled = enabled
    }

    public var remap: HIDKeyRemap { HIDKeyRemap(fromUsage: fromUsage, toUsage: toUsage) }

    /// The id an entry of the older option gets: the same every time it is read, so a list read twice is the same list.
    public static func legacyID(from: UInt32, to: UInt32) -> UUID {
        func byte(_ value: UInt32, _ shift: UInt32) -> UInt8 { UInt8((value >> shift) & 0xFF) }
        return UUID(uuid: (0xDE, 0x7E, 0x00, 0x01, 0, 0, 0x40, 0, 0x80, 0,
                           byte(from, 8), byte(from, 0), byte(to, 24), byte(to, 16), byte(to, 8), byte(to, 0)))
    }

    private enum CodingKeys: String, CodingKey { case id, fromUsage, toUsage, keyboards, vendor, product, enabled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let from = try c.decode(UInt32.self, forKey: .fromUsage)
        let to = try c.decode(UInt32.self, forKey: .toUsage)
        guard Self.usageRange.contains(from), Self.usageRange.contains(to) else {
            throw DecodingError.dataCorruptedError(forKey: .fromUsage, in: c, debugDescription: "not a key of the keyboard page")
        }
        fromUsage = from
        toUsage = to
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        // An id that is not a UUID would make two entries of one list collide on a guess: it is a new entry.
        if let text = try c.decodeIfPresent(String.self, forKey: .id), let uuid = UUID(uuidString: text) {
            id = uuid
        } else {
            id = Self.legacyID(from: from, to: to)
        }
        switch try c.decodeIfPresent(String.self, forKey: .keyboards) ?? "all" {
        case "all": keyboards = .all
        case "builtIn": keyboards = .builtIn
        case "device":
            keyboards = .device(vendor: try c.decode(UInt32.self, forKey: .vendor), product: try c.decode(UInt32.self, forKey: .product))
        default:
            throw DecodingError.dataCorruptedError(forKey: .keyboards, in: c, debugDescription: "unknown keyboards")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id.uuidString, forKey: .id)
        try c.encode(fromUsage, forKey: .fromUsage)
        try c.encode(toUsage, forKey: .toUsage)
        try c.encode(enabled, forKey: .enabled)
        switch keyboards {
        case .all: try c.encode("all", forKey: .keyboards)
        case .builtIn: try c.encode("builtIn", forKey: .keyboards)
        case .device(let vendor, let product):
            try c.encode("device", forKey: .keyboards)
            try c.encode(vendor, forKey: .vendor)
            try c.encode(product, forKey: .product)
        }
    }
}

/// Why a list of remaps cannot be saved or used as it is.
public enum KeyRemapProblem: Hashable, Sendable, Error {
    /// The key becomes itself.
    case sameKey
    /// Another switched-on remap of the same key can select the same keyboard: only one may say what it becomes.
    case sameKeyTwice
    /// The list is longer than `KeyRemap.maxCount`.
    case tooMany

    /// A sentence for the Rules window.
    public var message: String {
        switch self {
        case .sameKey:
            return Loc.string("A key cannot become itself.", comment: "Key remaps: shown under a remap whose two keys are the same.")
        case .sameKeyTwice:
            return Loc.string("Another remap already changes this key on the same keyboard.", comment: "Key remaps: shown under a remap of a key that another switched-on remap changes on the same keyboard.")
        case .tooMany:
            return Loc.format("Dexterity uses at most %lld remaps.", KeyRemap.maxCount, comment: "Key remaps: error when there are too many. %lld is a number (64).")
        }
    }
}

/// The remaps in the keyboard module's settings, with the entries that cannot be read kept as they are (ADR-0030 style).
public struct KeyRemapList: Hashable, Sendable {
    public static let optionKey = "keyRemaps"
    /// The option before #103: a JSON array of `HIDKeyRemap`, for every keyboard.
    public static let legacyOptionKey = "hidRemaps"

    public var remaps: [KeyRemap]
    /// Entries that cannot be read (not a remap, or a key this version does not know): never used, written back.
    public var unreadable: [RawJSON]

    public init(remaps: [KeyRemap] = [], unreadable: [RawJSON] = []) {
        self.remaps = remaps
        self.unreadable = unreadable
    }

    /// Reads the settings: the new option if there is one, else the old one. Anything that is not an array of entries is
    /// no remaps at all (and is not touched until the next save).
    public init(settings: ModuleSettings) {
        let text = settings.options[Self.optionKey] ?? settings.options[Self.legacyOptionKey]
        self.init()
        guard let text, let slots = try? JSONDecoder().decode([Slot].self, from: Data(text.utf8)) else { return }
        for slot in slots {
            if let remap = slot.remap {
                remaps.append(remap)
            } else if let json = slot.json {
                unreadable.append(json)
            }
        }
        remaps = Self.withUniqueIDs(remaps)
    }

    /// The list with every id once (as `RuleIDs` does for rules): a later entry that repeats an id (the same pair twice in the
    /// older option, a hand-edited file) gets another, made from the first one and its place, so a list read twice is the same
    /// list. A row is then changed or deleted alone.
    public static func withUniqueIDs(_ remaps: [KeyRemap]) -> [KeyRemap] {
        var seen = Set<UUID>()
        var result = remaps
        for index in result.indices {
            var id = result[index].id
            var round: UInt8 = 0
            while !seen.insert(id).inserted {
                var bytes = id.uuid
                bytes.14 = UInt8(truncatingIfNeeded: index &+ 1)
                bytes.13 = UInt8(truncatingIfNeeded: (index &+ 1) >> 8)
                bytes.12 = bytes.12 &+ round
                id = UUID(uuid: bytes)
                round &+= 1
            }
            result[index].id = id
        }
        return result
    }

    /// Is the text a list at all? What an entry holds does not matter: an unreadable one is kept in `unreadable`.
    static func isReadable(_ text: String) -> Bool {
        (try? JSONDecoder().decode([Slot].self, from: Data(text.utf8))) != nil
    }

    private struct Slot: Decodable {
        let remap: KeyRemap?
        let json: RawJSON?
        init(from decoder: Decoder) throws {
            remap = try? KeyRemap(from: decoder)
            json = remap == nil ? (try? RawJSON(from: decoder)) : nil
        }
    }

    /// Writes the list into `settings`: the new option, and not the old one any more (an older Dexterity reading it would
    /// apply every remap to every keyboard, also the switched-off ones). An empty list leaves no option.
    public func write(into settings: inout ModuleSettings) {
        settings.options[Self.legacyOptionKey] = nil
        guard !remaps.isEmpty || !unreadable.isEmpty else {
            settings.options[Self.optionKey] = nil
            return
        }
        struct Element: Encodable {
            let remap: KeyRemap?
            let raw: RawJSON?
            func encode(to encoder: Encoder) throws {
                if let remap { try remap.encode(to: encoder) } else if let raw { try raw.encode(to: encoder) }
            }
        }
        let elements = remaps.map { Element(remap: $0, raw: nil) } + unreadable.map { Element(remap: nil, raw: $0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(elements) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    /// What is wrong with each remap (only switched-on ones can clash with each other).
    public static func problems(in remaps: [KeyRemap]) -> [UUID: KeyRemapProblem] {
        var result: [UUID: KeyRemapProblem] = [:]
        for (index, remap) in remaps.enumerated() {
            if remap.fromUsage == remap.toUsage {
                result[remap.id] = .sameKey
            } else if remap.enabled, remaps[..<index].contains(where: {
                $0.enabled && $0.fromUsage == remap.fromUsage && $0.keyboards.overlaps(remap.keyboards)
            }) {
                result[remap.id] = .sameKeyTwice
            }
        }
        return result
    }

    /// The first thing wrong with a list that is to be saved, or nil. Every problem it can return is one the sheet shows:
    /// `problems(in:)` on the rows, and `.tooMany` as a message of the sheet (the list is longer than `KeyRemap.maxCount`).
    /// Ids must be unique (`withUniqueIDs`); a list with a repeated id is not a problem to show but is made right first.
    public static func firstProblem(in remaps: [KeyRemap]) -> KeyRemapProblem? {
        if remaps.count > KeyRemap.maxCount { return .tooMany }
        return problems(in: withUniqueIDs(remaps)).values.first
    }

    /// What the Key Remaps sheet shows after it read the saved list. A list the user is still making (it cannot be saved yet:
    /// a problem) stays while the sheet is open and the saved one changes under it; a sheet that is opened again starts from
    /// what is saved, so a draft that was left behind never hides the file.
    public static func shown(draft: [KeyRemap], saved: [KeyRemap], reopened: Bool) -> [KeyRemap] {
        if reopened || draft.isEmpty || firstProblem(in: draft) == nil { return saved }
        return draft
    }

    /// What is applied: the switched-on remaps without a problem, at most `maxCount`.
    public var active: [KeyRemap] {
        let problems = Self.problems(in: remaps)
        return Array(remaps.filter { $0.enabled && problems[$0.id] == nil }.prefix(KeyRemap.maxCount))
    }
}

/// A keyboard the user can pick, as the list of keyboards shows it: its kind and its vendor and product numbers, and the
/// maker's product name when it could be read, for USB keyboards only (ADR-0049, shown and never kept); never a name the user gave it, a serial
/// number, an address or a location (ADR-0035). Two keyboards with the same numbers are one choice.
public struct KeyboardChoice: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case builtIn, usb, bluetooth, other }

    public var kind: Kind
    public var vendor: UInt32
    public var product: UInt32
    /// How many connected keyboards have these numbers.
    public var count: Int
    /// The product name the keyboard says of itself ("MX Keys"), already made safe to draw (`KeyboardName.clean`); nil if it
    /// could not be read. In memory only, for the sheet (ADR-0049): never written to a file, a log or a summary.
    public var name: String?

    public init(kind: Kind, vendor: UInt32, product: UInt32, count: Int = 1, name: String? = nil) {
        self.kind = kind
        self.vendor = vendor
        self.product = product
        self.count = count
        self.name = name
    }

    public var target: KeyboardTarget { kind == .builtIn ? .builtIn : .device(vendor: vendor, product: product) }

    /// "MX Keys (Bluetooth)" or, without a name, "USB keyboard 046D:C33C"; "Built-in keyboard", with the number of such
    /// keyboards if there are several.
    public var title: String {
        KeyRemapCatalog.title(of: target, kind: kind, count: count, name: name)
    }
}

/// A keyboard's product name made safe to show (ADR-0049).
public enum KeyboardName {
    /// The longest name shown, in characters.
    public static let maxLength = 40

    /// `raw` without control, format (bidi, zero width) and line characters, spaces collapsed and trimmed, cut to
    /// `maxLength`; nil if nothing is left or `VisibleText` would still have to mark something in it (the numbers are shown).
    public static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        // A product string is short: a huge one is cut before anything else reads it.
        var kept = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars.prefix(400) {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
                continue
            case .spaceSeparator:
                kept.append(" ")
            default:
                kept.append(scalar)
            }
        }
        let words = String(kept).split(separator: " ", omittingEmptySubsequences: true)
        let text = String(words.joined(separator: " ").prefix(maxLength)).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let visible = VisibleText.make(text)
        return visible.markedHidden ? nil : visible.text
    }
}

/// What `listKeyRemaps` answers: the user's remaps and the keyboards connected now.
public struct KeyRemapState: Codable, Hashable, Sendable {
    public var remaps: [KeyRemap]
    /// Entries in the settings that cannot be read: kept, not used.
    public var unreadable: Int
    /// The keyboards connected, as `refreshKeyboards` last read them; nil until it has run (or if hidutil failed).
    public var keyboards: [KeyboardChoice]?
    /// Whether the keyboard module is running: the remaps are applied only while it is.
    public var moduleRunning: Bool

    public init(remaps: [KeyRemap] = [], unreadable: Int = 0, keyboards: [KeyboardChoice]? = nil, moduleRunning: Bool = false) {
        self.remaps = remaps
        self.unreadable = unreadable
        self.keyboards = keyboards
        self.moduleRunning = moduleRunning
    }
}

/// The keys a remap can name and the ready-made remaps (#103).
public enum KeyRemapCatalog {
    /// The keys offered, in the order a list shows them (usages of the keyboard page).
    public static let keys: [UInt32] = {
        var list: [UInt32] = [0x39, 0x29]  // Caps Lock, Escape
        list += [0xE0, 0xE4, 0xE1, 0xE5, 0xE2, 0xE6, 0xE3, 0xE7]  // ⌃ ⇧ ⌥ ⌘, left then right
        list += [0x28, 0x2B, 0x2C, 0x2A, 0x35]  // Return, Tab, Space, Delete, ` (grave)
        list += [0x50, 0x52, 0x4F, 0x51]  // arrows
        list += Array(0x3A...0x45)  // F1-F12
        list += Array(0x04...0x1D)  // A-Z
        list += Array(0x1E...0x27)  // 1-9, 0
        return list
    }()

    /// The name of a key as a list shows it: "Escape ⎋", "Left Command ⌘" (#149).
    public static func name(of usage: UInt32) -> String { KeyNames.name(of: usage) }

    /// The keys a picker offers, in groups it sets apart: the common keys, the modifiers, the arrows, the function keys, the
    /// letters, the digits and whatever else there is (`current`, a key of a remap read from the file or of a bigger keyboard).
    public static func groups(including current: UInt32? = nil, excluding: UInt32? = nil) -> [[UInt32]] {
        var groups: [[UInt32]] = [
            [0x29, 0x39, 0x28, 0x2B, 0x2C, 0x2A, 0x35],
            [0xE0, 0xE4, 0xE1, 0xE5, 0xE2, 0xE6, 0xE3, 0xE7],
            [0x50, 0x52, 0x4F, 0x51],
            Array(0x3A...0x45),
            Array(0x04...0x1D),
            Array(0x1E...0x27)
        ]
        if let current, !isOffered(current) { groups.append([current]) }
        return groups.map { $0.filter { $0 != excluding || $0 == current } }.filter { !$0.isEmpty }
    }

    /// A usage a list can show in its picker: a remap read from the file may name another one.
    public static func isOffered(_ usage: UInt32) -> Bool { keys.contains(usage) }

    public static func title(of target: KeyboardTarget, kind: KeyboardChoice.Kind? = nil, count: Int = 1, name: String? = nil) -> String {
        switch target {
        case .all:
            return Loc.string("Every keyboard", comment: "Key remaps: the remap applies to all keyboards.")
        case .builtIn:
            return Loc.string("The built-in keyboard", comment: "Key remaps: the remap applies to the Mac's own keyboard.")
        case .device(let vendor, let product):
            let numbers = hex(vendor) + ":" + hex(product)
            var text: String
            // An empty or blank name is no name.
            let shown = name.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            switch kind {
            case .usb? where shown != nil:
                // A name is only ever shown for a USB keyboard (ADR-0049): over Bluetooth it is the device's Bluetooth name.
                text = Loc.format("%@ (USB)", shown ?? "", comment: "Key remaps: a USB keyboard in the list of keyboards. %@ is the product name the keyboard gives itself, such as “MX Keys”. Keep “USB” as it is.")
            case .usb?: text = Loc.format("USB keyboard %@", numbers, comment: "Key remaps: a keyboard of a kind (USB) in the list of keyboards. %@ is its vendor and product numbers in hexadecimal, such as “046D:C33C”.")
            case .bluetooth?: text = Loc.format("Bluetooth keyboard %@", numbers, comment: "Key remaps: a Bluetooth keyboard in the list of keyboards. %@ is its vendor and product numbers in hexadecimal, such as “046D:B35B”.")
            default: text = Loc.format("Keyboard %@", numbers, comment: "Key remaps: a keyboard in the list of keyboards. %@ is its vendor and product numbers in hexadecimal, such as “046D:C33C”.")
            }
            if count > 1 {
                text = Loc.format("%1$@ (%2$lld connected)", text, count, comment: "Key remaps: a keyboard in the list of keyboards, with how many keyboards with the same numbers are connected, all of which the remap applies to. %1$@ is the keyboard, %2$lld a number.")
            }
            return text
        }
    }

    private static func hex(_ number: UInt32) -> String {
        let digits = String(number, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    /// Ready-made choices: each is a few remaps made together.
    public enum ReadyMade: String, CaseIterable, Sendable {
        case capsLockToEscape, capsLockToControl, swapCapsLockAndControl, swapCommandAndOption

        public var title: String {
            switch self {
            case .capsLockToEscape:
                return Loc.string("Caps Lock becomes Escape", comment: "Key remaps: a ready-made choice.")
            case .capsLockToControl:
                return Loc.string("Caps Lock becomes Control", comment: "Key remaps: a ready-made choice.")
            case .swapCapsLockAndControl:
                return Loc.string("Swap Caps Lock and Control", comment: "Key remaps: a ready-made choice that makes each of the two keys do what the other does.")
            case .swapCommandAndOption:
                return Loc.string("Swap Command and Option (for a PC keyboard)", comment: "Key remaps: a ready-made choice that makes ⌘ and ⌥ do what the other does, on both sides of the space bar; for a keyboard made for Windows, whose Alt key sits where the Mac's Command key is.")
            }
        }

        /// The key pairs (pressed, becomes).
        var pairs: [(UInt32, UInt32)] {
            switch self {
            case .capsLockToEscape: return [(0x39, 0x29)]
            case .capsLockToControl: return [(0x39, 0xE0)]
            case .swapCapsLockAndControl: return [(0x39, 0xE0), (0xE0, 0x39)]
            case .swapCommandAndOption: return [(0xE3, 0xE2), (0xE2, 0xE3), (0xE7, 0xE6), (0xE6, 0xE7)]
            }
        }

        public func remaps(for keyboards: KeyboardTarget) -> [KeyRemap] {
            pairs.map { KeyRemap(fromUsage: $0.0, toUsage: $0.1, keyboards: keyboards) }
        }

        /// `list` with this choice added as a whole, or why it does not fit (the list is unchanged then): a swap made of two
        /// remaps never goes in with only one of them.
        public func adding(to list: [KeyRemap], keyboards: KeyboardTarget) -> Result<[KeyRemap], KeyRemapProblem> {
            let added = list + remaps(for: keyboards)
            if added.count > KeyRemap.maxCount { return .failure(.tooMany) }
            if let problem = KeyRemapList.firstProblem(in: added) { return .failure(problem) }
            return .success(added)
        }
    }
}
