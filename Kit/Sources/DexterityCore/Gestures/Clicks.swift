import Foundation

// Clicks and Force Clicks of the trackpad (#56, ADR-0040). The pure part: which fingers pressed when the button
// went down (`ClickTouchTracker`), which clicks may keep back the normal click (`ClickSuppression`), and how a
// press's down, drags, pressure and up are paired (`ClickPresses`). The engine's mouse event tap and the
// trackpad module feed them on the input thread; nothing here posts, swallows or reads an event itself.

/// The thresholds of clicks (#56). Not written to config.json; first guesses until recordings of clicks exist
/// (ADR-0040).
public struct ClickSettings: Hashable, Sendable {
    /// The newest frame of a trackpad whose fingers press may be at most this old (seconds, by the input
    /// thread's clock) when the button goes down. While fingers are down a trackpad sends a frame every ~15 ms,
    /// so an older one means the frames stopped: the fingers are unknown, and the click is left alone.
    public var frameMaxAge: Double
    /// How far the pointer may move between a click's down and up (points) for its rule to fire at the up. A
    /// press that moves farther is a drag (selecting text, moving a window): it stays a drag and fires nothing.
    public var dragDistance: Double
    /// While a press is held, how often the button state is looked at, so a press whose up was never seen
    /// (the tap was off for a moment) does not stay open (`ClickPresses.expire`).
    public var watchdogInterval: Double

    public init(frameMaxAge: Double = 0.1, dragDistance: Double = 6, watchdogInterval: Double = 0.5) {
        self.frameMaxAge = frameMaxAge
        self.dragDistance = dragDistance
        self.watchdogInterval = watchdogInterval
    }
}

/// Which clicks may keep back the normal click (ADR-0040): every click with two to five fingers, and a click
/// with one finger only in one of the four corners. A one-finger click anywhere else is how everybody clicks
/// all day; a rule that swallowed it on the whole trackpad, a part, a quarter or a whole edge would take
/// clicking away (and the bottom edge is where a trackpad with a hinge clicks most easily). The editor refuses
/// such a rule; the engine ignores the suppression if a file has it anyway (`Rule.suppressesNormalClick`).
public enum ClickSuppression {
    public static func allows(fingers: Int, zone: TapZone?) -> Bool {
        switch fingers {
        case 2...5: return true
        case 1: return zone?.named.isCorner == true
        default: return false
        }
    }
}

extension Trigger {
    /// The fingers of a click or Force Click; nil for other triggers.
    public var clickFingers: Int? {
        switch self {
        case .trackpadClick(let n, _), .trackpadForceClick(let n, _): return n
        default: return nil
        }
    }
}

extension TapZone {
    /// One of the four corners.
    public var isCorner: Bool {
        switch self {
        case .topLeftCorner, .topRightCorner, .bottomLeftCorner, .bottomRightCorner: return true
        default: return false
        }
    }
}

/// Where the fingers pressed when a button went down: one trackpad, how many fingers press on it, their centre.
public struct ClickTouch: Hashable, Sendable {
    public var device: TouchDevice?
    /// Fingers pressing (`TouchPhase.isPressing`) in the newest frame.
    public var fingers: Int
    /// Centre of the pressing fingers, normalized as the device reports it (0…1, y as reported).
    public var x: Double
    public var y: Double

    public init(device: TouchDevice?, fingers: Int, x: Double, y: Double) {
        self.device = device
        self.fingers = fingers
        self.x = x
        self.y = y
    }

    /// The click trigger, its zone as precise as `precision` (the most precise zone a click rule with this
    /// many fingers uses), measured as taps are (`invertY`, the device's edge strips).
    public func trigger(precision: TapZone.Precision, settings: GestureSettings) -> Trigger {
        let yUp = settings.invertY ? 1 - y : y
        let border = settings.taps.geometry(for: device).border
        return .trackpadClick(fingers: fingers, zone: TapZone.zone(x: x, y: yUp, precision: precision, border: border))
    }
}

/// What the trackpads showed when a button went down.
public enum ClickTouchReading: Hashable, Sendable {
    /// One trackpad had fingers pressing on it, in a fresh frame.
    case pressed(ClickTouch)
    /// No trackpad had a finger pressing on it: tap to click (its click comes as the fingers let go), a
    /// click of another mouse, or a click Dexterity posted. Not a click of the trackpad.
    case noFingerPressing
    /// Dexterity cannot tell which fingers pressed: the newest frame of a trackpad with fingers on it is
    /// stale, the frames say nothing about whether fingers press (a device without phases), or two trackpads
    /// had fingers pressing at once.
    case unknown

    public var touch: ClickTouch? {
        if case .pressed(let touch) = self { return touch }
        return nil
    }
}

