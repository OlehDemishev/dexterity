import Foundation

/// The modifier flags of a key event, in the bit layout of macOS (`CGEventFlags`, with the device-dependent bits of the
/// left and right keys), so the key tap copies them over and Core needs no CoreGraphics (ADR-0048).
public struct KeyFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let capsLock = KeyFlags(rawValue: 0x1_0000)
    public static let shift = KeyFlags(rawValue: 0x2_0000)
    public static let control = KeyFlags(rawValue: 0x4_0000)
    public static let option = KeyFlags(rawValue: 0x8_0000)
    public static let command = KeyFlags(rawValue: 0x10_0000)
    public static let function = KeyFlags(rawValue: 0x80_0000)
    /// Set by a keyboard on the keypad's keys and the arrows.
    public static let numericPad = KeyFlags(rawValue: 0x20_0000)

    /// The flags a key carries on a real keyboard with nothing held (#107): Fn for the function keys, the arrows and the navigation
    /// keys, the keypad flag for the arrows and the keypad. A key a layer turns into another must not pass them on.
    public static func keyOwnFlags(of code: UInt16) -> KeyFlags {
        let arrows: Set<UInt16> = [123, 124, 125, 126]
        let function: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
                                     115, 119, 116, 121, 117, 114]
        let keypad: Set<UInt16> = [65, 67, 69, 71, 75, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        var flags: KeyFlags = []
        if arrows.contains(code) || function.contains(code) { flags.insert(.function) }
        if arrows.contains(code) || keypad.contains(code) { flags.insert(.numericPad) }
        return flags
    }

    /// The bit that says a given modifier key (left or right, by key code) is down, or nil for a key that is no modifier.
    /// A modifier change carries no "down" or "up": it is read from this bit.
    public static func deviceBit(forModifierCode code: UInt16) -> UInt64? {
        switch code {
        case 59: return 0x1          // left control
        case 56: return 0x2          // left shift
        case 60: return 0x4          // right shift
        case 55: return 0x8          // left command
        case 54: return 0x10         // right command
        case 58: return 0x20         // left option
        case 61: return 0x40         // right option
        case 62: return 0x2000       // right control
        case 57: return capsLock.rawValue
        case 63: return function.rawValue
        default: return nil
        }
    }

    /// The flags a keyboard shows with the modifier key `code` let go, from the flags it showed with it down: its own device bit
    /// goes, and the general bit (Shift, Command, …) goes unless the key's twin on the other side is still down. Not a modifier:
    /// unchanged.
    public func releasing(modifierCode code: UInt16) -> KeyFlags {
        guard let device = Self.deviceBit(forModifierCode: code) else { return self }
        var bits = rawValue & ~device
        let twin: UInt16? = [59: 62, 62: 59, 56: 60, 60: 56, 58: 61, 61: 58, 55: 54, 54: 55][code]
        if let general = Self.generalBit(forModifierCode: code) {
            let twinDown = twin.flatMap { Self.deviceBit(forModifierCode: $0) }.map { bits & $0 != 0 } ?? false
            if !twinDown { bits &= ~general }
        }
        return KeyFlags(rawValue: bits)
    }

    /// The flags a keyboard shows while the modifier key `code` is down and nothing else is: its own device bit and the general
    /// bit (Shift, Command, …). nil for a key that is no modifier.
    public static func flags(forModifierCode code: UInt16) -> KeyFlags? {
        guard let device = deviceBit(forModifierCode: code) else { return nil }
        return KeyFlags(rawValue: device | (generalBit(forModifierCode: code) ?? 0))
    }

    private static func generalBit(forModifierCode code: UInt16) -> UInt64? {
        switch code {
        case 59, 62: return control.rawValue
        case 56, 60: return shift.rawValue
        case 58, 61: return option.rawValue
        case 55, 54: return command.rawValue
        case 57: return capsLock.rawValue
        case 63: return function.rawValue
        default: return nil
        }
    }
}

/// One key event as the key engine sees it (ADR-0048). A value: no CoreGraphics, nothing kept after the decision. Never
/// logged, shown, recorded or reported (ADR-0015).
public struct KeyEvent: Equatable, Sendable {
    public enum Kind: Sendable { case down, up, flagsChanged }

