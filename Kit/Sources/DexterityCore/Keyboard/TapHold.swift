import Foundation

/// Tap-hold, "home row mods" (#106, ADR-0051): a key that types itself when tapped and acts as modifiers when held. A property of
/// a key, like Hyper (ADR-0050), not a rule: the keyboard module's option `keyPresses`.

/// When a held key is taken for its modifiers before its time is up.
public enum TapHoldDecision: String, Codable, CaseIterable, Sendable {
    /// Another key is pressed and let go while this one is held (the safe choice: letters typed in a roll stay letters).
    case onRelease
    /// Another key is pressed while this one is held (faster, but a roll of letters can turn into a shortcut).
    case onPress
}

/// One tap-hold key: its key, the modifiers it acts as when held, and its own hold time (nil: the default of the settings).
public struct TapHoldKey: Codable, Hashable, Sendable, Identifiable {
    /// A `KeyCodes` name.
    public var key: String
    public var modifiers: ModifierKeys
    public var holdTime: Double?

    public var id: String { key.lowercased() }

    public init(key: String, modifiers: ModifierKeys, holdTime: Double? = nil) {
        self.key = key.lowercased()
        self.modifiers = modifiers
        self.holdTime = holdTime.map(KeyPressSettings.clampedHoldTime)
    }

    private enum CodingKeys: String, CodingKey { case key, modifiers, holdTime }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key).lowercased()
        modifiers = (try? c.decodeIfPresent(ModifierKeys.self, forKey: .modifiers)) ?? []
        holdTime = (try? c.decodeIfPresent(Double.self, forKey: .holdTime)).map(KeyPressSettings.clampedHoldTime)
    }
}

/// A key that, tapped, is typed, and held, is modifiers (#106). The same machine as Hyper and Super (`HeldModifiersRecognizer`:
/// the modifiers go down in front of the next key, are carried by every key typed meanwhile and let go with the key), with another
/// way to decide:
///
/// - The key goes down: it waits (swallowed) for at most `holdTime`.
/// - **Held**: another key's press and release while it is down (`.onRelease`), or just another key's press (`.onPress`), or a
///   modifier of the user going down, or `holdTime` running out, and the modifiers go down.
/// - **Tapped**: the key comes up first, or another key was pressed but the key came up before that one did (a roll: `.onRelease`):
///   it goes on as typed, in its place among the others, nothing lost, nothing reordered.
public struct TapHoldRecognizer: KeyRecognizer {
    public let code: UInt16
    public let modifiers: ModifierKeys
    public let holdTime: TimeInterval
    public let decision: TapHoldDecision

    public init(code: UInt16, modifiers: ModifierKeys, holdTime: TimeInterval, decision: TapHoldDecision) {
        self.code = code
        self.modifiers = modifiers
        self.holdTime = holdTime
        self.decision = decision
    }

    /// Numbers only, never a key name. Changes with every parameter.
    public var id: String { "tap-hold-\(code)-\(modifiers.rawValue)-\(Int((holdTime * 1000).rounded()))-\(decision == .onRelease ? "r" : "p")" }
    public var maxWait: TimeInterval { holdTime }

    private var holder: HeldModifiersRecognizer {
        HeldModifiersRecognizer(code: code, modifiers: modifiers, tap: .itself, holdTime: holdTime)
    }

    public func evaluate(_ window: [KeyEvent]) -> KeyVerdict { evaluate(window, held: []) }

    public func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict {
        // Dexterity's own modifiers (another tap-hold key that already acts) come back in the flags of later events: they are not
        // the user's shortcut, so two tap-hold keys stack (⌘ then ⇧ then Z is ⌘⇧Z).
        guard let first = window.first, first.code == code, first.kind == .down, !first.isRepeat,
              !KeyPressGuard.isShortcut(first.flags.subtracting(held)) else { return .no }
        // The downs of other keys after this one, in order (code, place in the window).
        var pressed: [(code: UInt16, index: Int)] = []
        for (index, event) in window.enumerated().dropFirst() {
            switch event.isDown {
            case true?:
                if event.kind == .flagsChanged {
                    // A modifier of the user going down while the key is held: the user means a combination. Keys pressed before it
                    // (and not let go yet) wait behind the modifiers and go on in their order; none is taken.
                    if let start = pressed.first {
                        // The modifiers go down in front of the first of those keys, with what is down at that moment. The user's
                        // own modifier comes after them, as it is: if it is the same one, it goes down twice for the world, which
                        // is a no-op, and nothing is left down (a future modifier never seeds the flags of earlier events).
                        return .matched(holder.activate(window, upTo: start.index, deciding: window[start.index], held: held))
                    }
                    return .matched(holder.activate(window, upTo: index, deciding: event, held: held))
                }
                if event.isRepeat { continue }
                if decision == .onPress {
                    return .matched(holder.activate(window, upTo: index, deciding: event, held: held))
                }
                pressed.append((event.code, index))
            case false?:
                // This key let go before the decision: it was tapped (or a roll). It goes on as typed.
                if event.code == code { return .no }
                if event.kind == .up, let start = pressed.first, pressed.contains(where: { $0.code == event.code }) {
                    // Another key pressed and let go while this one is down. Everything pressed since the first of the keys goes on
                    // behind the modifiers, so none is lost or reordered.
                    return .matched(holder.activate(window, upTo: start.index, deciding: window[start.index], held: held))
                }
            case nil:
                continue
            }
        }
        return .maybe
    }

    public func timedOut(_ window: [KeyEvent]) -> KeyMatch? { timedOut(window, held: []) }

    public func timedOut(_ window: [KeyEvent], held: KeyFlags) -> KeyMatch? {
        guard let first = window.first, first.code == code, first.kind == .down,
              !KeyPressGuard.isShortcut(first.flags.subtracting(held)) else { return nil }
        return holder.timedOut(window, held: held)
    }
}
