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
// **Defaults for a missing id**: the keys and flags of every entry of that table that has keys, for an entry without a
// `value` and, where macOS has the shortcut on, for a missing id. That a shortcut is on by default is general knowledge
// (Apple's Keyboard Shortcuts settings) checked against the window server of that one Mac, not against a new account.
// Keys that only come with a `value` (never listed when missing):
// - 15, 17, 19, 21, 25, 26: Accessibility shortcuts the table marks as off.
// - 118-133 (switch to a numbered desktop): off until the user switches them on.
// - 156 (trackpad handwriting): only with handwriting input set up.
// - 181, 182 (Touch Bar pictures): only Macs with a Touch Bar have them, and the list cannot tell.
// Ids with no keys in the table (65535) have no default at all.
//
// **Since which macOS** (Dexterity runs on 14 and later): 190 (Quick Note) on all. All the versions are general
// knowledge: 159 (contextual menu), 233 (Minimize) and 237-251 (tiling) from 15; 260 (Game Overlay) from 26; 261 and 263
// (Siri on the screen) from 27, the only version they were seen on.
//
// 62 and 63 are the old Dashboard, which macOS no longer has (general knowledge): they are skipped even when stored.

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

    /// The old Dashboard.
    private static let goneIDs: Set<Int> = [62, 63]

    private struct Default {
        var code: UInt16
        var flags: Int
        /// The first macOS major version that has it; 0: every version Dexterity runs on.
        var since: Int = 0
        /// Whether macOS has it on when the preference does not mention it.
        var listed = true
    }

    private static let defaults: [Int: Default] = {
        let command = commandFlag, shift = shiftFlag, control = controlFlag, option = optionFlag
        var table: [Int: Default] = [:]
        func add(_ id: Int, _ code: UInt16, _ flags: Int, since: Int = 0, listed: Bool = true) {
            table[id] = Default(code: code, flags: flags, since: since, listed: listed)
        }
        // Keyboard focus, help and contextual menu.
        for (id, code) in [(7, 120), (8, 99), (9, 118), (10, 96), (11, 97), (12, 122), (13, 98), (57, 100)] {
            add(id, UInt16(code), control)
        }
        add(27, 50, command)
        add(98, 44, command | shift)
        add(159, 36, control, since: 15)
        // Screenshots.
        add(28, 20, command | shift)
        add(29, 20, command | shift | control)
        add(30, 21, command | shift)
        add(31, 21, command | shift | control)
        add(184, 23, command | shift)
        add(181, 26, command | shift, listed: false)
        add(182, 26, command | shift | control, listed: false)
        add(261, 22, command | shift, since: 27)
        add(263, 49, command | shift, since: 27)
        // Mission Control; the second id of each is the slow variant, with Shift.
        for (id, slow, code, flags) in [(32, 34, 126, control), (33, 35, 125, control), (36, 37, 103, 0),
                                        (79, 80, 123, control), (81, 82, 124, control)] {
            add(id, UInt16(code), flags)
            add(slow, UInt16(code), flags | shift)
        }
        // Desktops 1 to 16.
        for (index, code) in [18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 18, 19, 20, 21, 23, 22].enumerated() {
            add(118 + index, UInt16(code), index < 10 ? control : control | option, listed: false)
        }
        // Dock, display brightness, input sources, Spotlight.
        add(52, 2, command | option)
        add(53, 107, 0)
        add(54, 113, 0)
        add(60, 49, control)
        add(61, 49, control | option)
        add(64, 49, command)
        add(65, 49, command | option)
        add(156, 49, control | shift, listed: false)
        // Accessibility.
        add(59, 96, command)
        add(162, 96, command | option)
        for (id, code) in [(15, 28), (17, 24), (19, 27)] { add(id, UInt16(code), command | option, listed: false) }
        for (id, code) in [(21, 28), (25, 47), (26, 43)] { add(id, UInt16(code), command | option | control, listed: false) }
        // Quick Note, Game Overlay, windows and tiling.
        add(190, 12, functionFlag)
        add(260, 53, command, since: 26)
        add(233, 46, command, since: 15)
        let globe = functionFlag | control
        for (id, code) in [(237, 3), (238, 8), (239, 15), (240, 123), (241, 124), (242, 126), (243, 125)] {
            add(id, UInt16(code), globe, since: 15)
        }
        for (id, code) in [(248, 123), (249, 124), (250, 126), (251, 125)] {
            add(id, UInt16(code), globe | shift, since: 15)
        }
        return table
    }()

    /// The shortcuts with keys, sorted by id: those of `value` (the `AppleSymbolicHotKeys` preference) and macOS's
    /// defaults for the ids it does not mention. `value` nil: the preference does not exist, so only defaults. A value that
    /// is not a dictionary is unknown: nothing. An entry that cannot be read is left out, never guessed (its default is
    /// not used either: it was changed, and to what is unknown).
    /// macOS's own shortcut for the Space to the left (79) or right (81); nil while it is switched off in Keyboard settings.
    public static func spaceShortcut(next: Bool, in shortcuts: [SystemShortcut]) -> KeyCombo? {
        guard let found = shortcuts.first(where: { $0.id == (next ? 81 : 79) }), found.enabled else { return nil }
        let modifiers = KeyModifier.allCases.filter { found.modifiers.contains(ModifierKeys($0)) }
        return KeyCombo(key: KeyCodes.name(for: found.code), modifiers: modifiers)
    }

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
            guard let entry = entries[name], let id = Int(name), (0...100_000).contains(id), String(id) == name,
                  !goneIDs.contains(id) else { continue }
            mentioned.insert(id)
            if let shortcut = shortcut(id, entry) { found[id] = shortcut }
        }
        for (id, standard) in defaults where standard.listed && !mentioned.contains(id) && macOSMajor >= standard.since {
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
        // On an arrow or a function key fn is the key's own, except in a Globe shortcut left as macOS has it.
        let asShipped = defaults[id].map { Int($0.code) == code && $0.flags & ~keypadFlag == flags & ~keypadFlag } ?? false
        let globe = flags & functionFlag != 0 && (!carriesFunction || globeIDs.contains(id) && asShipped)
        return SystemShortcut(id: id, enabled: enabled, code: UInt16(code), modifiers: modifiers, globe: globe)
    }
}