    public var code: UInt16
    public var kind: Kind
    public var isRepeat: Bool
    public var flags: KeyFlags
    /// Seconds on a monotonic clock: when the event reached the key tap.
    public var time: TimeInterval
    /// When macOS says it happened, on the same clock (`EventTimestamp`); nil if the event carries no usable time. Only the
    /// modifier pressed alone reads it: a stalled thread gets events late and squeezed together (#110).
    public var eventTime: TimeInterval?
    /// The user's own key going on as typed, though the key engine posts it (it waited, or a tap typed it): what keeps keys
    /// back from apps (⌘Q, ADR-0060) must see it too. Not part of equality.
    public var isTyped = false

    public var typed: KeyEvent {
        var event = self
        event.isTyped = true
        return event
    }

    public static func == (a: KeyEvent, b: KeyEvent) -> Bool {
        a.code == b.code && a.kind == b.kind && a.isRepeat == b.isRepeat && a.flags == b.flags && a.time == b.time
            && a.eventTime == b.eventTime
    }

    public init(code: UInt16, kind: Kind, isRepeat: Bool = false, flags: KeyFlags = [], time: TimeInterval) {
        self.code = code
        self.kind = kind
        self.isRepeat = isRepeat
        self.flags = flags
        self.time = time
    }

    /// Whether this event puts its key down (true) or lets it up (false). nil for a modifier change of a key the engine
    /// does not know: it is never held back, paired or replaced.
    public var isDown: Bool? {
        switch kind {
        case .down: return true
        case .up: return false
        case .flagsChanged:
            guard let bit = KeyFlags.deviceBit(forModifierCode: code) else { return nil }
            return flags.rawValue & bit != 0
        }
    }

    public static func down(_ code: UInt16, at time: TimeInterval, flags: KeyFlags = [], isRepeat: Bool = false) -> KeyEvent {
        KeyEvent(code: code, kind: .down, isRepeat: isRepeat, flags: flags, time: time)
    }

    public static func up(_ code: UInt16, at time: TimeInterval, flags: KeyFlags = []) -> KeyEvent {
        KeyEvent(code: code, kind: .up, flags: flags, time: time)
    }
}

/// The time an event carries, on the clock of `KeyEvent.time` (seconds since the boot, sleep not counted). CGEvent documents
/// nanoseconds; on Apple silicon the number has also been reported in the ticks of the machine's clock, so both are read and the
/// one that lies in the near past is taken. They are a factor of about 42 apart, so both fit only just after a boot, where the
/// younger one is right. Neither fits (0 for an event made in code): nil.
public enum EventTimestamp {
    /// An event older than this is not believed: no stall of the input thread lasts so long.
    public static let longestStall: TimeInterval = 600

    public static func seconds(_ stamp: UInt64, now: TimeInterval, nanosecondsPerTick: Double) -> TimeInterval? {
        guard stamp != 0 else { return nil }
        let readings = [Double(stamp) / 1e9, Double(stamp) * nanosecondsPerTick / 1e9]
        return readings.filter { (-0.05...longestStall).contains(now - $0) }.max()
    }
}

/// What the key tap does with one event (ADR-0048): exactly one answer per event.
public enum KeyDecision: Equatable, Sendable {
    /// The event goes on as it is.
    case pass
    /// The event is stopped.
    case swallow
    /// The event is stopped and these go in its place, in this order. They may include earlier keys that waited and are
    /// now decided: the order of the typing is kept.
    case replace([KeyEvent])
    /// These go first, in this order (they may include earlier keys that waited and are now decided), then the event itself goes
    /// on: it is not stopped, so the shortcut rules still see it, but its modifier flags have `flags` added. Used while the engine
    /// holds modifiers down for the user (Hyper, Super: the system does not know of them, so a key typed meanwhile would
    /// reach the app without them). Only an engine that holds such modifiers answers this; no other answer changes.
    case passAfter([KeyEvent], flags: KeyFlags)
}
