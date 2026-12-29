import Foundation

/// The names of the keys for people (#149): the pickers of the remaps and the Keyboard section. Rule sentences keep their short
/// symbols (`KeyCombo.title`), and nothing here is saved or fingerprinted.
public enum KeyNames {
    /// The virtual key code (what a rule sees) of a key of the keyboard page; nil for one a rule cannot name.
    public static func code(of usage: UInt32) -> UInt16? { codes[usage] }

    private static let codes: [UInt32: UInt16] = {
        var table: [UInt32: UInt16] = [
            0x28: 36, 0x29: 53, 0x2A: 51, 0x2B: 48, 0x2C: 49, 0x2D: 27, 0x2E: 24, 0x2F: 33, 0x30: 30, 0x31: 42,
            0x33: 41, 0x34: 39, 0x35: 50, 0x36: 43, 0x37: 47, 0x38: 44, 0x39: 57, 0x64: 10,
            0x68: 105, 0x69: 107, 0x6A: 113, 0x6B: 106, 0x6C: 64, 0x6D: 79, 0x6E: 80,
            0x4A: 115, 0x4B: 116, 0x4C: 117, 0x4D: 119, 0x4E: 121, 0x4F: 124, 0x50: 123, 0x51: 125, 0x52: 126,
            0x53: 71, 0x54: 75, 0x55: 67, 0x56: 78, 0x57: 69, 0x58: 76, 0x62: 82, 0x63: 65, 0x67: 81,
            0xE0: 59, 0xE1: 56, 0xE2: 58, 0xE3: 55, 0xE4: 62, 0xE5: 60, 0xE6: 61, 0xE7: 54
        ]
        for usage in UInt32(0x04)...0x27 {
            let name = HIDKeyRemap.displayName(usage: usage).lowercased()
            table[usage] = KeyCodes.byName[name]
        }
        for number in 1...12 { table[0x3A + UInt32(number) - 1] = KeyCodes.byName["f\(number)"] }
        for (index, code) in [83, 84, 85, 86, 87, 88, 89, 91, 92].enumerated() { table[0x59 + UInt32(index)] = UInt16(code) }
        return table
    }()

    /// The modifier key a usage is, with its side.
    public static func modifier(of usage: UInt32) -> ModifierTapKey? {
        switch usage {
        case 0xE0: return .leftControl
        case 0xE1: return .leftShift
        case 0xE2: return .leftOption
        case 0xE3: return .leftCommand
        case 0xE4: return .rightControl
        case 0xE5: return .rightShift
        case 0xE6: return .rightOption
        case 0xE7: return .rightCommand
        default: return nil
        }
    }

    public static func isFunctionKey(_ usage: UInt32) -> Bool { (0x3A...0x45).contains(usage) }

    /// What is written on the key in the drawing.
    public static func legend(of usage: UInt32) -> String {
        if let key = modifier(of: usage) { return key.modifier.symbol }
        switch usage {
        case BoardKey.fnUsage: return "fn"
        case 0x04...0x27, 0x3A...0x45: return HIDKeyRemap.displayName(usage: usage)
        case 0x68...0x6E: return "F\(usage - 0x68 + 13)"
        case 0x59...0x61: return String(usage - 0x59 + 1)
        case 0x62: return "0"
        case 0x29: return "esc"
        case 0x28: return "↩"
        case 0x2A: return "⌫"
        case 0x2B: return "⇥"
        case 0x2C: return ""
        case 0x2D, 0x56: return "-"
        case 0x2E, 0x67: return "="
        case 0x2F: return "["
        case 0x30: return "]"
        case 0x31: return "\\"
        case 0x33: return ";"
        case 0x34: return "'"
        case 0x35: return "`"
        case 0x64: return "§"
        case 0x36: return ","
        case 0x37, 0x63: return "."
        case 0x38, 0x54: return "/"
        case 0x39: return "⇪"
        case 0x4A: return "↖"
        case 0x4B: return "⇞"
        case 0x4C: return "⌦"
        case 0x4D: return "↘"
        case 0x4E: return "⇟"
        case 0x4F: return "→"
        case 0x50: return "←"
        case 0x51: return "↓"
        case 0x52: return "↑"
        case 0x53: return "⌧"
        case 0x55: return "*"
        case 0x57: return "+"
        case 0x58: return "⌤"
        default: return HIDKeyRemap.displayName(usage: usage)
        }
    }

