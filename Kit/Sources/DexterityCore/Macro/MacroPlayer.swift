import Foundation

/// Why a macro stopped before its end, or did not start (ADR-0061 part 2, point 5). When in doubt, it stops.
public enum MacroStop: Hashable, CaseIterable, Sendable {
    /// A key or a click of the user's, or a gesture that follows the fingers.
    case userInput
    case otherApp
    case paused
    case asleep
    case secureInput
    case keyboardStopped
    case rulesChanged
    case recording
    case cleaning
    case ownWindow
    case quit
    case noPermission
    case noWindow
    case offScreen
    case cannotPost
    /// A snippet is being inserted.
    case snippet
    /// Another gesture holds the pointer or switches windows or apps.
    case slide

    /// What the user is told: why, never what was typed or where. nil: nothing is said (Quit).
    public var message: String? {
        switch self {
        case .quit: return nil
        case .userInput: return Loc.string("The macro stopped: you pressed a key or clicked.", comment: "Shown on screen when a macro (recorded or hand-made steps of keys and clicks that Dexterity plays) stopped before its end, or did not start.")
        case .otherApp: return Loc.string("The macro stopped: another app is in front.", comment: "Shown on screen when a macro stopped before its end, or did not start.")
        case .paused: return Loc.string("The macro stopped: Dexterity was paused.", comment: "Shown on screen when a macro stopped before its end, or did not start.")
        case .asleep: return Loc.string("The macro stopped: the Mac or its screen went to sleep.", comment: "Shown on screen when a macro stopped before its end. Also when another user came to the front.")
        case .secureInput: return Loc.string("The macro stopped: a password field or Secure Input is active.", comment: "Shown on screen when a macro stopped before its end, or did not start. Use the macOS term for password fields.")
        case .keyboardStopped: return Loc.string("The macro stopped: the keyboard module is not running.", comment: "Shown on screen when a macro stopped before its end, or did not start.")
        case .rulesChanged: return Loc.string("The macro stopped: the rules or settings changed.", comment: "Shown on screen when a macro stopped before its end, or did not start.")
        case .recording: return Loc.string("The macro stopped: a recording started.", comment: "Shown on screen when a macro stopped because the user began to record a trigger or a shape.")
        case .cleaning: return Loc.string("The macro stopped: the Mac was locked for cleaning.", comment: "Shown on screen when a macro stopped because the lock for cleaning the keyboard began.")
        case .ownWindow: return Loc.string("The macro stopped: a Dexterity window or menu is in front.", comment: "Shown on screen when a macro stopped before its end, or did not start.")
        case .noPermission: return Loc.string("The macro stopped: Dexterity lost the permission to control the Mac.", comment: "Shown on screen when a macro stopped before its end, or did not start: Dexterity no longer has the Accessibility permission.")
        case .noWindow: return Loc.string("The macro stopped: there is no window to place a click in.", comment: "Shown on screen when a macro stopped before a click placed from the front window.")
        case .offScreen: return Loc.string("The macro stopped: a click’s place is on no screen.", comment: "Shown on screen when a macro stopped before a click whose place is outside every display.")
        case .cannotPost: return Loc.string("The macro stopped: a key or a click could not be sent.", comment: "Shown on screen when a macro stopped before its end.")
        case .snippet: return Loc.string("The macro did not start: a snippet is being inserted.", comment: "Shown on screen when a macro was not started because Dexterity was inserting a saved text (snippet).")
        case .slide: return Loc.string("The macro did not start: another gesture is under way.", comment: "Shown on screen when a macro was not started because a slide was still changing a level or switching windows.")
        }
    }
}

/// Plays a macro as a state machine: given the time and the app in front, it says what to post next, how long to wait,
/// or that it is over. It has no clock and posts nothing.
public struct MacroPlayer: Sendable {
    /// Left between two keys or clicks, so apps can follow, also with no pause between them.
    public static let stepGap = 0.05
    /// How long a step waits for its app to be in front (a macro may itself switch the app).
    public static let appWait = 2.0
    /// How soon to look again while waiting for the app.
    public static let appPoll = 0.02

