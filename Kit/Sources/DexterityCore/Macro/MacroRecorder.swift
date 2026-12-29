import Foundation

/// Recording a macro (#114, ADR-0061 part 2, points 1 to 3): what the user presses and clicks between Record and Stop,
/// as the steps of a macro. Pure: given events and their times, it has no clock and reads nothing. This is the one place
/// where Dexterity writes down what a person types: in memory only, never in a log, the status or a problem report
/// (ADR-0015). When in doubt it ends, or leaves the thing out.

/// Why a recording is over.
public enum MacroRecordingEnd: Hashable, CaseIterable, Sendable {
    case stopped
    case time
    /// The macro has no room for another step.
    case full
    case paused
    case asleep
    case secureInput
    case keyboardStopped
    /// Rules or settings were saved or read again.
    case changed
    /// A trigger, a drawing or a touch recording began.
    case otherRecording
    case gestureCheck
    case cleaning
    case tapFailed
    case noPermission
    case quit
    /// The window that asked closed, another rule was chosen or the draft is gone: nobody is left to show it to.
    case dismissed

    /// What the review says about why it ended. nil: nobody sees it.
    public var message: String? {
        switch self {
        case .quit, .dismissed: return nil
        case .stopped: return Loc.string("You stopped the recording.", comment: "In the list of steps after recording a macro (keys and clicks): why the recording ended.")
        case .time: return Loc.string("The recording ended after 60 seconds.", comment: "In the list of steps after recording a macro: why it ended.")
        case .full: return Loc.string("The recording ended because the macro is full.", comment: "In the list of steps after recording a macro: why it ended. A macro has at most 200 steps.")
        case .paused: return Loc.string("The recording ended because Dexterity was paused.", comment: "In the list of steps after recording a macro: why it ended.")
        case .asleep: return Loc.string("The recording ended because the Mac or its screen went to sleep.", comment: "In the list of steps after recording a macro: why it ended. Also when another user came to the front.")
        case .secureInput: return Loc.string("The recording ended when a password field got the keyboard. Nothing typed there was recorded.", comment: "In the list of steps after recording a macro: why it ended. Use the macOS term for password fields.")
        case .keyboardStopped: return Loc.string("The recording ended because the keyboard module stopped.", comment: "In the list of steps after recording a macro: why it ended.")
        case .changed: return Loc.string("The recording ended because rules or settings changed.", comment: "In the list of steps after recording a macro: why it ended.")
        case .otherRecording: return Loc.string("The recording ended because another recording started.", comment: "In the list of steps after recording a macro: why it ended.")
        case .gestureCheck: return Loc.string("The recording ended because the gesture check started.", comment: "In the list of steps after recording a macro: why it ended.")
        case .cleaning: return Loc.string("The recording ended because the Mac was locked for cleaning.", comment: "In the list of steps after recording a macro: why it ended.")
        case .tapFailed: return Loc.string("The recording ended because macOS stopped sending keys and clicks to Dexterity.", comment: "In the list of steps after recording a macro: why it ended.")
        case .noPermission: return Loc.string("The recording ended because Dexterity lost the permission to control the Mac.", comment: "In the list of steps after recording a macro: why it ended: Dexterity no longer has the Accessibility permission.")
        }
    }
}

/// What happened during a recording and is not among its steps: counted, so the list can say so.
public struct MacroLeftOut: Hashable, Sendable {
    public var drags = 0
    public var modifiedClicks = 0
    public var otherButtons = 0
    /// Media keys, and keys pressed with Fn that a macro cannot press again.
    public var specialKeys = 0
    public var repeats = 0
    /// Clicks from the front window when there was none or it did not answer (or a place out of all limits).
    public var unplaced = 0
    /// Keys and clicks in an app where Dexterity is switched off.
    public var excluded = 0

    public init() {}

    public var isEmpty: Bool { self == MacroLeftOut() }