/// Keeps, per device, what the newest frame showed, so that a button going down can be matched to fingers
/// (ADR-0040). Fed every frame on the input thread before the touch sessions see it; asked on the same thread
/// by the mouse tap, so there is no lock and no frame is ever waited for. Times come from one clock, the
/// caller's (`now`), not from the frames: a frame's own timestamp can be stale after an idle trackpad (#4).
///
/// A Magic Mouse never counts: its surface is under the fingers all the time (#63).
///
/// Not thread-safe: the input thread only (ADR-0006).
public final class ClickTouchTracker {
    private struct Newest {
        var device: TouchDevice?
        var receivedAt: Double
        var pressing: Int
        var x: Double
        var y: Double
        /// Some finger of the frame came without a phase.
        var phaseUnknown: Bool
        /// The frame had fingers (pressing or not).
        var touching: Bool
    }

    private var newest: [Int?: Newest] = [:]

    public init() {}

    /// Notes one frame of `device`, received at `now`.
    public func observe(_ frame: TouchFrame, device: TouchDevice?, at now: Double) {
        if device?.kind == .magicMouse {
            newest[frame.device] = nil
            return
        }
        guard !frame.touches.isEmpty else {
            newest[frame.device] = nil
            return
        }
        var pressing = 0, x = 0.0, y = 0.0, unknown = false
        for touch in frame.touches {
            guard let phase = touch.phase else {
                unknown = true
                continue
            }
            if phase.isPressing {
                pressing += 1
                x += touch.x
                y += touch.y
            }
        }
        if pressing > 0 {
            x /= Double(pressing)
            y /= Double(pressing)
        }
        newest[frame.device] = Newest(device: device, receivedAt: now, pressing: pressing, x: x, y: y,
                                      phaseUnknown: unknown, touching: true)
    }

    /// Devices that are gone take what they showed with them.
    public func keepDevices(_ present: Set<Int>) {
        newest = newest.filter { key, _ in key.map(present.contains) ?? true }
    }

    /// Forgets every device's frames (the module stops, the streams restart).
    public func reset() {
        newest.removeAll()
    }

    /// What the trackpads showed at `now`. A device whose newest frame had fingers but is older than `maxAge`
    /// makes it `.unknown`: its fingers may have changed since.
    public func reading(at now: Double, maxAge: Double) -> ClickTouchReading {
        var found: ClickTouch?
        var unsure = false
        for (_, state) in newest where state.touching {
            if now - state.receivedAt > maxAge || state.receivedAt > now {
                unsure = true
                continue
            }
            if state.pressing == 0 {
                // A finger without a phase may be the one pressing.
                if state.phaseUnknown { unsure = true }
                continue
            }
            if state.phaseUnknown || found != nil {
                unsure = true
                continue
            }
            found = ClickTouch(device: state.device, fingers: state.pressing, x: state.x, y: state.y)
        }
        if unsure { return .unknown }
        if let found { return .pressed(found) }
        return .noFingerPressing
    }
}

/// A mouse button whose clicks the trackpad makes: the left one, and the right one for a secondary click
/// (two fingers, or a corner, as set in Trackpad settings).
public enum ClickButton: Int, CaseIterable, Hashable, Sendable {
    case left, right
}

/// What the engine decided for a click when its button went down (ADR-0040).
public enum ClickPlan: Hashable, Sendable {
    /// Not Dexterity's: the click goes on and nothing fires at the up (no rule, paused, not a trackpad, …).
    case pass
    /// The click goes on; at the up, unless it became a drag, the trigger fires as any trigger does.
    case passAndFireAtUp
    /// The rule ran at the down; the click is kept back: its down, its drags and its up are swallowed.
    case swallowed
}

/// The presses of the mouse buttons as the mouse tap sees them, so that a swallowed down always has its up
/// swallowed and a down that went on always has its up go on (ADR-0040). Every down starts its button's
/// press over, so a press whose up was lost can never decide about a later one.
///
/// Decided at the down, never later: a press that is let through stays let through, whatever happens before
/// its up (rules reload, Dexterity pauses, the module stops), and a swallowed one stays swallowed.
///
/// Not thread-safe: the input thread only (ADR-0006).
public final class ClickPresses {
    public struct Press: Hashable, Sendable {
        public var plan: ClickPlan
        /// The click trigger of the press; nil when it was no click of the trackpad (`ClickTouchReading`).
        public var trigger: Trigger?
        /// The trackpad that was pressed (`TouchDevice.id`), if known.
        public var device: Int?
        /// Where the pointer was at the down (global points).
        public var x: Double
        public var y: Double
        /// The trackpad pressed on into a Force Click during this press, and a rule took it.
        public var forceClickRan = false
        /// The second pressure stage was reached during this press (fires the Force Click once).
        public var forceReached = false
    }

    public private(set) var presses: [ClickButton: Press] = [:]
    public var settings: ClickSettings

    public init(settings: ClickSettings = ClickSettings()) {
        self.settings = settings
    }

    /// Whether any swallowed press waits for its up: the tap must stay until it comes.
    public var holdsSwallowedPress: Bool {
        presses.values.contains { $0.plan == .swallowed }
    }

    public var isIdle: Bool { presses.isEmpty }