    public enum Command: Equatable, Sendable {
        /// Call again after this many seconds (or sooner).
        case wait(TimeInterval)
        /// Post this key, whole. `app`: the app it is for.
        case press(KeyCombo, app: String?)
        /// Find the place and click, whole.
        case click(MacroClick)
        case finished
        case stopped(MacroStop)
    }

    private let steps: [MacroStep]
    private let gap: TimeInterval
    private let appWait: TimeInterval
    private var index = 0
    private var holdUntil: TimeInterval?
    private var waitingSince: TimeInterval?
    /// A key or a click was just asked for: the gap begins at the next call, after it was posted.
    private var posted = false
    private var stop: MacroStop?

    public init(_ macro: Macro, gap: TimeInterval = MacroPlayer.stepGap, appWait: TimeInterval = MacroPlayer.appWait) {
        steps = macro.steps
        self.gap = gap
        self.appWait = appWait
    }

    /// Whether a step for `app` may go to `front`. Unknown in front means no.
    public static func accepts(app: String?, front: String?) -> Bool {
        guard let front else { return false }
        return app == nil || app == front
    }

    /// The first reason stays. Nothing is asked for afterwards.
    public mutating func stop(_ reason: MacroStop) {
        if stop == nil { stop = reason }
    }

    public mutating func next(now: TimeInterval, front: String?) -> Command {
        if let stop { return .stopped(stop) }
        if posted {
            posted = false
            // After the last step there is nothing to leave a gap before: it is over, and nothing can stop it any more.
            if index < steps.count { holdUntil = now + gap }
        }
        if let until = holdUntil {
            if now < until { return .wait(until - now) }
            holdUntil = nil
        }
        guard index < steps.count else { return .finished }
        let step = steps[index]
        if case .pause(let seconds) = step {
            index += 1
            holdUntil = now + seconds
            return .wait(seconds)
        }
        guard Self.accepts(app: step.app, front: front) else {
            let since = waitingSince ?? now
            waitingSince = since
            if now - since >= appWait {
                stop = .otherApp
                return .stopped(.otherApp)
            }
            return .wait(min(Self.appPoll, since + appWait - now))
        }
        waitingSince = nil
        index += 1
        posted = true
        switch step {
        case .key(let combo, let app): return .press(combo, app: app)
        case .click(let click): return .click(click)
        case .pause: return .wait(0)
        }
    }
}

/// Notices a click of the user's while a macro plays, without an event tap: from the system's count of button-downs and
/// the time since the last one. Both counts include the macro's own clicks, so those are told (`own`).
public struct MacroClickWatch: Sendable {
    /// A button-down this much later than the macro's last click is not its own.
    public static let margin = 0.1

    private let base: Int
    private var own = 0
    private var lastOwn: TimeInterval

    public init(count: Int, now: TimeInterval) {
        base = count
        lastOwn = now
    }

    /// The macro posted `downs` button-downs, done at `now`.
    public mutating func posted(_ downs: Int, at now: TimeInterval) {
        own += downs
        lastOwn = now
    }

    /// `count`: button-downs so far; `secondsSince`: since the last one. More than the macro posted, or one well after its
    /// last click, is the user's. The count alone could be late by a moment and the time alone cannot see a click right
    /// after one of the macro's, so both are asked.
    public func userClicked(count: Int, secondsSince: TimeInterval, now: TimeInterval) -> Bool {
        count - base > own || secondsSince < now - lastOwn - Self.margin
    }
}

/// Where a click lands: its place from the origin, on a display. nil: on none.
public enum MacroPlace {
    public static func point(_ click: MacroClick, origin: CGPoint, screens: [CGRect]) -> CGPoint? {
        let point = CGPoint(x: origin.x + CGFloat(click.x), y: origin.y + CGFloat(click.y))
        return screens.contains { $0.contains(point) } ? point : nil
    }
}
