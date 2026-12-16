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