    /// A button went down. `plan` is the engine's decision for this click (asked once, here). Returns whether
    /// to swallow the down.
    @discardableResult
    public func down(_ button: ClickButton, trigger: Trigger?, plan: ClickPlan, x: Double, y: Double,
                     device: Int? = nil) -> Bool {
        presses[button] = Press(plan: plan, trigger: trigger, device: device, x: x, y: y)
        return plan == .swallowed
    }

    /// The pointer moved with the button down. Swallowed with a swallowed press, so the app never sees a drag
    /// without its down.
    public func dragged(_ button: ClickButton) -> Bool {
        presses[button]?.plan == .swallowed
    }

    /// The trackpad's pressure stage changed (`stage` 2: a Force Click). Returns the Force Click trigger once
    /// per press: only for a left press of the trackpad that was let through (a swallowed press belongs to its
    /// click rule). Never swallows anything.
    public func pressure(stage: Int) -> Trigger? {
        guard stage >= 2, var press = presses[.left], !press.forceReached, press.plan != .swallowed,
              case .trackpadClick(let fingers, let zone)? = press.trigger else { return nil }
        press.forceReached = true
        presses[.left] = press
        return .trackpadForceClick(fingers: fingers, zone: zone)
    }

    /// A rule took the Force Click of the left press: its click rule does not fire at the up as well.
    public func forceClickRan() {
        presses[.left]?.forceClickRan = true
    }

    /// The button went up. Swallowed exactly when its down was; `fire` is the click trigger to fire now (a
    /// press let through with a rule for it that did not move like a drag and was no Force Click). An up
    /// without a press (its down came before the tap, or was lost) goes on and fires nothing.
    public func up(_ button: ClickButton, x: Double, y: Double) -> (swallow: Bool, fire: Trigger?) {
        guard let press = presses.removeValue(forKey: button) else { return (false, nil) }
        switch press.plan {
        case .swallowed:
            return (true, nil)
        case .pass:
            return (false, nil)
        case .passAndFireAtUp:
            let dx = x - press.x, dy = y - press.y
            let dragged = (dx * dx + dy * dy).squareRoot() > settings.dragDistance
            return (false, dragged || press.forceClickRan ? nil : press.trigger)
        }
    }

    /// Whether the press of `button` that went on became a drag by now, for the touch visualizer.
    public func movedLikeADrag(_ button: ClickButton, x: Double, y: Double) -> Bool {
        guard let press = presses[button] else { return false }
        let dx = x - press.x, dy = y - press.y
        return (dx * dx + dy * dy).squareRoot() > settings.dragDistance
    }

    /// The watchdog (ADR-0040): presses whose button is up by now lost their up (the tap was off for a moment)
    /// and are closed, firing nothing. Returns the buttons closed.
    @discardableResult
    public func expire(isDown: (ClickButton) -> Bool) -> [ClickButton] {
        let lost = presses.keys.filter { !isDown($0) }.sorted { $0.rawValue < $1.rawValue }
        for button in lost { presses[button] = nil }
        return lost
    }
}

/// Whether a Force Click can happen on this Mac now (#56), for the rule editor.
public enum ForceClickAvailability: String, Codable, Hashable, Sendable {
    /// A trackpad with Force Touch is connected and Force Click is on.
    case available
    /// No trackpad connected now reports Force Touch (the built-in ones before Force Touch, the first Magic
    /// Trackpad): a Force Click rule never fires on them.
    case noForceTouchTrackpad
    /// "Force Click and haptic feedback" is off in Trackpad settings: no trackpad makes a Force Click.
    case turnedOff

    /// From the devices present and the Trackpad setting (`ForceSuppressed`, nil if unknown). A device that
    /// does not say whether it has Force Touch counts as having it: the editor warns only when it is sure.
    public static func decide(devices: [TouchDevice], forceSuppressed: Bool?) -> ForceClickAvailability {
        if forceSuppressed == true { return .turnedOff }
        let trackpads = devices.filter { $0.kind != .magicMouse }
        if !trackpads.isEmpty, trackpads.allSatisfy({ $0.forceTouch == false }) { return .noForceTouchTrackpad }
        return .available
    }

    /// Why a Force Click rule cannot fire, for the rule editor; nil when it can.
    public var problem: String? {
        switch self {
        case .available:
            return nil
        case .noForceTouchTrackpad:
            return Loc.string("No trackpad connected now has Force Touch, so this rule cannot run until one is connected.", comment: "Warning in the rule editor for a Force Click rule: the trackpads connected (an older built-in one, the first Magic Trackpad) cannot make a Force Click. Use the macOS terms Force Touch and Force Click.")
        case .turnedOff:
            return Loc.string("Force Click and haptic feedback is off in Trackpad settings, so this rule cannot run.", comment: "Warning in the rule editor for a Force Click rule. “Force Click and haptic feedback” is the name of the setting in System Settings → Trackpad: use the macOS name.")
        }
    }
}
