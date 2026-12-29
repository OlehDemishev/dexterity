import Foundation

/// "A modifier pressed alone" (#110, ADR-0055): the eight modifier keys a rule can name, and the observer behind the trigger
/// `Trigger.modifierTap`. Pure. It holds nothing back and keeps only the press in progress and which ordinary keys are down.

/// One of the eight modifier keys, left and right told apart. A word it does not know makes the rule unreadable (ADR-0030).
public enum ModifierTapKey: String, Codable, CaseIterable, Hashable, Sendable {
    case leftCommand = "left_command", rightCommand = "right_command"
    case leftOption = "left_option", rightOption = "right_option"
    case leftControl = "left_control", rightControl = "right_control"
    case leftShift = "left_shift", rightShift = "right_shift"

    public var keyCode: UInt16 {
        switch self {
        case .leftCommand: return 55
        case .rightCommand: return 54
        case .leftOption: return 58
        case .rightOption: return 61
        case .leftControl: return 59
        case .rightControl: return 62
        case .leftShift: return 56
        case .rightShift: return 60
        }
    }

    /// Which modifier it is, whatever its side.
    public var modifier: KeyModifier {
        switch self {
        case .leftCommand, .rightCommand: return .cmd
        case .leftOption, .rightOption: return .opt
        case .leftControl, .rightControl: return .ctrl
        case .leftShift, .rightShift: return .shift
        }
    }

    /// The key as the pickers and the rule list name it.
    public var title: String {
        switch self {
        case .leftCommand: return Loc.string("Left Command", comment: "A modifier key, told apart by side: the Command key left of the space bar. Use the macOS name of the key.")
        case .rightCommand: return Loc.string("Right Command", comment: "A modifier key, told apart by side: the Command key right of the space bar. Use the macOS name of the key.")
        case .leftOption: return Loc.string("Left Option", comment: "A modifier key, told apart by side: the Option key on the left. Use the macOS name of the key.")
        case .rightOption: return Loc.string("Right Option", comment: "A modifier key, told apart by side: the Option key on the right. Use the macOS name of the key.")
        case .leftControl: return Loc.string("Left Control", comment: "A modifier key, told apart by side: the Control key on the left. Use the macOS name of the key.")
        case .rightControl: return Loc.string("Right Control", comment: "A modifier key, told apart by side: the Control key on the right. Use the macOS name of the key.")
        case .leftShift: return Loc.string("Left Shift", comment: "A modifier key, told apart by side: the Shift key on the left. Use the macOS name of the key.")
        case .rightShift: return Loc.string("Right Shift", comment: "A modifier key, told apart by side: the Shift key on the right. Use the macOS name of the key.")
        }
    }

    /// "Right Command pressed alone": a whole text per key.
    public var tapTitle: String {
        switch self {
        case .leftCommand: return Loc.string("Left Command pressed alone", comment: "Trigger: the left Command key pressed and let go with nothing else. A noun phrase: it also stands first in the rule sentence. Use the macOS name of the key.")
        case .rightCommand: return Loc.string("Right Command pressed alone", comment: "Trigger: the right Command key pressed and let go with nothing else. A noun phrase: it also stands first in the rule sentence. Use the macOS name of the key.")
        case .leftOption: return Loc.string("Left Option pressed alone", comment: "Trigger: the left Option key pressed and let go with nothing else. A noun phrase. Use the macOS name of the key.")
        case .rightOption: return Loc.string("Right Option pressed alone", comment: "Trigger: the right Option key pressed and let go with nothing else. A noun phrase. Use the macOS name of the key.")
        case .leftControl: return Loc.string("Left Control pressed alone", comment: "Trigger: the left Control key pressed and let go with nothing else. A noun phrase. Use the macOS name of the key.")
        case .rightControl: return Loc.string("Right Control pressed alone", comment: "Trigger: the right Control key pressed and let go with nothing else. A noun phrase. Use the macOS name of the key.")
        case .leftShift: return Loc.string("Left Shift pressed alone", comment: "Trigger: the left Shift key pressed and let go with nothing else. A noun phrase. Use the macOS name of the key.")
        case .rightShift: return Loc.string("Right Shift pressed alone", comment: "Trigger: the right Shift key pressed and let go with nothing else. A noun phrase. Use the macOS name of the key.")
        }
    }
}

