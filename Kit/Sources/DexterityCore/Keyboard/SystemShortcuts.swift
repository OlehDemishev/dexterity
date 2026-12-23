import Foundation

// macOS's own keyboard shortcuts (#113).
//
// The pure part: the value of `AppleSymbolicHotKeys` in `com.apple.symbolichotkeys` in, shortcuts out. Reading the
// preference is the engine's job (`SystemPreferencesReading`); nothing here reads or writes anything.
//
// ## The format
//
// Seen on the Mac mini M4, macOS 27.3.1 (26C91), read with `plutil` on 2026-12-23: a dictionary from an id (a string)
// to {enabled, value: {type: "standard", parameters: [character, key code, modifier flags]}}. 65535 = none. Flags:
// shift 131072, control 262144, option 524288, command 1048576, fn 8388608. Some entries have no `value`: the shortcut
// is then macOS's own. An id that is missing was never changed, so macOS uses its default.
//
// Fn: the arrows and the function keys carry that flag by themselves, so on such a key it means nothing, except for the
// ids whose shortcut is made with the Globe key (window tiling, Quick Note): there it is part of the shortcut.
//
// ## Where the names and defaults come from
//
// **Confirmed**: from macOS's own table of the Keyboard Shortcuts settings on that Mac
// (`KeyboardSettings.appex`: `DefaultShortcutsTable.xml`, its `.loctable` with the names in every language, and
// `DefaultSpacesShortcuts.xml`), which gives each id (`sybmolichotkey`), its name, key and flags. The translations in the
// string catalog are macOS's own. That is what the table says, not a test of each id by pressing its keys. The "slow"
// ids (34, 35, 37, 80, 82) are the table's `slow_sybmolichotkey` of the shortcut they are named after. Ids not in that
// table have no name here and show as "Another macOS shortcut" (e.g. 51, 70, 73, 75, 76, 164).
//
// | Ids | Name | Source |
// |---|---|---|
// | 7-13, 27, 57, 98, 159 | keyboard focus, help menu, contextual menu | confirmed (table) |
// | 28-31, 181, 182, 184, 261, 263 | screenshots, Siri on the screen | confirmed (table) |
// | 32-37, 79-82, 118-133 | Mission Control, app windows, desktop, spaces | confirmed (table) |
// | 52, 53, 54 | Dock hiding, display brightness | confirmed (table) |
// | 60, 61, 64, 65, 160 | input sources, Spotlight, Apps | confirmed (table) |
// | 15-26, 59, 162, 179, 215-232 | Accessibility | confirmed (table) |
// | 156, 163, 175, 190, 222-224, 260 | handwriting, Notification Center, Do Not Disturb, Quick Note, ... | confirmed (table) |
// | 233, 235, 237-251, 256-258 | windows and tiling | confirmed (table) |
//
// **Defaults for a missing id** are used only for shortcuts macOS has had on for years (the table's key and flags), and
// for window tiling from macOS 15 on. That they are on by default is general knowledge (Apple's Keyboard Shortcuts
// settings), not checked on a new account. Everything else that is missing is not listed.

/// One of macOS's keyboard shortcuts that has keys.
public struct SystemShortcut: Hashable, Sendable {
    public var id: Int
    public var enabled: Bool
    public var code: UInt16
    public var modifiers: ModifierKeys
    /// The Globe (fn) key is part of the shortcut.
    public var globe: Bool
    /// A rule with these keys can meet this shortcut. Rules know nothing of fn, so one on ⌃F also runs with fn ⌃F. Not on a
    /// key that carries fn by itself: with fn held a Mac's keyboard sends another key there (fn ← is Home).
    public var reachesRules: Bool { !globe || !KeyFlags.keyOwnFlags(of: code).contains(.function) }

    public init(id: Int, enabled: Bool = true, code: UInt16, modifiers: ModifierKeys, globe: Bool = false) {
        self.id = id
        self.enabled = enabled
        self.code = code
        self.modifiers = modifiers
        self.globe = globe
    }
}

public enum SystemShortcutMap {
    /// The preference domain and the one key read from it. Never written.
    public static let domain = "com.apple.symbolichotkeys"
    public static let key = "AppleSymbolicHotKeys"

    private static let none = 65535
    private static let shiftFlag = 0x2_0000, controlFlag = 0x4_0000, optionFlag = 0x8_0000, commandFlag = 0x10_0000
    private static let functionFlag = 0x80_0000
    /// The keypad flag, which arrows also carry: no part of a shortcut.
    private static let keypadFlag = 0x20_0000

    /// Shortcuts made with the Globe key.
    private static let globeIDs: Set<Int> = Set([190] + Array(237...243) + Array(248...251))

    private struct Default {
        var code: UInt16
        var flags: Int
        /// The first macOS major version that has it; 0: every version Dexterity runs on.
        var since: Int = 0
    }

