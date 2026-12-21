import Foundation

public enum KeyModifier: String, Codable, CaseIterable, Sendable, Comparable {
    case ctrl, opt, shift, cmd

    private var order: Int {
        switch self {
        case .ctrl: return 0
        case .opt: return 1
        case .shift: return 2
        case .cmd: return 3
        }
    }

    public static func < (lhs: KeyModifier, rhs: KeyModifier) -> Bool {
        lhs.order < rhs.order
    }

    public var symbol: String {
        switch self {
        case .ctrl: return "⌃"
        case .opt: return "⌥"
        case .shift: return "⇧"
        case .cmd: return "⌘"
        }
    }
}

/// A key combination. JSON: {"key": "q", "modifiers": ["cmd"]}.
/// Key names: see KeyCodes.byName; any other key as "keycode:NN".
public struct KeyCombo: Codable, Hashable, Sendable {
    public var key: String
    public var modifiers: [KeyModifier]

    public init(key: String, modifiers: [KeyModifier]) {
        self.key = key.lowercased()
        self.modifiers = Array(Set(modifiers)).sorted()
    }

    public static func == (lhs: KeyCombo, rhs: KeyCombo) -> Bool {
        lhs.key.lowercased() == rhs.key.lowercased() && Set(lhs.modifiers) == Set(rhs.modifiers)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key.lowercased())
        hasher.combine(Set(modifiers))
    }

    public var title: String {
        modifiers.sorted().map(\.symbol).joined() + KeyCodes.displayName(for: key)
    }
}

/// Simple 1:1 key remaps applied with `hidutil` (ADR-0008). Works everywhere, including Secure Input,
/// because it acts at the HID level. Values are HID usage IDs on the keyboard page (0x07).
public struct HIDKeyRemap: Codable, Hashable, Sendable {
    public var fromUsage: UInt32
    public var toUsage: UInt32

    public init(fromUsage: UInt32, toUsage: UInt32) {
        self.fromUsage = fromUsage
        self.toUsage = toUsage
    }

    /// Well-known usages for the common remaps.
    public static let capsLock: UInt32 = 0x39
    public static let escape: UInt32 = 0x29
    public static let leftControl: UInt32 = 0xE0
    public static let leftOption: UInt32 = 0xE2
    public static let leftCommand: UInt32 = 0xE3

    /// The key a usage on the keyboard page names, written as the rest of the app writes keys (`KeyCodes.displayName`,
    /// the modifier symbols), for a message to the user. A key this does not know is "Key 0x…".
    public static func displayName(usage: UInt32) -> String {
        func key(_ name: String) -> String { KeyCodes.displayName(for: name) }
        switch usage {
        case 0x04...0x1D: return String(UnicodeScalar(UInt8(0x41 + usage - 0x04)))
        case 0x1E...0x26: return String(usage - 0x1E + 1)
        case 0x27: return "0"
        case 0x3A...0x45: return "F\(usage - 0x3A + 1)"
        case 0x28: return key("return")
        case 0x29: return key("escape")
        case 0x2A: return key("delete")
        case 0x2B: return key("tab")
        case 0x2C: return key("space")
        case 0x35: return key("grave")
        case 0x39: return key("capslock")
        case 0x4F: return key("right")
        case 0x50: return key("left")
        case 0x51: return key("down")
        case 0x52: return key("up")
        case 0xE0...0xE7:
            let modifier = ["⌃", "⇧", "⌥", "⌘"][Int(usage - 0xE0) % 4]
            return usage < 0xE4
                ? Loc.format("Left %@", modifier, comment: "A modifier key on the left side of the space bar, named in a message about a key remap. %@ is the key's symbol (⌃ ⌥ ⇧ ⌘).")
                : Loc.format("Right %@", modifier, comment: "A modifier key on the right side of the space bar, named in a message about a key remap. %@ is the key's symbol (⌃ ⌥ ⇧ ⌘).")
        default: return Loc.format("Key 0x%@", String(usage, radix: 16, uppercase: true), comment: "A key Dexterity has no name for, in a message about a key remap. %@ is its number in hexadecimal.")
        }
    }

    /// JSON for `hidutil property --set '<json>'`.
    public static func hidutilJSON(_ remaps: [HIDKeyRemap]) -> String {
        let pageBase: UInt64 = 0x7_0000_0000
        let items = remaps.map {
            "{\"HIDKeyboardModifierMappingSrc\":\(pageBase | UInt64($0.fromUsage)),"
                + "\"HIDKeyboardModifierMappingDst\":\(pageBase | UInt64($0.toUsage))}"
        }
        return "{\"UserKeyMapping\":[" + items.joined(separator: ",") + "]}"
    }
}
