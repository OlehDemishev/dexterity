import Foundation

/// The cleaning lock (#112, ADR-0060 point 3): the keyboard, and if wanted the trackpad and mouse, do nothing for a while.
///
/// A setting of the keyboard module (option `cleaningLock`, lenient JSON, no schema change). `CleaningLock` below is the whole
/// decision about an event: given events and times it says what to swallow and when the lock is over. It has no clock
/// (`nextDeadline` says when `timeUp` has work). A lock that does not end is the worst bug there could be: when in doubt, it
/// ends. Nothing it sees is stored beyond the set of keys whose release is still to be swallowed, and nothing is logged, shown,
/// recorded or reported (ADR-0015).

/// What the screens show while the lock runs.
public enum CleaningScreen: String, Codable, CaseIterable, Sendable {
    /// Black on every screen.
    case black
    /// A small sign on the active screen; the rest stays visible.
    case sign

    public init(from decoder: Decoder) throws {
        self = CleaningScreen(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .black
    }
}

public struct CleaningLockSettings: Codable, Hashable, Sendable {
    public static let optionKey = "cleaningLock"
    /// Minutes.
    public static let timeRange: ClosedRange<Double> = 0.5...10
    public static let defaultTime = 2.0

    /// How long the lock lasts at most, in minutes.
    public var minutes: Double
    /// The trackpad and mouse are locked too.
    public var locksPointer: Bool
    public var screen: CleaningScreen

    public init(minutes: Double = defaultTime, locksPointer: Bool = false, screen: CleaningScreen = .black) {
        self.minutes = minutes.isFinite ? min(max(minutes, Self.timeRange.lowerBound), Self.timeRange.upperBound) : Self.defaultTime
        self.locksPointer = locksPointer
        self.screen = screen
    }

    public var duration: TimeInterval { minutes * 60 }

    private enum CodingKeys: String, CodingKey { case minutes, locksPointer, screen }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(minutes: (try? c.decodeIfPresent(Double.self, forKey: .minutes)) ?? Self.defaultTime,
                  locksPointer: (try? c.decodeIfPresent(Bool.self, forKey: .locksPointer)) ?? false,
                  screen: (try? c.decodeIfPresent(CleaningScreen.self, forKey: .screen)) ?? .black)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(CleaningLockSettings.self, from: Data($0.utf8)) }
            ?? CleaningLockSettings()
    }

    /// Writes the option. The defaults leave no option, as a file that never had it.
    public func write(into settings: inout ModuleSettings) {
        if self == CleaningLockSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    /// The settings as a file would give them back.
    public var normalized: CleaningLockSettings {
        CleaningLockSettings(minutes: minutes, locksPointer: locksPointer, screen: screen)
    }
}

/// Why a lock is over.
public enum CleaningEnd: String, CaseIterable, Sendable {
    case time
    case commandKeys
    case button
    case pause
    case sleep
    case screensSleep
    case sessionInactive
    case secureInput
    case tapDisabled
    /// The keyboard module or its key tap stopped.
    case stopped
    case settingsChanged
    case accessibility
    case quit

    /// Whether events may have been missed around this end, so that no release may be kept back afterwards: a release without its
    /// press is harmless, a release that never arrives is a stuck key.
    public var mayBeBlind: Bool {
        switch self {
        case .time, .commandKeys, .button, .pause, .settingsChanged: return false
        case .sleep, .screensSleep, .sessionInactive, .secureInput, .tapDisabled, .stopped, .accessibility, .quit: return true
        }
    }
}

/// A button or scroll of the trackpad or mouse. The pointer moving is none of them: it is never held.
public enum CleaningPointerEvent: Equatable, Sendable {
    case down(Int)
    case up(Int)
    case dragged(Int)
    case scrolled
}

/// What becomes of a key event.
public enum CleaningVerdict: Equatable, Sendable {
    case swallow
    /// The event goes on; `clearing` are the codes of modifier keys whose press was swallowed, so their flags must not show on it.
    case pass(clearing: [UInt16] = [])
}

