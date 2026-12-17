import Foundation

/// Recognizer state machine, modelled on UIGestureRecognizer (ADR-0005).
/// A recognizer lives for one touch session: first finger down → all fingers up.
public enum RecognizerState: Equatable, Sendable {
    /// Still watching; may yet recognize.
    case possible
    /// Recognized; `trigger` is what fired.
    case recognized(Trigger)
    /// A continuous gesture is under way (ADR-0036); `ContinuousGestureRecognizer.progress` follows it.
    /// It ends by going to `failed` (lift, a second finger) or when the arbiter ends the session.
    case began(Trigger)
    /// Cannot match this session any more; for a continuous gesture that had begun: it is over.
    case failed
}

/// A gesture recognizer. Implementations must be cheap: `update` runs ~100 times a second per device.
/// Discrete ones go possible → recognized or failed; continuous ones possible → began → failed
/// (`ContinuousGestureRecognizer`, ADR-0036).
public protocol GestureRecognizer: AnyObject {
    /// Stable id, e.g. "tap.4". Used for arbitration rules and in logs.
    var id: String { get }
    var state: RecognizerState { get }
    /// Lower wins when two recognizers would fire on the same frame.
    var priority: Int { get }
    func begin(at frame: TouchFrame)
    func update(with frame: TouchFrame)
    /// All fingers lifted. Discrete gestures that wait for the lift (tap) decide here.
    func end(at timestamp: Double)
    /// The gesture it watches for, for the touch visualizer (#54). nil: not shown there.
    var kind: GestureKind? { get }
    /// Why it failed in this session, said when it failed (#54); nil while it may still recognize, after it
    /// recognized, and when it was refused. Only read by the touch visualizer; recognizing never depends on it.
    var miss: GestureMiss? { get }
}

public extension GestureRecognizer {
    var kind: GestureKind? { nil }
    var miss: GestureMiss? { nil }
}

/// A recognizer whose gesture acts while it goes on (ADR-0036): possible → began → failed (over).
public protocol ContinuousGestureRecognizer: GestureRecognizer {
    /// Travel since the start, in units of a level's whole range (1 = from 0 % to 100 %); positive is
    /// more (up). 0 at the start; read while the state is `began`.
    var progress: Double { get }
    /// The arbiter's `shouldBegin` said no (no rule applies, another slide runs): fail for this session,
    /// so the touch goes on as if this recognizer had not been armed.
    func refuse()
}

/// Shared bookkeeping: how many fingers at most, and movement measured while that many were down.
final class SessionTracker {
    private(set) var startTime: Double = 0
    private(set) var maxFingers = 0
    private(set) var startCentroid = (x: 0.0, y: 0.0)
    private(set) var startSpread = 0.0
    private(set) var lastCentroid = (x: 0.0, y: 0.0)
    private(set) var lastSpread = 0.0
    private(set) var lastTime: Double = 0

    func begin(at frame: TouchFrame) {
        startTime = frame.timestamp
        maxFingers = 0
        update(with: frame)
    }

    func update(with frame: TouchFrame) {
        lastTime = frame.timestamp
        let count = frame.touches.count
        guard count > 0 else { return }
        if count > maxFingers {
            // A finger landed: measure movement from now on.
            maxFingers = count
            startCentroid = frame.centroid
            startSpread = frame.spread
        }
        if count == maxFingers {
            lastCentroid = frame.centroid
            lastSpread = frame.spread
        }
    }

    func displacement(invertY: Bool) -> (dx: Double, dy: Double, distance: Double) {
        let dx = lastCentroid.x - startCentroid.x
        var dy = lastCentroid.y - startCentroid.y
        if invertY { dy = -dy }
        return (dx, dy, (dx * dx + dy * dy).squareRoot())
    }

    var spreadRatio: Double {
        startSpread > 0.0001 ? lastSpread / startSpread : 1
    }
}

