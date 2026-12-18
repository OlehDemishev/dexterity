import Foundation

/// Rotations (#59, ADR-0042). The one place for their thresholds; `GestureSettings.rotate`. Not written to
/// config.json: tuned on recordings, in code.
///
/// The spread limit and the two-finger ratio were set from the first real rotations, turning pinches and pointing
/// beside a resting thumb (#82); the other values are still guesses, checked against the real fixtures (taps, swipes, scrolls, resting hands, rotations and
/// pinches on a Magic Trackpad). The numbers measured on the fixtures are in ADR-0042.
public struct RotateSettings: Hashable, Sendable {
    /// Degrees the fingers must turn around their centre, from where they were when all had landed.
    public var minTurn: Double
    /// The turn must move the fingers around the centre at least this many times as far as the centre itself
    /// has moved (arc length at the fingers' mean radius ÷ the centre's travel, both in millimetres where the
    /// device reports its size). A rotation turns in place; a scroll whose fingers drift along an arc moves the
    /// centre two to four times as far as the turn moves the fingers.
    public var minArcToTravel: Double
    /// ... with two fingers. One of them resting while the other moves beside it (a thumb at rest, the index
    /// finger pointing) gives about 1.0 (θ/2 ÷ sin(θ/2) along a circle: 1.01 at 25°, 1.2 only at 118°; along a line at
    /// most 1.1 before the spread limit ends it), so two fingers need more: both have to move. The real
    /// rotations pass it within the first degrees after `minTurn` and go on to 2.6 and more (ADR-0042, #82).
    /// Above two fingers, one at rest does not look like a turn, and whole hands turn while they travel.
    public var minArcToTravelTwoFingers: Double
    /// The fingers' spread (mean distance from the centre, in millimetres where known) may change by
    /// less than this fraction; as much and it is no rotation. At a pinch's `GestureSettings.pinchMinRatioChange`, so a
    /// clean pinch fails the rotation as the pinch is recognized. Real rotations draw the fingers together
    /// while they turn (ADR-0042, #82).
    public var maxSpreadChange: Double
    /// Fingers closer to their centre than this, on average, turn nothing: their angle is mostly jitter.
    /// Millimetres where the device reports its size.
    public var minRadiusMM: Double
    /// ... and as a fraction of the trackpad where it does not.
    public var minRadiusNormalized: Double

    public init(
        minTurn: Double = 25,
        minArcToTravel: Double = 0.7,
        minArcToTravelTwoFingers: Double = 1.2,
        maxSpreadChange: Double = 0.35,
        minRadiusMM: Double = 5,
        minRadiusNormalized: Double = 0.04
    ) {
        self.minTurn = minTurn
        self.minArcToTravel = minArcToTravel
        self.minArcToTravelTwoFingers = minArcToTravelTwoFingers
        self.maxSpreadChange = maxSpreadChange
        self.minRadiusMM = minRadiusMM
        self.minRadiusNormalized = minRadiusNormalized
    }

    /// The angle in radians that turns the vectors `from` into the vectors `to` best (least squares), each
    /// vector a finger's position relative to its frame's centre: `atan2(Σ from × to, Σ from · to)`. Every
    /// finger counts with the square of its distance from the centre, so a finger near the centre, whose
    /// angle is mostly jitter, hardly counts, and one exactly at the centre not at all. Fingers in any order:
    /// the caller pairs them by id. Positive is counterclockwise with y pointing up. Within (-π, π]; summing
    /// the turns of consecutive frames unwraps it.
    static func turn(cross: Double, dot: Double) -> Double {
        atan2(cross, dot)
    }
}