    private static let defaults: [Int: Default] = {
        var table: [Int: Default] = [
            7: Default(code: 120, flags: controlFlag), 8: Default(code: 99, flags: controlFlag),
            9: Default(code: 118, flags: controlFlag), 10: Default(code: 96, flags: controlFlag),
            11: Default(code: 97, flags: controlFlag), 12: Default(code: 122, flags: controlFlag),
            13: Default(code: 98, flags: controlFlag), 57: Default(code: 100, flags: controlFlag),
            27: Default(code: 50, flags: commandFlag),
            28: Default(code: 20, flags: commandFlag | shiftFlag),
            29: Default(code: 20, flags: commandFlag | shiftFlag | controlFlag),
            30: Default(code: 21, flags: commandFlag | shiftFlag),
            31: Default(code: 21, flags: commandFlag | shiftFlag | controlFlag),
            184: Default(code: 23, flags: commandFlag | shiftFlag),
            32: Default(code: 126, flags: controlFlag), 33: Default(code: 125, flags: controlFlag),
            36: Default(code: 103, flags: 0),
            79: Default(code: 123, flags: controlFlag), 81: Default(code: 124, flags: controlFlag),
            52: Default(code: 2, flags: commandFlag | optionFlag),
            59: Default(code: 96, flags: commandFlag),
            162: Default(code: 96, flags: commandFlag | optionFlag),
            60: Default(code: 49, flags: controlFlag), 61: Default(code: 49, flags: controlFlag | optionFlag),
            64: Default(code: 49, flags: commandFlag), 65: Default(code: 49, flags: commandFlag | optionFlag),
            98: Default(code: 44, flags: commandFlag | shiftFlag)
        ]
        let globe = functionFlag | controlFlag
        let tiling: [(Int, UInt16, Int)] = [
            (237, 3, globe), (238, 8, globe), (239, 15, globe),
            (240, 123, globe), (241, 124, globe), (242, 126, globe), (243, 125, globe),
            (248, 123, globe | shiftFlag), (249, 124, globe | shiftFlag),
            (250, 126, globe | shiftFlag), (251, 125, globe | shiftFlag)
        ]
        for (id, code, flags) in tiling { table[id] = Default(code: code, flags: flags, since: 15) }
        return table
    }()

    /// The shortcuts with keys, sorted by id: those of `value` (the `AppleSymbolicHotKeys` preference) and macOS's
    /// defaults for the ids it does not mention. `value` nil: the preference does not exist, so only defaults. A value that
    /// is not a dictionary is unknown: nothing. An entry that cannot be read is left out, never guessed (its default is
    /// not used either: it was changed, and to what is unknown).
    public static func parse(_ value: PreferenceValue?, macOSMajor: Int) -> [SystemShortcut] {
        let entries: [String: PreferenceValue]
        switch value {
        case nil: entries = [:]
        case .dictionary(let table)?: entries = table
        default: return []
        }
        var found: [Int: SystemShortcut] = [:]
        var mentioned = Set<Int>()
        // Sorted, so two spellings of one id ("64", "064") always give the same answer: the plain one wins.
        for name in entries.keys.sorted() {
            guard let entry = entries[name], let id = Int(name), (0...100_000).contains(id), String(id) == name else { continue }
            mentioned.insert(id)
            if let shortcut = shortcut(id, entry) { found[id] = shortcut }
        }
        for (id, standard) in defaults where !mentioned.contains(id) && macOSMajor >= standard.since {
            found[id] = make(id, enabled: true, code: Int(standard.code), flags: standard.flags)
        }
        return found.values.sorted { $0.id < $1.id }
    }

    private static func shortcut(_ id: Int, _ entry: PreferenceValue) -> SystemShortcut? {
        guard case .dictionary(let fields) = entry, case .number(let on)? = fields["enabled"], on == 0 || on == 1 else { return nil }
        guard let stored = fields["value"] else {
            guard let standard = defaults[id] else { return nil }
            return make(id, enabled: on == 1, code: Int(standard.code), flags: standard.flags)
        }
        guard case .dictionary(let value) = stored else { return nil }
        // Other types are not keys (mouse buttons, modifiers alone).
        if let type = value["type"], type != .text("standard") { return nil }
        guard case .array(let parameters)? = value["parameters"], parameters.count >= 3,
              case .number(let code) = parameters[1], case .number(let flags) = parameters[2] else { return nil }
        return make(id, enabled: on == 1, code: code, flags: flags)
    }

    /// nil for no key (65535), a number no key has, or flags with a bit this does not know.
    private static func make(_ id: Int, enabled: Bool, code: Int, flags: Int) -> SystemShortcut? {
        guard code >= 0, code < none, flags >= 0,
              flags & ~(shiftFlag | controlFlag | optionFlag | commandFlag | functionFlag | keypadFlag) == 0 else { return nil }
        var modifiers = ModifierKeys()
        if flags & shiftFlag != 0 { modifiers.insert(.shift) }
        if flags & controlFlag != 0 { modifiers.insert(.ctrl) }
        if flags & optionFlag != 0 { modifiers.insert(.opt) }
        if flags & commandFlag != 0 { modifiers.insert(.cmd) }
        let carriesFunction = KeyFlags.keyOwnFlags(of: UInt16(code)).contains(.function)
        let globe = flags & functionFlag != 0 && (globeIDs.contains(id) || !carriesFunction)
        return SystemShortcut(id: id, enabled: enabled, code: UInt16(code), modifiers: modifiers, globe: globe)
    }
}