/// The machine. One thread at a time.
///
/// - While locked every fresh press, repeat and modifier press is swallowed. A release is swallowed exactly when its press
///   was: a key that was down before the lock comes up as ever, and a swallowed key's release is swallowed also after the lock
///   has ended, unless that end may have been blind (`CleaningEnd.mayBeBlind`).
/// - Past the deadline nothing new is swallowed: every entry point looks at the time first.
/// - Both ⌘ keys and nothing else for 3 seconds end it; any other key or modifier starts the 3 seconds over.
public struct CleaningLock: Sendable {
    public static let commandHoldTime: TimeInterval = 3
    static let capsLockCode: UInt16 = 57
    /// The device bits of the left and right Command keys.
    private static let bothCommands: UInt64 = 0x8 | 0x10
    private static let otherModifiers = KeyFlags([.shift, .control, .option, .function])

    public private(set) var deadline: TimeInterval?
    public private(set) var locksPointer = false
    /// Since when both ⌘ keys, and nothing else, have been held.
    private var commandsSince: TimeInterval?
    /// Keys (not modifiers) pressed during the lock and not let go.
    private var keysDown: Set<UInt16> = []
    /// Keys and modifiers whose press was swallowed and whose release is still to come.
    private var swallowedKeys: Set<UInt16> = []
    private var swallowedButtons: Set<Int> = []

    public init() {}

    public var isLocked: Bool { deadline != nil }
    /// A release is still to be swallowed, so the tap must go on seeing releases.
    public var owesKeyUps: Bool { !swallowedKeys.isEmpty }
    /// When `timeUp` has work next.
    public var nextDeadline: TimeInterval? {
        guard let deadline else { return nil }
        return commandsSince.map { min(deadline, $0 + Self.commandHoldTime) } ?? deadline
    }

    public func timeLeft(now: TimeInterval) -> TimeInterval {
        deadline.map { max(0, $0 - now) } ?? 0
    }

    /// How far the two ⌘ keys are, 0 to 1.
    public func commandProgress(now: TimeInterval) -> Double {
        guard isLocked, let commandsSince else { return 0 }
        return min(1, max(0, (now - commandsSince) / Self.commandHoldTime))
    }

    /// The deadline is fixed here, once.
    public mutating func start(now: TimeInterval, duration: TimeInterval, locksPointer: Bool) {
        let duration = duration.isFinite ? max(0, min(duration, CleaningLockSettings.timeRange.upperBound * 60)) : 0
        deadline = now + duration
        self.locksPointer = locksPointer
        commandsSince = nil
        keysDown = []
    }

    /// Ends the lock if its time is up or the two ⌘ keys were held long enough.
    public mutating func timeUp(now: TimeInterval) -> CleaningEnd? {
        guard let deadline else { return nil }
        if now >= deadline {
            end(.time)
            return .time
        }
        if let commandsSince, now >= commandsSince + Self.commandHoldTime {
            end(.commandKeys)
            return .commandKeys
        }
        return nil
    }

    /// Every end. Safe to call when not locked (a blind end then still forgets the releases owed).
    @discardableResult
    public mutating func end(_ reason: CleaningEnd) -> Bool {
        let was = isLocked
        deadline = nil
        commandsSince = nil
        keysDown = []
        locksPointer = false
        // The pointer's tap goes with the lock, so it never sees their release: kept here, it would be taken from a later lock's.
        swallowedButtons = []
        if reason.mayBeBlind { swallowedKeys = [] }
        return was
    }