/// N fingers turn around their common centre (#59, ADR-0042). Discrete: fires during the gesture, once, when
/// the turn passes `RotateSettings.minTurn`, like a swipe or a pinch.
///
/// - **Measuring.** From the first frame with all N fingers down, every frame with the same N fingers (paired by
///   id) adds the least-squares turn from the frame before (`RotateSettings.turn`): positions relative to each
///   frame's own centre, so moving the whole hand turns nothing, and in millimetres where the device reports
///   its size, so a circle on a wide trackpad is a circle. Summing frame by frame unwraps the angle across
///   ±180°. A frame whose fingers are on average closer to the centre than `minRadius` adds nothing and is
///   not measured from: the next turn counts from the last frame that was far enough.
/// - **Fails** (and never fires in this touch): more than N fingers; one of the N lifts or is replaced
///   (`rotateTooSmall`, with the turn so far); the centre moves `GestureSettings.swipeMinDistance`, measured as
///   the swipe and the pinch measure it (normalized), so a rotation is never recognized on the frame a swipe
///   or an edge swipe is; the spread changes by `maxSpreadChange` (a pinch); a click of the trackpad
///   (`clicked()`); at the lift, if it has not fired.
/// - **Fires** on the first frame on which the turn is at least `minTurn` and the arc it moved the fingers
///   is at least `minArcToTravel` (two fingers: `minArcToTravelTwoFingers`) times the centre's travel; in the armed direction, or fails (`otherDirection`).
///   A turn past `minTurn` while the centre had moved too much does not fail yet: the turn may still grow.
public final class RotateRecognizer: GestureRecognizer {
    public let fingers: Int
    public var directions: Set<RotateDirection>
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "rotate.\(fingers)" }
    public var kind: GestureKind? { .rotate(fingers: fingers) }
    /// After the pinch (10), before the edge swipe (15), the swipe (20) and the tap (30): GestureArbiter rule 11.
    public var priority: Int { 12 }

    private let tracker = SessionTracker()
    private var scale: (x: Double, y: Double)
    /// The fingers of the reference frame (the last one far enough from its centre to have an angle), in scaled
    /// units with y up, and their centre. At most `fingers` entries; empty until there is such a frame.
    private var previous: [(id: Int, x: Double, y: Double)] = []
    private var previousCentre = (x: 0.0, y: 0.0)
    /// The centre and spread when all N fingers had landed (scaled).
    private var startCentre = (x: 0.0, y: 0.0)
    private var startSpread = 0.0
    /// All N fingers are down and measured from.
    private var measuring = false
    /// Radians since all N fingers landed; positive is counterclockwise.
    public private(set) var turn = 0.0
    /// The largest turn so far, in degrees (for the miss at the lift).
    private var largestTurn = 0.0
    /// The turn passed `minTurn` while the centre had moved too far: degrees and the centre's travel (scaled).
    private var turnedWhileMoving: (degrees: Double, travel: Double)?

    public init(fingers: Int, directions: Set<RotateDirection>, device: TouchDevice? = nil, settings: GestureSettings) {
        self.fingers = fingers
        self.directions = directions
        self.device = device
        self.settings = settings
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        previous.reserveCapacity(fingers)
    }

    /// Whether distances are millimetres (the device reports its size).
    private var inMillimetres: Bool { scale.x > 1 }
    private var minRadius: Double {
        inMillimetres ? settings.rotate.minRadiusMM : settings.rotate.minRadiusNormalized
    }
    private var turnedDegrees: Double { abs(turn) * 180 / .pi }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        previous.removeAll(keepingCapacity: true)
        measuring = false
        turn = 0
        largestTurn = 0
        turnedWhileMoving = nil
        tracker.begin(at: frame)
        check(frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        tracker.update(with: frame)
        check(frame)
    }

    /// A finger's position in scaled units with y up (after `invertY`).
    private func point(_ touch: TouchPoint) -> (x: Double, y: Double) {
        (touch.x * scale.x, (settings.invertY ? 1 - touch.y : touch.y) * scale.y)
    }

    /// Centre, mean distance from it and mean squared distance of a frame's fingers, scaled. No allocation.
    private func measure(_ frame: TouchFrame) -> (centre: (x: Double, y: Double), spread: Double, meanSquare: Double) {
        var cx = 0.0, cy = 0.0
        for touch in frame.touches {
            let p = point(touch)
            cx += p.x
            cy += p.y
        }
        let n = Double(frame.touches.count)
        cx /= n
        cy /= n
        var spread = 0.0, square = 0.0
        for touch in frame.touches {
            let p = point(touch)
            let dx = p.x - cx, dy = p.y - cy
            let r2 = dx * dx + dy * dy
            square += r2
            spread += r2.squareRoot()
        }
        return ((cx, cy), spread / n, square / n)
    }

    private func check(_ frame: TouchFrame) {
        guard state == .possible else { return }
        if tracker.maxFingers > fingers {
            fail(.tooManyFingers(touched: tracker.maxFingers))
            return
        }
        guard tracker.maxFingers == fingers else { return }
        guard frame.touches.count == fingers else {
            // One of the N fingers lifted: the rotation, if any, is over before it was one.
            fail(unfinished())
            return
        }
        let now = measure(frame)
        guard measuring else {
            // All N fingers are down: measure from here.
            measuring = true
            startCentre = now.centre
            startSpread = now.spread
            // The reference for the first turn, unless the fingers are too close to their centre to have an angle.
            if now.meanSquare.squareRoot() >= minRadius { remember(frame, centre: now.centre) }
            return
        }
        let travel = hypot(now.centre.x - startCentre.x, now.centre.y - startCentre.y)
        // The centre moved as far as a swipe needs, measured as the swipe measures it: never a rotation now,
        // so a rotation and a swipe are never recognized on the same frame.
        if tracker.displacement(invertY: false).distance >= settings.swipeMinDistance {
            fail(.rotateCentreMoved(turned: turnedDegrees, movedMM: inMillimetres ? travel : nil))
            return
        }
        let change = startSpread > 1e-9 ? abs(now.spread / startSpread - 1) : 0
        if change >= settings.rotate.maxSpreadChange {
            fail(.rotateSpreadChanged(change: change, limit: settings.rotate.maxSpreadChange))
            return
        }
        // The least-squares turn from the reference (the last frame whose fingers were far enough from their
        // centre; none yet if they landed closer), fingers paired by id.
        var cross = 0.0, dot = 0.0
        for touch in frame.touches where !previous.isEmpty {
            guard let index = previous.firstIndex(where: { $0.id == touch.id }) else {
                // A finger lifted and another landed between two frames: not the same fingers turning.
                fail(unfinished())
                return
            }
            let a = (x: previous[index].x - previousCentre.x, y: previous[index].y - previousCentre.y)
            let p = point(touch)
            let b = (x: p.x - now.centre.x, y: p.y - now.centre.y)
            cross += a.x * b.y - a.y * b.x
            dot += a.x * b.x + a.y * b.y
        }
        let radius = now.meanSquare.squareRoot()
        // A frame whose fingers are too close to their centre adds nothing and is no reference either: measured
        // from it, the way back would count as a turn, and jitter would add up to a rotation.
        if radius >= minRadius {
            if !previous.isEmpty { turn += RotateSettings.turn(cross: cross, dot: dot) }
            remember(frame, centre: now.centre)
        }
        let degrees = turnedDegrees
        largestTurn = max(largestTurn, degrees)
        guard degrees >= settings.rotate.minTurn else { return }
        let arc = abs(turn) * radius
        let ratio = fingers == 2 ? settings.rotate.minArcToTravelTwoFingers : settings.rotate.minArcToTravel
        guard arc >= ratio * travel else {
            turnedWhileMoving = (degrees, travel)
            return
        }
        let direction: RotateDirection = turn > 0 ? .counterclockwise : .clockwise
        if directions.contains(direction) {
            state = .recognized(.trackpadRotate(fingers: fingers, direction: direction))
        } else {
            fail(.otherDirection)
        }
    }

    /// Keeps this frame's fingers as the frame before the next one, in place.
    private func remember(_ frame: TouchFrame, centre: (x: Double, y: Double)) {
        previous.removeAll(keepingCapacity: true)
        for touch in frame.touches {
            let p = point(touch)
            previous.append((touch.id, p.x, p.y))
        }
        previousCentre = centre
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        fail(tracker.maxFingers < fingers ? .tooFewFingers(touched: tracker.maxFingers) : unfinished())
    }

    /// Why a touch of all N fingers that ends now was no rotation: it turned enough while its centre moved too
    /// far, or it turned too little. The same whether all fingers lift at once or one lifts first.
    private func unfinished() -> GestureMiss {
        if let moving = turnedWhileMoving {
            return .rotateCentreMoved(turned: moving.degrees, movedMM: inMillimetres ? moving.travel : nil)
        }
        return .rotateTooSmall(turned: largestTurn, needed: settings.rotate.minTurn)
    }

    /// The mouse tap saw these fingers click the trackpad (#56): a click and a drag, not a rotation.
    public func clicked() {
        guard state == .possible else { return }
        fail(.rotateClicked)
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}
