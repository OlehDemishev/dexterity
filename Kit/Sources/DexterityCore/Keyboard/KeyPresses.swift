import Foundation

/// Double presses and keys together (#106, ADR-0051): the recognizers and the watcher behind the triggers
/// `Trigger.keyDoublePress` and `Trigger.keyChord`. Pure. Nothing here knows what the user types: a recognizer sees only its
/// own keys, and the watcher only the one modifier key it is for; no time, key or count is kept beyond the press in progress.

/// The modifiers a key press must not have for these recognizers: a key typed with Command, Control or Option is a shortcut, never
/// the start of a double press, a chord or a tap-hold (the shortcut must not wait).
enum KeyPressGuard {
    static let shortcutFlags: KeyFlags = [.control, .option, .command]

    static func isShortcut(_ flags: KeyFlags) -> Bool { !flags.intersection(shortcutFlags).isEmpty }
    static func hasAnyModifier(_ flags: KeyFlags) -> Bool { !flags.intersection([.control, .option, .command, .shift]).isEmpty }
}

/// A non-modifier key pressed twice in a row (#106). The first press is held back for at most `window` (it waits like any
/// recognizer, `maxWait`): a second press of the same key within it, with nothing between, is the double press and runs the rule
/// (both presses swallowed); anything else and the first press goes on as typed, in its place among the others.
public struct DoublePressRecognizer: KeyRecognizer {
    public let code: UInt16
    public let window: TimeInterval
    public let trigger: Trigger?

    public init(code: UInt16, window: TimeInterval, trigger: Trigger) {
        self.code = code
        self.window = window
        self.trigger = trigger
    }

    public var id: String { "double-press-\(code)-\(Int((window * 1000).rounded()))" }
    public var maxWait: TimeInterval { window }

    public func evaluate(_ window: [KeyEvent]) -> KeyVerdict { evaluate(window, held: []) }

    /// `held`: the modifiers Dexterity holds down for the user (Hyper, Super, a tap-hold key). A key typed with them, or with
    /// the user's own, is a shortcut: never the start of a double press, and a second press with them does not complete one.
    public func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict {
        guard let first = window.first, first.code == code, first.kind == .down, !first.isRepeat,
              !KeyPressGuard.hasAnyModifier(first.flags.union(held)) else { return .no }
        var released = false
        for (index, event) in window.enumerated().dropFirst() {
            switch event.isDown {
            case true?:
                guard event.kind == .down, event.code == code, released, !event.isRepeat,
                      !KeyPressGuard.hasAnyModifier(event.flags.union(held)),
                      event.time - first.time <= self.window + 1e-9 else { return .no }
                return .matched(KeyMatch(consumed: index + 1, output: [], triggers: trigger.map { [$0] } ?? []))
            case false?:
                if event.kind == .up, event.code == code { released = true }
            case nil:
                continue
            }
        }
        return .maybe
    }
}

/// Two keys pressed together (#106): both go down within `window`, in either order. The first is held back for at most `window`
/// (the shortest wait there is, 0.05 s by default); the second down inside it makes the chord, which runs the rule and swallows
/// both keys. Anything else first (the first key let go, another key, a modifier), or the second too late, and the keys go on
/// as typed, in order: typed one after the other they stay letters.
public struct ChordRecognizer: KeyRecognizer {
    public let first: UInt16
    public let second: UInt16
    public let window: TimeInterval
    public let trigger: Trigger?

    public init(first: UInt16, second: UInt16, window: TimeInterval, trigger: Trigger) {
        self.first = first
        self.second = second
        self.window = window
        self.trigger = trigger
    }

    public var id: String { "chord-\(first)-\(second)-\(Int((window * 1000).rounded()))" }
    public var maxWait: TimeInterval { window }

    public func evaluate(_ window: [KeyEvent]) -> KeyVerdict { evaluate(window, held: []) }