    /// A key down, up or modifier change of the user. `ended`: the time was found to be up as the event arrived.
    public mutating func key(_ event: KeyEvent, now: TimeInterval) -> (verdict: CleaningVerdict, ended: CleaningEnd?) {
        let ended = timeUp(now: now)
        let code = event.code
        var verdict: CleaningVerdict
        if event.kind == .flagsChanged {
            verdict = modifier(event)
        } else if event.kind == .up {
            keysDown.remove(code)
            verdict = swallowedKeys.remove(code) != nil ? .swallow : .pass()
        } else if event.isRepeat {
            // A repeat belongs to its press: swallowed with it, also after the end.
            verdict = isLocked || swallowedKeys.contains(code) ? .swallow : .pass()
        } else if isLocked {
            swallowedKeys.insert(code)
            keysDown.insert(code)
            verdict = .swallow
        } else {
            // A new press: whatever was owed for this key was missed.
            swallowedKeys.remove(code)
            verdict = .pass()
        }
        if isLocked {
            // Any key or modifier starts the three seconds over; they run while both ⌘ keys and nothing else are held.
            // An arrow or F-key carries Fn by itself.
            let flags = event.kind == .flagsChanged ? event.flags : event.flags.subtracting(KeyFlags.keyOwnFlags(of: code))
            let both = flags.rawValue & Self.bothCommands == Self.bothCommands
            commandsSince = both && flags.isDisjoint(with: Self.otherModifiers) && keysDown.isEmpty ? now : nil
        }
        if case .pass = verdict {
            // Only those that show on this event: a flag some program set without saying which key is left alone.
            let hidden = swallowedKeys.filter { held in
                held != code && KeyFlags.deviceBit(forModifierCode: held).map { event.flags.rawValue & $0 != 0 } == true
            }
            if !hidden.isEmpty { verdict = .pass(clearing: hidden.sorted()) }
        }
        return (verdict, ended)
    }

    private mutating func modifier(_ event: KeyEvent) -> CleaningVerdict {
        let code = event.code
        // Caps Lock only switches (its "up" is the light going out), and a key nobody knows has no release to pair.
        guard code != Self.capsLockCode, let down = event.isDown else { return isLocked ? .swallow : .pass() }
        if !down { return swallowedKeys.remove(code) != nil ? .swallow : .pass() }
        if isLocked {
            swallowedKeys.insert(code)
            return .swallow
        }
        swallowedKeys.remove(code)
        return .pass()
    }

    /// A button or scroll of the trackpad or mouse.
    public mutating func pointer(_ event: CleaningPointerEvent, now: TimeInterval) -> (swallow: Bool, ended: CleaningEnd?) {
        let ended = timeUp(now: now)
        let takes = isLocked && locksPointer
        switch event {
        case .down(let button):
            if takes {
                swallowedButtons.insert(button)
            } else {
                swallowedButtons.remove(button)
            }
            return (takes, ended)
        case .up(let button):
            return (swallowedButtons.remove(button) != nil, ended)
        case .dragged, .scrolled:
            return (takes, ended)
        }
    }
}

/// What the windows of the lock are to show.
public struct CleaningScreenInfo: Equatable, Sendable {
    public var screen: CleaningScreen
    /// Then there is no button: nothing could press it.
    public var locksPointer: Bool
    /// How long it will last, in seconds.
    public var duration: TimeInterval

    public init(screen: CleaningScreen, locksPointer: Bool, duration: TimeInterval) {
        self.screen = screen
        self.locksPointer = locksPointer
        self.duration = duration
    }
}

public enum CleaningScreenState: Equatable, Sendable {
    case open(CleaningScreenInfo)
    case closed
}

/// The running lock, as its window shows it.
public struct CleaningProgress: Codable, Hashable, Sendable {
    /// Changes with every lock.
    public var session: Int
    public var secondsLeft: TimeInterval
    /// Both ⌘ keys, 0 to 1.
    public var commandProgress: Double

    public init(session: Int, secondsLeft: TimeInterval, commandProgress: Double) {
        self.session = session
        self.secondsLeft = secondsLeft
        self.commandProgress = commandProgress
    }
}

/// What `getCleaningLock` answers: the section of Settings and the running lock.
public struct CleaningLockState: Codable, Hashable, Sendable {
    public var settings: CleaningLockSettings
    public var moduleRunning: Bool
    /// nil while nothing is locked.
    public var running: CleaningProgress?

    public init(settings: CleaningLockSettings, moduleRunning: Bool, running: CleaningProgress? = nil) {
        self.settings = settings
        self.moduleRunning = moduleRunning
        self.running = running
    }
}