    /// One plain sentence for each kind that happened.
    public var sentences: [String] {
        var result: [String] = []
        if drags > 0 {
            result.append(Loc.format("%lld drags or held buttons", drags, comment: "After recording a macro, under “Left out”: how many times the pointer was dragged with a button down."))
        }
        if modifiedClicks > 0 {
            result.append(Loc.format("%lld clicks with ⌘, ⌥, ⌃ or ⇧ held", modifiedClicks, comment: "After recording a macro, under “Left out”: how many clicks had a modifier key held."))
        }
        if otherButtons > 0 {
            result.append(Loc.format("%lld clicks of other mouse buttons", otherButtons, comment: "After recording a macro, under “Left out”: how many clicks of buttons other than left, right and middle."))
        }
        if specialKeys > 0 {
            result.append(Loc.format("%lld media or Fn keys", specialKeys, comment: "After recording a macro, under “Left out”: presses of media keys (volume, brightness, play) or of keys with Fn (Globe) held."))
        }
        if repeats > 0 {
            result.append(Loc.format("%lld repeats of a held key", repeats, comment: "After recording a macro, under “Left out”: a key held down repeats; only its first press is a step."))
        }
        if unplaced > 0 {
            result.append(Loc.format("%lld clicks with no window to count the place from", unplaced, comment: "After recording a macro, under “Left out”: clicks whose place could not be worked out."))
        }
        if excluded > 0 {
            result.append(Loc.format("%lld keys or clicks in apps where Dexterity is off", excluded, comment: "After recording a macro, under “Left out”: apps the user excluded from Dexterity."))
        }
        return result
    }
}

/// What a recording made.
public struct MacroRecording: Hashable, Sendable {
    public var steps: [MacroStep]
    public var origin: MacroOrigin
    public var leftOut: MacroLeftOut
    public var end: MacroRecordingEnd

    public init(steps: [MacroStep] = [], origin: MacroOrigin = .window, leftOut: MacroLeftOut = MacroLeftOut(),
                end: MacroRecordingEnd = .stopped) {
        self.steps = steps
        self.origin = origin
        self.leftOut = leftOut
        self.end = end
    }
}

/// How far a recording is, for the sign.
public struct MacroRecordingProgress: Codable, Hashable, Sendable {
    public var seconds: TimeInterval
    public var steps: Int

    public init(seconds: TimeInterval, steps: Int) {
        self.seconds = seconds
        self.steps = steps
    }
}

/// The sign on every screen: shown before a recording takes anything down, closed by every end.
public enum MacroSignState: Hashable, Sendable {
    case open(number: Int)
    case closed
}

/// Where the sign is, so that a click on it (Stop) is never a step. `frames` in global points with the origin at the top
/// left of the main display.
public struct MacroSignShown: Hashable, Sendable {
    public var windows: Set<Int>
    public var frames: [CGRect]

    public init(windows: Set<Int> = [], frames: [CGRect] = []) {
        self.windows = windows
        self.frames = frames
    }

    public func covers(_ point: CGPoint) -> Bool { frames.contains { $0.contains(point) } }
}

/// A recording ended and this is what it made: delivered to the app once, with the number its start answered.
public struct MacroRecordingFinished: Hashable, Sendable {
    public var number: Int
    public var recording: MacroRecording

    public init(number: Int, recording: MacroRecording) {
        self.number = number
        self.recording = recording
    }
}

public struct MacroRecorder: Sendable {
    public static let maxSeconds = 60.0
    /// A shorter gap than this between two keys or clicks is no pause: the player leaves a gap of its own, and typing
    /// is not slowed to the speed it was typed with.
    public static let minPause = 0.25
    /// The pointer moved farther than this with the button down: a drag, not a click.
    public static let dragDistance = 4.0
    /// The second click of a double click lands within this.
    public static let doubleClickDistance = 5.0

    private struct Entry: Sendable {
        enum Kind: Sendable {
            case key(KeyCombo)
            /// `origin` nil: the front window is still being asked.
            case click(button: MouseKeyButton, point: CGPoint, origin: CGPoint?, count: Int)
        }
        var id: Int
        var kind: Kind
        var app: String
        /// Where the pointer was at it.
        var pointer: CGPoint?
        /// The press that began it, and the latest press of it (a double click's second).
        var began: TimeInterval
        var pressed: TimeInterval
    }

    /// A button that is down.
    private struct Held: Sendable {
        var button: Int
        var point: CGPoint
        var id: Int
        /// The count before this press, for a double click that turns into a drag. 0: the press made the step.
        var earlier: Int
    }

    public let origin: MacroOrigin
    /// At most this many steps, pauses among them.
    public let room: Int
    public let startedAt: TimeInterval
    public private(set) var end: MacroRecordingEnd?
    private var entries: [Entry] = []
    private var held: [Held] = []
    private var leftOut = MacroLeftOut()
    private var nextID = 0

