import Foundation

/// A set of the four modifier keys: Control, Option, Shift, Command (ADR-0046). Nothing else about the keyboard is
/// ever read: no letter, no Caps Lock, no Fn, no function key (ADR-0015).
///
/// In a rule file and in a touch recording it is a list of names (`"ctrl"`, `"opt"`, `"shift"`, `"cmd"`, as in
/// `KeyCombo`). Being a set, the order and any repeats in a file mean nothing, and what it writes is always sorted.
public struct ModifierKeys: OptionSet, Hashable, Sendable, Codable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue & 0xF
    }

    public static let ctrl = ModifierKeys(rawValue: 1)
    public static let opt = ModifierKeys(rawValue: 2)
    public static let shift = ModifierKeys(rawValue: 4)
    public static let cmd = ModifierKeys(rawValue: 8)

    /// The keys of a list of modifiers (a `KeyCombo`'s).
    public init(_ modifiers: [KeyModifier]) {
        var keys = ModifierKeys()
        for modifier in modifiers { keys.insert(ModifierKeys(modifier)) }
        self = keys
    }

    public init(_ modifier: KeyModifier) {
        switch modifier {
        case .ctrl: self = .ctrl
        case .opt: self = .opt
        case .shift: self = .shift
        case .cmd: self = .cmd
        }
    }

    /// The modifiers in this set, in the usual order (Control, Option, Shift, Command).
    public var modifiers: [KeyModifier] {
        KeyModifier.allCases.filter { contains(ModifierKeys($0)) }.sorted()
    }

    /// "⌃⌥": the symbols, as the menus of macOS write them.
    public var symbols: String {
        modifiers.map(\.symbol).joined()
    }

    /// Control and Option: what a rule that begins by holding keys has until the user picks others.
    public static let defaultForShapes: ModifierKeys = [.ctrl, .opt]

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var keys = ModifierKeys()
        while !container.isAtEnd {
            keys.insert(ModifierKeys(try container.decode(KeyModifier.self)))
        }
        self = keys
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        for modifier in modifiers { try container.encode(modifier) }
    }
}
