import Foundation

/// The keys of a menu item as Accessibility tells them (#113, ADR-0057 point 5): a character, a virtual key, a glyph of the menu
/// font and the modifiers. Pure. What cannot be named is left out, never guessed.
public struct MenuKeyFacts: Equatable, Sendable {
    public var character: String?
    public var virtualKey: Int?
    public var glyph: Int?
    /// `AXMenuItemModifiers`: shift 1, option 2, control 4, no Command 8. Command is there unless said otherwise.
    public var modifiers: Int

    public init(character: String? = nil, virtualKey: Int? = nil, glyph: Int? = nil, modifiers: Int = 0) {
        self.character = character
        self.virtualKey = virtualKey
        self.glyph = glyph
        self.modifiers = modifiers
    }

    /// "⇧⌘S"; nil: the item has no shortcut, or one with a key or a modifier this does not know.
    public var text: String? {
        // A bit that is not known (a Globe shortcut, for one) would be left unsaid: better no line than a wrong one.
        guard modifiers & ~0xF == 0, let key = keyName else { return nil }
        var held: [KeyModifier] = []
        if modifiers & 4 != 0 { held.append(.ctrl) }
        if modifiers & 2 != 0 { held.append(.opt) }
        if modifiers & 1 != 0 { held.append(.shift) }
        if modifiers & 8 == 0 { held.append(.cmd) }
        return held.sorted().map(\.symbol).joined() + key
    }

    private var keyName: String? {
        if let glyph, glyph != 0, let name = Self.glyphName(glyph) { return name }
        // Key code 0 is the A key: only the keys that type nothing are named by code.
        if let virtualKey, let name = Self.name(ofSpecialKey: virtualKey) { return name }
        return character.flatMap(Self.name(of:))
    }

    /// The glyphs of the Menu Manager (`Menus.h`).
    private static func glyphName(_ glyph: Int) -> String? {
        switch glyph {
        case 0x02: return "⇥"
        case 0x03: return "⇤"
        case 0x04: return "⌤"
        case 0x09: return name(ofSpecialKey: 49)
        case 0x0A: return "⌦"
        case 0x0B, 0x0D: return "↩"
        case 0x0C: return "↪"
        case 0x17: return "⌫"
        case 0x1B: return "⎋"
        case 0x1C: return "⌧"
        case 0x62: return "⇞"
        case 0x63: return "⇪"
        case 0x64: return "←"
        case 0x65: return "→"
        case 0x66: return "↖"
        case 0x68: return "↑"
        case 0x69: return "↘"
        case 0x6A: return "↓"
        case 0x6B: return "⇟"
        case 0x6F...0x7A: return "F\(glyph - 0x6F + 1)"
        case 0x87...0x89: return "F\(glyph - 0x87 + 13)"
        case 0x8C: return "⏏"
        case 0x8F...0x92: return "F\(glyph - 0x8F + 16)"
        default: return nil
        }
    }

    /// The keys that type no character, by the names the rest of Dexterity uses.
    private static func name(ofSpecialKey code: Int) -> String? {
        guard let code = UInt16(exactly: code) else { return nil }
        if code == 76 { return "⌤" }
        if code == 71 { return "⌧" }
        let special: Set<UInt16> = [36, 48, 49, 51, 53, 115, 116, 117, 119, 121, 123, 124, 125, 126,
                                    122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        guard special.contains(code) else { return nil }
        return KeyCodes.displayName(for: KeyCodes.name(for: code))
    }

    private static func name(of text: String) -> String? {
        guard text.count == 1, let scalar = text.unicodeScalars.first else { return nil }
        // What AppKit uses as the key equivalent of a key that types nothing.
        switch scalar.value {
        case 0x03: return "⌤"
        case 0x08, 0x7F: return "⌫"
        case 0x09: return "⇥"
        case 0x0D: return "↩"
        case 0x19: return "⇤"
        case 0x1B: return "⎋"
        case 0x20: return name(ofSpecialKey: 49)
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF717: return "F\(scalar.value - 0xF704 + 1)"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        default: break
        }
        switch scalar.properties.generalCategory {
        case .control, .format, .privateUse, .unassigned, .surrogate, .spaceSeparator, .lineSeparator, .paragraphSeparator,
             .nonspacingMark, .enclosingMark, .spacingMark:
            return nil
        default:
            return text.uppercased()
        }
    }
}