    /// The full name, with the key's symbol where it has one: "Left Command ⌘", "Escape ⎋". In lists and for VoiceOver.
    public static func name(of usage: UInt32) -> String {
        if let key = modifier(of: usage) { return key.title + " " + key.modifier.symbol }
        func symbol(_ name: String, _ symbol: String) -> String { name + " " + symbol }
        switch usage {
        case BoardKey.fnUsage:
            return Loc.string("Fn (Globe)", comment: "A key of the keyboard: the Fn key, which also has the globe on it. Use the macOS names.")
        case 0x04...0x27, 0x3A...0x45: return HIDKeyRemap.displayName(usage: usage)
        case 0x68...0x6E: return "F\(usage - 0x68 + 13)"
        case 0x59...0x62:
            return Loc.format("Keypad %@", usage == 0x62 ? "0" : String(usage - 0x59 + 1), comment: "A key of the number pad, named by what is on it. %@ is a digit or a symbol. Use the macOS word for the numeric keypad.")
        case 0x54, 0x55, 0x56, 0x57, 0x63, 0x67:
            return Loc.format("Keypad %@", legend(of: usage), comment: "A key of the number pad, named by what is on it. %@ is a digit or a symbol. Use the macOS word for the numeric keypad.")
        case 0x53: return symbol(Loc.string("Keypad Clear", comment: "The Clear key of the number pad, as macOS names it."), "⌧")
        case 0x58: return symbol(Loc.string("Keypad Enter", comment: "The Enter key of the number pad, as macOS names it."), "⌤")
        case 0x29: return symbol(Loc.string("Escape", comment: "The Escape key, as macOS names it."), "⎋")
        case 0x39: return symbol(Loc.string("Caps Lock", comment: "Hyper and Super keys: the Caps Lock key, as macOS names it."), "⇪")
        case 0x28: return symbol(Loc.string("Return", comment: "The Return key, as macOS names it."), "↩")
        case 0x2B: return symbol(Loc.string("Tab", comment: "The Tab key, as macOS names it."), "⇥")
        case 0x2A: return symbol(Loc.string("Delete", comment: "The Delete (backspace) key, as macOS names it."), "⌫")
        case 0x4C: return symbol(Loc.string("Forward Delete", comment: "The key that deletes the character after the cursor, as macOS names it."), "⌦")
        case 0x2C: return Loc.string("Space", comment: "The space bar in a key combo, e.g. “⌃Space”. Use the macOS name of the key.")
        case 0x4A: return symbol(Loc.string("Home", comment: "The Home key of a keyboard, as macOS names it."), "↖")
        case 0x4D: return symbol(Loc.string("End", comment: "The End key of a keyboard, as macOS names it."), "↘")
        case 0x4B: return symbol(Loc.string("Page Up", comment: "The Page Up key, as macOS names it."), "⇞")
        case 0x4E: return symbol(Loc.string("Page Down", comment: "The Page Down key, as macOS names it."), "⇟")
        case 0x50: return symbol(Loc.string("Left Arrow", comment: "The left arrow key, as macOS names it."), "←")
        case 0x4F: return symbol(Loc.string("Right Arrow", comment: "The right arrow key, as macOS names it."), "→")
        case 0x52: return symbol(Loc.string("Up Arrow", comment: "The up arrow key, as macOS names it."), "↑")
        case 0x51: return symbol(Loc.string("Down Arrow", comment: "The down arrow key, as macOS names it."), "↓")
        default: return legend(of: usage)
        }
    }
}