    /// `held`: the modifiers Dexterity holds down for the user (Hyper, Super, a tap-hold key): a key typed with them is a shortcut.
    public func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict {
        guard let head = window.first, head.kind == .down, !head.isRepeat, head.code == first || head.code == second,
              !KeyPressGuard.isShortcut(head.flags.union(held)) else { return .no }
        let other = head.code == first ? second : first
        for (index, event) in window.enumerated().dropFirst() {
            switch event.isDown {
            case true?:
                guard event.kind == .down, event.code == other, !event.isRepeat, !KeyPressGuard.isShortcut(event.flags.union(held)),
                      event.time - head.time <= self.window + 1e-9 else { return .no }
                return .matched(KeyMatch(consumed: index + 1, output: [], triggers: trigger.map { [$0] } ?? []))
            case false?:
                // The first key let go before the other came: it was typed.
                if event.kind == .up, event.code == head.code { return .no }
            case nil:
                continue
            }
        }
        return .maybe
    }
}

/// A modifier key pressed twice (two Commands, two Shifts, #106). It holds nothing back: a modifier change always goes on as
/// typed, so Command stays Command. It only watches: two presses of the same modifier (either side), each let go before the
/// next event, nothing else pressed in between, and no other modifier down, the second press down within `window` of the first
/// and let go within `window` too, run the rule when the second one comes up. Any other event starts it over. It keeps only the
/// stage and two times of the press in progress, never another key.
public struct ModifierDoublePressWatcher: Equatable, Sendable {
    public let modifier: KeyModifier
    public let window: TimeInterval
    public let trigger: Trigger

    private enum Stage: Equatable, Sendable {
        case idle
        case firstDown(at: TimeInterval)
        case firstUp(firstAt: TimeInterval)
        case secondDown(firstAt: TimeInterval, at: TimeInterval)
    }
    private var stage: Stage = .idle

    public init(modifier: KeyModifier, window: TimeInterval, trigger: Trigger) {
        self.modifier = modifier
        self.window = window
        self.trigger = trigger
    }

    /// Numbers only, never a key name.
    public var id: String { "double-press-modifier-\(ModifierKeys(modifier).rawValue)-\(Int((window * 1000).rounded()))" }

    public mutating func reset() { stage = .idle }

    private static let generalFlags: [KeyModifier: KeyFlags] = [.ctrl: .control, .opt: .option, .shift: .shift, .cmd: .command]

    /// What this event adds up to: the trigger when the second press comes up, else nothing.
    public mutating func see(_ event: KeyEvent) -> [Trigger] {
        guard !event.isRepeat else { return [] }
        guard event.kind == .flagsChanged, PressedKey.codes(of: modifier).contains(event.code), let down = event.isDown else {
            stage = .idle
            return []
        }
        // Nothing else may be down: the modifiers of the keyboard, other than this one's own bit while it is down.
        let own = Self.generalFlags[modifier] ?? []
        var others = event.flags.intersection([.control, .option, .command, .shift])
        if down { others.subtract(own) }
        // The twin on the other side of the space bar down too: one press of one key is meant.
        let twinDown = PressedKey.codes(of: modifier).contains { code in
            code != event.code && KeyFlags.deviceBit(forModifierCode: code).map { event.flags.rawValue & $0 != 0 } == true
        }
        guard others.isEmpty, !twinDown else {
            stage = .idle
            return []
        }
        switch (stage, down) {
        case (.firstDown(let first), false):
            stage = .firstUp(firstAt: first)
        case (.firstUp(let first), true):
            stage = event.time - first <= window + 1e-9 ? .secondDown(firstAt: first, at: event.time) : .firstDown(at: event.time)
        case (.secondDown(_, let at), false):
            stage = .idle
            if event.time - at <= window + 1e-9 { return [trigger] }
        case (_, true):
            stage = .firstDown(at: event.time)
        default:
            stage = .idle
        }
        return []
    }
}
