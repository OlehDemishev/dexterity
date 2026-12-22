import Foundation

/// macOS virtual key codes (kVK_* from Carbon/HIToolbox/Events.h), ANSI layout.
/// Codes name a physical key position, not the letter of the current layout:
/// "q" is the key that types Q on a US layout (Й on a Russian one).
public enum KeyCodes {
    public static let byName: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "equal": 24, "9": 25, "7": 26,
        "minus": 27, "8": 28, "0": 29, "rightbracket": 30, "o": 31, "u": 32, "leftbracket": 33,
        "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "quote": 39, "k": 40, "semicolon": 41,
        "backslash": 42, "comma": 43, "slash": 44, "n": 45, "m": 46, "period": 47,
        "tab": 48, "space": 49, "grave": 50, "delete": 51, "escape": 53, "capslock": 57,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
        "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126
    ]

    public static let byCode: [UInt16: String] = Dictionary(
        byName.map { ($0.value, $0.key) },
        uniquingKeysWith: { first, _ in first }
    )

    /// Escape: it leaves a leader mode (ADR-0052), so no sequence uses it.
    public static let escapeCode: UInt16 = 53

    public static func code(for name: String) -> UInt16? {
        let lower = name.lowercased()
        if lower.hasPrefix("keycode:") {
            return UInt16(lower.dropFirst("keycode:".count))
        }
        return byName[lower]
    }

    public static func name(for code: UInt16) -> String {
        byCode[code] ?? "keycode:\(code)"
    }

    public static func displayName(for name: String) -> String {
        let symbols: [String: String] = [
            "left": "←", "right": "→", "up": "↑", "down": "↓",
            "return": "↩", "escape": "⎋", "delete": "⌫", "forwarddelete": "⌦",
            "tab": "⇥", "space": Loc.string("Space", comment: "The space bar in a key combo, e.g. “⌃Space”. Use the macOS name of the key."), "capslock": "⇪",
            "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟"
        ]
        let lower = name.lowercased()
        return symbols[lower] ?? lower.uppercased()
    }
}