/// Watches one modifier key for a press on its own (ADR-0055 points 2 and 3). It returns no decision: the key goes to the app as
/// always. The caller resets it on every end and while keys may not wait, and feeds it only while its rule can run.
///
/// A press counts when the key comes up within `limit` and, between its down and its up, there was no other key (down, up or
/// repeat, nor a key already down when it went down), no other modifier down (at the down and at the up, either side of the same
/// one included) and nothing Dexterity holds for the user. The mouse is not seen here: the caller asks about it once, at the up.
/// It does not wait for a second press.
public struct ModifierTapWatcher: Sendable {
    /// A key seen going down (or repeating) within this time and not up is held: no press is alone. An older one may have lost
    /// its up in a blind interval, or may still be held and no longer repeat (only the newest key repeats): then the keyboard's
    /// state is asked, at the modifier's up (`see`).
    public static let heldKeyMemory: TimeInterval = 2

    /// How far the time between down and up, as the events say it, may differ from the time between their arrivals. Delivery
    /// jitter is a few milliseconds; more means the thread stalled and the arrivals say nothing about the press.
    public static let timeAgreement: TimeInterval = 0.1

    public let key: ModifierTapKey
    public let limit: TimeInterval
    public let trigger: Trigger
    private var pressedAt: (arrival: TimeInterval, event: TimeInterval?)?
    /// The key was seen going down and not yet up. A second down then is another keyboard's same key (or a lost up): the press is
    /// spoiled until an up, so a key held on one keyboard can never be taken for a quick press of the other.
    private var isDownSeen = false
    /// Ordinary keys seen down and not up, with when. Only the codes, only in memory.
    private var keysDown: [UInt16: TimeInterval] = [:]

    public init(key: ModifierTapKey, limit: TimeInterval, trigger: Trigger) {
        self.key = key
        self.limit = limit
        self.trigger = trigger
    }

    /// Numbers only, never a key name.
    public var id: String { "modifier-tap-\(key.keyCode)-\(Int((limit * 1000).rounded()))" }

    public mutating func reset() {
        pressedAt = nil
        isDownSeen = false
        keysDown = [:]
    }

    /// The press in progress never counts: its events were held back or played again (a snippet being inserted), so their
    /// times say nothing (#110). Which keys are down is still remembered.
    public mutating func spoil() {
        pressedAt = nil
    }

    /// What this event adds up to: when the key comes up and the press counts, the time it went down, else nil.
    /// `dexterityHolds`: Hyper, Super, a tap-hold key, a layer or a leader sequence is on: nothing is pressed alone.
    /// `isStillDown`: asked at the up, once, only about keys that went down longer than `heldKeyMemory` before the modifier and
    /// were never seen up. A key held that long may have stopped repeating (another key was tapped), so the keyboard's state is
    /// the only way to tell it from a lost up. Unknown means still down.
    public mutating func see(_ event: KeyEvent, dexterityHolds: Bool, isStillDown: (UInt16) -> Bool = { _ in true }) -> TimeInterval? {
        if event.kind != .flagsChanged {
            keysDown[event.code] = event.kind == .down ? event.time : nil
            pressedAt = nil
            return nil
        }
        guard event.code == key.keyCode, let down = event.isDown else {
            pressedAt = nil
            return nil
        }
        let again = down && isDownSeen
        isDownSeen = down
        guard !again, !dexterityHolds, isAlone(event.flags, down: down) else {
            pressedAt = nil
            return nil
        }
        if down {
            let held = keysDown.values.contains { event.time - $0 < Self.heldKeyMemory }
            pressedAt = held ? nil : (event.time, event.eventTime)
            return nil
        }
        guard let at = pressedAt else { return nil }
        pressedAt = nil
        guard event.time - at.arrival <= limit + 1e-9 else { return nil }
        if let start = at.event, let end = event.eventTime,
           end - start > limit + 1e-9 || abs((event.time - at.arrival) - (end - start)) > Self.timeAgreement {
            return nil
        }
        // Whatever is still remembered is older than the memory: a younger key would have stopped the press at its down.
        for code in keysDown.keys {
            guard !isStillDown(code) else { return nil }
            keysDown[code] = nil
        }
        // The earlier of the two, so that a click made while the down was on its way is not missed.
        return min(at.arrival, at.event ?? at.arrival)
    }

    /// No other modifier is down: not another kind, not Fn, not the same kind on the other side. Caps Lock being on is no key held.
    private func isAlone(_ flags: KeyFlags, down: Bool) -> Bool {
        var general = flags.intersection([.control, .option, .command, .shift, .function])
        if down, let own = KeyFlags.flags(forModifierCode: key.keyCode) { general.subtract(own) }
        guard general.isEmpty else { return false }
        return !ModifierTapKey.allCases.contains { other in
            other != key && KeyFlags.deviceBit(forModifierCode: other.keyCode).map { flags.rawValue & $0 != 0 } == true
        }
    }
}