    public init(origin: MacroOrigin, room: Int, startedAt: TimeInterval) {
        self.origin = origin
        self.room = max(0, min(room, Macro.maxSteps))
        self.startedAt = startedAt
        if self.room == 0 { end = .full }
    }

    public var isOver: Bool { end != nil }

    /// Steps so far, pauses among them.
    public var stepCount: Int {
        var count = 0
        var previous: TimeInterval?
        for entry in entries {
            if let previous, Self.pause(from: previous, to: entry.began) != nil { count += 1 }
            count += 1
            previous = entry.pressed
        }
        return count
    }

    public func progress(now: TimeInterval) -> MacroRecordingProgress {
        MacroRecordingProgress(seconds: max(0, min(now - startedAt, Self.maxSeconds)), steps: stepCount)
    }

    /// The first reason stays.
    public mutating func finish(_ reason: MacroRecordingEnd) {
        if end == nil { end = reason }
    }

    /// Looks at the time. True while the recording goes on.
    @discardableResult
    public mutating func check(now: TimeInterval) -> Bool {
        if now - startedAt >= Self.maxSeconds { finish(.time) }
        return end == nil
    }

    // MARK: - Keys

    /// A key going down. `app`: the app in front; nil (unknown) makes nothing.
    public mutating func key(_ combo: KeyCombo, isRepeat: Bool, app: String?, pointer: CGPoint?, time: TimeInterval) {
        guard check(now: time), let app, Self.isApp(app) else { return }
        if isRepeat {
            leftOut.repeats += 1
            return
        }
        if add(.key(combo), app: app, pointer: pointer, time: time) != nil { fullCheck() }
    }

    /// A media key, or a key with Fn that would not be the same key without it.
    public mutating func specialKey(isRepeat: Bool, time: TimeInterval) {
        guard check(now: time) else { return }
        if isRepeat { leftOut.repeats += 1 } else { leftOut.specialKeys += 1 }
    }

    /// A key or a click in an app where Dexterity is switched off.
    public mutating func excluded(time: TimeInterval) {
        guard check(now: time) else { return }
        leftOut.excluded += 1
    }

    // MARK: - The mouse

    /// A button going down: `number` 0 left, 1 right, 2 middle. `clickState`: the system's count of clicks in a row.
    /// Returns the id of a step whose front window must be asked (`resolve`); nil: nothing to ask.
    public mutating func buttonDown(_ number: Int, at point: CGPoint, modified: Bool, clickState: Int, app: String?,
                                    time: TimeInterval) -> Int? {
        guard check(now: time), let app, Self.isApp(app) else { return nil }
        // A button that never came up: its release was not seen.
        if let index = held.firstIndex(where: { $0.button == number }) { drop(held.remove(at: index)) }
        guard let button = Self.button(number) else {
            leftOut.otherButtons += 1
            return nil
        }
        if modified {
            leftOut.modifiedClicks += 1
            return nil
        }
        // The system counts the clicks in a row. The app in front may have changed between them: the first click brought it there.
        if clickState > 1, clickState <= Macro.maxClickCount, let last = entries.last,
           case .click(let lastButton, let lastPoint, let lastOrigin, let count) = last.kind, lastButton == button,
           count == clickState - 1, !held.contains(where: { $0.id == last.id }),
           Self.distance(lastPoint, point) <= Self.doubleClickDistance {
            entries[entries.count - 1].kind = .click(button: button, point: lastPoint, origin: lastOrigin, count: clickState)
            entries[entries.count - 1].pressed = time
            held.append(Held(button: number, point: point, id: last.id, earlier: count))
            return nil
        }
        let known: CGPoint?
        switch origin {
        case .screen: known = .zero
        // Worked out at the end, from the first step that stands.
        case .pointer: known = .zero
        case .window: known = nil
        }
        guard let id = add(.click(button: button, point: point, origin: known, count: 1), app: app, pointer: point,
                           time: time) else {
            return nil
        }
        held.append(Held(button: number, point: point, id: id, earlier: 0))
        return origin == .window ? id : nil
    }

    public mutating func dragged(_ number: Int, to point: CGPoint) {
        guard end == nil, let index = held.firstIndex(where: { $0.button == number }),
              Self.distance(held[index].point, point) > Self.dragDistance else { return }
        drop(held.remove(at: index))
        fullCheck()
    }

