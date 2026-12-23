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
public struct ModifierTapWatcher: Equatable, Sendable {
    /// A key that went down longer ago than this and was never seen up is not believed to be down any more (its up was lost in a
    /// blind interval). A key still held repeats, and a repeat is an event of its own.
    public static let heldKeyMemory: TimeInterval = 2

    public let key: ModifierTapKey
    public let limit: TimeInterval
    public let trigger: Trigger
    private var pressedAt: TimeInterval?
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

    /// What this event adds up to: when the key comes up and the press counts, the time it went down, else nil.
    /// `dexterityHolds`: Hyper, Super, a tap-hold key, a layer or a leader sequence is on: nothing is pressed alone.
    public mutating func see(_ event: KeyEvent, dexterityHolds: Bool) -> TimeInterval? {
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
            pressedAt = held ? nil : event.time
            return nil
        }
        guard let at = pressedAt else { return nil }
        pressedAt = nil
        return event.time - at <= limit + 1e-9 ? at : nil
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