/// N-finger tap: N fingers touch briefly and lift without moving. Decides on lift.
///
/// Zones (#19): where the tap was is the average position of the fingers in the first frame in which
/// all N of them are down (the landing). Later frames only jitter, and on lift the fingers leave one by
/// one, so the landing is the stable moment. `invertY` is applied as in SwipeRecognizer: with it on, the
/// device's Y grows downwards and is flipped to 0 at the bottom.
/// The recognizer reports the zone only as precisely as some rule needs (`zonePrecision`): with only
/// whole-trackpad rules it reports no zone, so recordings and trigger recording stay zoneless.
public final class TapRecognizer: GestureRecognizer {
    public let fingers: Int
    public let zonePrecision: TapZone.Precision
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "tap.\(fingers)" }
    public var kind: GestureKind? { .tap(fingers: fingers) }
    public var priority: Int { 30 }
    private let tracker = SessionTracker()

    public init(fingers: Int, zonePrecision: TapZone.Precision = .none, settings: GestureSettings) {
        self.fingers = fingers
        self.zonePrecision = zonePrecision
        self.settings = settings
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        tracker.begin(at: frame)
    }

    /// The landing position: the tracker restarts its start centroid whenever more fingers land, so once
    /// all N are down it holds the centroid of the first frame with N fingers.
    private var landingZone: TapZone? {
        guard zonePrecision != .none else { return nil }
        let landing = tracker.startCentroid
        let y = settings.invertY ? 1 - landing.y : landing.y
        return TapZone.zone(x: landing.x, y: y, precision: zonePrecision)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        let fingersBefore = tracker.maxFingers
        tracker.update(with: frame)
        if tracker.maxFingers > fingers {
            fail(.tooManyFingers(touched: tracker.maxFingers))
        } else if frame.timestamp - tracker.startTime > settings.tapMaxDuration {
            // Not all fingers were down when the time was over: the last one is late (#54).
            fail(fingersBefore < fingers ? .tapLastFingerLate(limit: settings.tapMaxDuration)
                                         : .tapTooLong(limit: settings.tapMaxDuration))
        } else if tracker.displacement(invertY: false).distance > settings.tapMaxMovement {
            fail(.tapMoved(limit: settings.tapMaxMovement))
        }
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        if tracker.maxFingers == fingers,
           timestamp - tracker.startTime <= settings.tapMaxDuration,
           tracker.displacement(invertY: false).distance <= settings.tapMaxMovement {
            state = .recognized(.trackpadTap(fingers: fingers, zone: landingZone))
        } else if tracker.maxFingers != fingers {
            fail(tracker.maxFingers > fingers ? .tooManyFingers(touched: tracker.maxFingers)
                                              : .tooFewFingers(touched: tracker.maxFingers))
        } else if timestamp - tracker.startTime > settings.tapMaxDuration {
            fail(.tapTooLong(limit: settings.tapMaxDuration))
        } else {
            fail(.tapMoved(limit: settings.tapMaxMovement))
        }
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}

/// N-finger swipe: fires during the gesture, as soon as the distance threshold is crossed.
/// Only recognizes directions that have rules; a swipe in another direction fails, so it does not
/// steal the session from other recognizers.
public final class SwipeRecognizer: GestureRecognizer {
    public let fingers: Int
    public var directions: Set<SwipeDirection>
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "swipe.\(fingers)" }
    public var kind: GestureKind? { .swipe(fingers: fingers) }
    public var priority: Int { 20 }
    private let tracker = SessionTracker()

    public init(fingers: Int, directions: Set<SwipeDirection>, settings: GestureSettings) {
        self.fingers = fingers
        self.directions = directions
        self.settings = settings
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        tracker.begin(at: frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        tracker.update(with: frame)
        if tracker.maxFingers > fingers {
            fail(.tooManyFingers(touched: tracker.maxFingers))
            return
        }
        guard tracker.maxFingers == fingers, frame.touches.count == fingers else { return }
        let d = tracker.displacement(invertY: settings.invertY)
        guard d.distance >= settings.swipeMinDistance else { return }
        // A pinch also moves the centroid a little; a real swipe keeps the fingers' spread.
        if abs(tracker.spreadRatio - 1) >= settings.pinchMinRatioChange {
            fail(.swipeSpreadChanged)
            return
        }
        let direction: SwipeDirection
        if abs(d.dx) > abs(d.dy) {
            direction = d.dx > 0 ? .right : .left
        } else {
            direction = d.dy > 0 ? .up : .down
        }
        if directions.contains(direction) {
            state = .recognized(.trackpadSwipe(fingers: fingers, direction: direction))
        } else {
            fail(.otherDirection)
        }
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        fail(tracker.maxFingers < fingers
            ? .tooFewFingers(touched: tracker.maxFingers)
            : .swipeTooShort(moved: tracker.displacement(invertY: settings.invertY).distance, needed: settings.swipeMinDistance))
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}

/// N-finger pinch: the fingers' spread changes while the centroid stays roughly in place.
public final class PinchRecognizer: GestureRecognizer {
    public let fingers: Int
    public var directions: Set<PinchDirection>
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "pinch.\(fingers)" }
    public var kind: GestureKind? { .pinch(fingers: fingers) }
    public var priority: Int { 10 }
    private let tracker = SessionTracker()

    public init(fingers: Int, directions: Set<PinchDirection>, settings: GestureSettings) {
        self.fingers = fingers
        self.directions = directions
        self.settings = settings
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        tracker.begin(at: frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        tracker.update(with: frame)
        if tracker.maxFingers > fingers {
            fail(.tooManyFingers(touched: tracker.maxFingers))
            return
        }
        guard tracker.maxFingers == fingers, fingers >= 2 else { return }
        if tracker.displacement(invertY: false).distance >= settings.swipeMinDistance {
            fail(.pinchMoved)
            return
        }
        let ratio = tracker.spreadRatio
        guard abs(ratio - 1) >= settings.pinchMinRatioChange else { return }
        let direction: PinchDirection = ratio < 1 ? .inward : .outward
        if directions.contains(direction) {
            state = .recognized(.trackpadPinch(fingers: fingers, direction: direction))
        } else {
            fail(.otherDirection)
        }
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        fail(tracker.maxFingers < fingers
            ? .tooFewFingers(touched: tracker.maxFingers)
            : .pinchTooSmall(change: abs(tracker.spreadRatio - 1), needed: settings.pinchMinRatioChange))
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}
