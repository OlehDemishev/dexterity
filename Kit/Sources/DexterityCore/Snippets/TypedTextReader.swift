import Foundation

/// One key that goes on to the app, as the matcher reads it (ADR-0054). Passed by value and never kept: no property of
/// anything stores it.
public struct TypedKey {
    public var code: UInt16
    public var flags: KeyFlags
    public var isRepeat: Bool
    /// What the key types in the keyboard layout in use, from the event itself; empty for a dead key.
    public var characters: String
    /// Seconds on a monotonic clock.
    public var time: TimeInterval

    public init(code: UInt16, flags: KeyFlags = [], isRepeat: Bool = false, characters: String, time: TimeInterval) {
        self.code = code
        self.flags = flags
        self.isRepeat = isRepeat
        self.characters = characters
        self.time = time
    }
}

/// What a key means for the matcher (ADR-0054 point 2): text goes in, everything that can move the cursor or change the
/// text in a way Dexterity does not see forgets. Time is compared at the next key; there is no timer.
public struct TypedTextReader: Sendable {
    public static let idleLimit: TimeInterval = 10
    static let deleteCode: UInt16 = 51

    /// Return, keypad Enter, Tab, Escape, keypad Clear, the cursor and page keys, forward delete, Help, the function keys and
    /// the two Japanese input keys.
    static let forgettingCodes: Set<UInt16> = [
        36, 76, 48, 53, 71, 123, 124, 125, 126, 115, 116, 119, 121, 117, 114, 102, 104,
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]

    private var matcher: AbbreviationMatcher
    private var lastTime: TimeInterval?
    /// A dead key was pressed: what the next key types is composed with it, and cannot be counted.
    private var afterDeadKey = false

    public init(patterns: [AbbreviationPattern] = []) {
        matcher = AbbreviationMatcher(patterns: patterns)
    }

    public var isEmpty: Bool { matcher.isEmpty }

    public mutating func forget() {
        matcher.forget()
        lastTime = nil
        afterDeadKey = false
    }

    public mutating func read(_ key: TypedKey, canRun: (Int) -> Bool = { _ in true }) -> AbbreviationMatch? {
        if let last = lastTime, key.time - last > Self.idleLimit { forget() }
        lastTime = key.time
        // ⌘ and ⌃ are commands, not typing. Fn with a key that is no function key is a system shortcut.
        if !key.flags.isDisjoint(with: [.command, .control]) || Self.forgettingCodes.contains(key.code)
            || key.flags.contains(.function) {
            forgetKeepingTime()
            return nil
        }
        if key.code == Self.deleteCode {
            // Option-Delete takes a word, a held Delete may too: neither is one character.
            if key.flags.contains(.option) || key.isRepeat || afterDeadKey {
                forgetKeepingTime()
            } else {
                matcher.deleteBackward()
            }
            return nil
        }
        // A held key may open the accent menu instead of typing again: unknown.
        if key.isRepeat {
            forgetKeepingTime()
            matcher.forgetInsideWord()
            return nil
        }
        if key.characters.isEmpty {
            matcher.forget()
            afterDeadKey = true
            return nil
        }
        if afterDeadKey {
            afterDeadKey = false
            matcher.forgetInsideWord()
            return nil
        }
        // Control characters, private-use characters (what a function key types) and a combining mark on its own (it joins a
        // character already there) are not text that can be counted.
        for (index, scalar) in key.characters.unicodeScalars.enumerated() {
            switch scalar.properties.generalCategory {
            case .control, .privateUse, .surrogate, .unassigned:
                forgetKeepingTime()
                return nil
            case .nonspacingMark, .spacingMark, .enclosingMark:
                if index == 0 {
                    forgetKeepingTime()
                    matcher.forgetInsideWord()
                    return nil
                }
            default:
                continue
            }
        }
        let text = Abbreviation.canonical(key.characters)
        var number = 0
        var index = text.startIndex
        while index < text.endIndex {
            let following = text.index(after: index)
            number += 1
            if let match = matcher.type(text[index], final: following == text.endIndex, fromKey: number, canRun: canRun) {
                return match
            }
            index = following
        }
        return nil
    }

    private mutating func forgetKeepingTime() {
        matcher.forget()
        afterDeadKey = false
    }
}