    public mutating func buttonUp(_ number: Int, at point: CGPoint, time: TimeInterval) {
        guard check(now: time), let index = held.firstIndex(where: { $0.button == number }) else { return }
        let press = held.remove(at: index)
        if Self.distance(press.point, point) > Self.dragDistance { drop(press) }
        fullCheck()
    }

    /// What the front window of a click's app answered: its top left corner, or nil if there is none or it did not
    /// answer. Also after the end: the question was asked at the press.
    public mutating func resolve(_ id: Int, origin corner: CGPoint?) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              case .click(let button, let point, nil, let count) = entries[index].kind else { return }
        guard let corner else {
            held.removeAll { $0.id == id }
            entries.remove(at: index)
            leftOut.unplaced += 1
            return
        }
        entries[index].kind = .click(button: button, point: point, origin: corner, count: count)
    }

    // MARK: - The result

    /// The steps as they are now. A click whose button never came up, and one whose window has not answered, is left
    /// out: never a guessed place. Always storable, or empty.
    public func result() -> MacroRecording {
        var steps: [MacroStep] = []
        var left = leftOut
        var previous: TimeInterval?
        // For places counted from the pointer: where it was at the first step that stands. What was left out before it (a drag)
        // is not played, so it does not count.
        var pointerStart: CGPoint?
        for entry in entries {
            if let press = held.first(where: { $0.id == entry.id }), press.earlier == 0 {
                left.drags += 1
                continue
            }
            if pointerStart == nil { pointerStart = entry.pointer }
            let step: MacroStep
            switch entry.kind {
            case .key(let combo):
                step = .key(combo: combo, app: entry.app)
            case .click(let button, let point, let corner, let count):
                guard let corner = origin == .pointer ? pointerStart ?? point : corner else {
                    left.unplaced += 1
                    continue
                }
                // Held again for a second click that was never let go: the first one stands.
                let earlier = held.first(where: { $0.id == entry.id })?.earlier
                step = .click(MacroClick(button: button, x: (point.x - corner.x).rounded(), y: (point.y - corner.y).rounded(),
                                         count: earlier ?? count, app: entry.app))
                guard step.isStorable else {
                    left.unplaced += 1
                    continue
                }
            }
            if let previous, let seconds = Self.pause(from: previous, to: entry.began) {
                steps.append(.pause(seconds: seconds))
            }
            steps.append(step)
            previous = entry.pressed
        }
        // Never more than the room, whatever happened.
        if steps.count > room { steps = Array(steps.prefix(room)) }
        while steps.last?.isPause == true { steps.removeLast() }
        return MacroRecording(steps: steps, origin: origin, leftOut: left, end: end ?? .stopped)
    }

    // MARK: - Inside

    private mutating func add(_ kind: Entry.Kind, app: String, pointer: CGPoint?, time: TimeInterval) -> Int? {
        let count = stepCount
        let needed = entries.last.map { Self.pause(from: $0.pressed, to: time) == nil ? 1 : 2 } ?? 1
        guard count + needed <= room else {
            finish(.full)
            return nil
        }
        nextID += 1
        entries.append(Entry(id: nextID, kind: kind, app: app, pointer: pointer, began: time, pressed: time))
        return nextID
    }

    /// Ends when nothing more fits; not while a button is down, so its release is still seen.
    private mutating func fullCheck() {
        if held.isEmpty, stepCount >= room { finish(.full) }
    }

    /// The press was no click after all.
    private mutating func drop(_ press: Held) {
        leftOut.drags += 1
        guard let index = entries.firstIndex(where: { $0.id == press.id }),
              case .click(let button, let point, let corner, _) = entries[index].kind else { return }
        if press.earlier == 0 {
            entries.remove(at: index)
        } else {
            entries[index].kind = .click(button: button, point: point, origin: corner, count: press.earlier)
        }
    }

    private static func pause(from: TimeInterval, to: TimeInterval) -> Double? {
        let gap = to - from
        guard gap.isFinite, gap >= minPause else { return nil }
        return min((gap * 10).rounded() / 10, Macro.maxPause)
    }

    private static func isApp(_ app: String) -> Bool { !app.isEmpty && app.unicodeScalars.count <= Macro.maxAppLength }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(a.x - b.x), dy = Double(a.y - b.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    private static func button(_ number: Int) -> MouseKeyButton? {
        switch number {
        case 0: return .left
        case 1: return .right
        case 2: return .middle
        default: return nil
        }
    }
}
