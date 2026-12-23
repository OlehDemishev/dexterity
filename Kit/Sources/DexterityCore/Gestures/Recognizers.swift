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
    /// The touch was abandoned (a palm became of a finger, ADR-0047): nothing of it is read or goes on; `begin` starts afresh.
    func abandon()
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

/// A recognizer that measures how `fingers` fingers move (GestureArbiter rule 16): when the rules of a touch change while it
/// is undecided, it starts over at that frame, unless the touch already had more fingers.
protocol MovementRecognizer: GestureRecognizer {
    var fingers: Int { get }
}

/// A recognizer that reads where and when the fingers landed (GestureArbiter rule 16): when the rules of a touch change
/// while it is undecided, it keeps the touch's real beginning instead of starting over at the frame of the change.
protocol AnchoredRecognizer: GestureRecognizer {
    /// Goes on with what `old`, the recognizer of this gesture in the set used until now, has seen of this touch. False:
    /// `old` is no such thing (other edges, another kind).
    func takeOver(_ old: GestureRecognizer) -> Bool
    /// Newly armed in a touch too old to be replayed: what it does with the current frame as its first.
    func beginLate(at frame: TouchFrame)
}

extension AnchoredRecognizer {
    /// No part in this touch: nothing it could say now would be about how the fingers landed.
    func beginLate(at frame: TouchFrame) { abandon() }
    func takeOver(_ old: GestureRecognizer) -> Bool { false }
}

/// A recognizer whose gesture acts while it goes on (ADR-0036): possible → began → failed (over).
public protocol ContinuousGestureRecognizer: GestureRecognizer {
    /// Travel since the start, in units of a level's whole range (1 = from 0 % to 100 %); positive is
    /// more (up). 0 at the start; read while the state is `began`.
    var progress: Double { get }
    /// The arbiter's `shouldBegin` said no (no rule applies, another slide runs): fail for this session,
    /// so the touch goes on as if this recognizer had not been armed.
    func refuse()
    /// Why it is over, read once its state is no longer `began` (ADR-0044): `.lifted` when the fingers' count went
    /// down, `.interrupted` for anything else. The default is `.interrupted`: a one-finger gesture that is over
    /// without a lift was joined by another finger.
    var endReason: GestureEndReason { get }
}

public extension ContinuousGestureRecognizer {
    var endReason: GestureEndReason { .interrupted }
}

/// How a continuous gesture ended (ADR-0044). A level ignores it (it was applied as it went); a gesture that
/// picks something (switching windows, later) picks on `.lifted` and cancels on `.interrupted`.
public enum GestureEndReason: Equatable, Sendable {
    /// The fingers' count went down: the normal end. Fingers rarely leave together, so the first lift ends it.
    case lifted
    /// A finger landed, a device is gone, a reset, a reconfiguration, time going backwards, or the engine ended it
    /// (pause, a reload, sleep, quit, the watchdog).
    case interrupted
}

/// How a continuous gesture of N fingers that has begun ends by its fingers (slide, turn, spread; ADR-0044), in one
/// place so every one orders the checks the same way: a finger that was not there when it began means another
/// finger landed (`.interrupted`), whatever the count is: two fingers up and another down in one frame is no lift,
/// and a lift picks in window switching. Only then fewer fingers is the lift (`.lifted`). `nil`: the same fingers,
/// go on. No allocation.
enum FollowedFingers {
    static func end(_ frame: TouchFrame, ids: [Int], fingers: Int) -> GestureEndReason? {
        for touch in frame.touches where !ids.contains(touch.id) { return .interrupted }
        let count = frame.touches.count
        if count > fingers { return .interrupted }
        return count < fingers ? .lifted : nil
    }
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

    func copy(from other: SessionTracker) {
        startTime = other.startTime
        maxFingers = other.maxFingers
        startCentroid = other.startCentroid
        startSpread = other.startSpread
        lastCentroid = other.lastCentroid
        lastSpread = other.lastSpread
        lastTime = other.lastTime
    }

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
/// Zones (#19, #55): where the tap was is the average position of the fingers in the first frame in which
/// all N of them are down (the landing). Later frames only jitter, and on lift the fingers leave one by
/// one, so the landing is the stable moment. `invertY` is applied as in SwipeRecognizer: with it on, the
/// device's Y grows downwards and is flipped to 0 at the bottom. Edge strips follow the device's size
/// (`TapSettings.geometry`).
/// The recognizer reports the zone only as precisely as some rule needs (`zonePrecision`): with only
/// whole-trackpad rules it reports no zone, so recordings and trigger recording stay zoneless.
///
/// 1 and 2 fingers (#55, ADR-0039): the same touch is also pointing, a click, a scroll beginning, a resting
/// thumb. On top of the rules above, such a tap fires only if
/// - no finger moved more than `TapSettings.smallTapMaxMovement` from where it landed;
/// - no finger is larger than `smallTapMaxContactSize` (a palm);
/// - every finger pressed on the surface (`TouchPhase.isContact`): one that only hovered does not count;
/// - no mouse button went down while the fingers pressed (`TouchFrame.pressed`): that was a physical click;
/// - the frames carried what these checks need (phases, the button state). Recordings made before #55 do
///   not, so they never make a 1- or 2-finger tap: when in doubt, nothing fires.
/// The finger count is the most fingers down at once in the session, decided at the lift: the fingers of a
/// 3-finger tap landing one after another never make a 1- or 2-finger tap.
///
/// A physical click is never a tap, with any number of fingers (#56): a frame with a button down while a
/// finger presses, or the mouse tap saying this touch clicked (`clicked()`), fails it.
public final class TapRecognizer: AnchoredRecognizer {
    public let fingers: Int
    public let zonePrecision: TapZone.Precision
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "tap.\(fingers)" }
    public var kind: GestureKind? { .tap(fingers: fingers) }
    public var priority: Int { 30 }
    private let tracker = SessionTracker()
    private var geometry: TapSettings.Geometry

    /// 1 or 2 fingers: the extra checks above apply.
    public var isSmall: Bool { fingers <= 2 }
    /// Small taps: where each finger landed, and whether it pressed on the surface. At most `fingers + 1`
    /// entries: one more finger fails the tap.
    private var landings: [(id: Int, x: Double, y: Double, contact: Bool)] = []
    /// Small taps: some finger came without a phase.
    private var phaseUnknown = false
    /// Small taps: some frame carried the button state.
    private var buttonKnown = false
    /// Small taps: a button was already down on the touch's first frame and has not been seen up since. It
    /// belongs to something before this touch (tap to click holds the button a moment after a tap when
    /// "dragging" is on; a mouse in the other hand), not to a click of these fingers.
    private var buttonHeldFromBefore = false

    public init(fingers: Int, zonePrecision: TapZone.Precision = .none, device: TouchDevice? = nil, settings: GestureSettings) {
        self.fingers = fingers
        self.zonePrecision = zonePrecision
        self.device = device
        self.settings = settings
        geometry = settings.taps.geometry(for: device)
        landings.reserveCapacity(fingers + 1)
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        geometry = settings.taps.geometry(for: device)
        landings.removeAll(keepingCapacity: true)
        phaseUnknown = false
        buttonKnown = false
        buttonHeldFromBefore = frame.pressed == true
        tracker.begin(at: frame)
        if isSmall { checkSmall(frame) }
    }

    /// The arbiter began this touch again because its first frame was stale (rule 5). Whether a button was
    /// down before the touch is what that first frame showed: a button that went down since is a click of
    /// these fingers, however long ago the stale frame was.
    func restarted(after first: TouchFrame) {
        if first.pressed != true { buttonHeldFromBefore = false }
    }

    /// The landing position (normalized, as the device reports it): the tracker restarts its start centroid
    /// whenever more fingers land, so once all N are down it holds the centroid of the first frame with N.
    public var landing: (x: Double, y: Double) { tracker.startCentroid }

    private var landingZone: TapZone? {
        guard zonePrecision != .none else { return nil }
        let landing = tracker.startCentroid
        let y = settings.invertY ? 1 - landing.y : landing.y
        return TapZone.zone(x: landing.x, y: y, precision: zonePrecision, border: geometry.border)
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
        } else if isSmall {
            checkSmall(frame)
        } else {
            checkClick(frame)
        }
    }

    /// 3–5 fingers (#56): a physical click is no tap either, so a click rule and a tap rule for the same
    /// fingers never both fire. Only where the frame says so (a button down while a finger presses, the button
    /// not held from before the touch); frames without the button state or the phases change nothing.
    private func checkClick(_ frame: TouchFrame) {
        if frame.pressed == false { buttonHeldFromBefore = false }
        guard frame.pressed == true, !buttonHeldFromBefore else { return }
        if frame.touches.contains(where: { $0.phase?.isPressing == true }) { fail(.tapClicked) }
    }

    /// The mouse tap saw this touch click the trackpad (#56, ADR-0040): it is no tap, even if no frame showed
    /// the button down (a brisk click between two frames).
    public func clicked() {
        guard state == .possible else { return }
        fail(.tapClicked)
    }

    /// The checks of 1- and 2-finger taps on one frame (see the type's notes). Allocation-free: `landings`
    /// keeps its capacity.
    private func checkSmall(_ frame: TouchFrame) {
        guard state == .possible else { return }
        if frame.pressed != nil { buttonKnown = true }
        if frame.pressed == false { buttonHeldFromBefore = false }
        var anyPressing = false
        for touch in frame.touches {
            guard let phase = touch.phase else {
                phaseUnknown = true
                continue
            }
            if phase.isPressing { anyPressing = true }
            if let size = touch.size, size > settings.taps.smallTapMaxContactSize {
                fail(.tapTooLarge)
                return
            }
            if let index = landings.firstIndex(where: { $0.id == touch.id }) {
                if phase.isContact { landings[index].contact = true }
                let moved = geometry.distance((landings[index].x, landings[index].y), (touch.x, touch.y))
                if moved > geometry.smallTapMaxMovement {
                    fail(.tapFingerMoved(limit: geometry.smallTapMaxMovement, inMillimetres: geometry.inMillimetres))
                    return
                }
            } else {
                // A finger that landed after another one lifted: more fingers than the tap has, in all.
                guard landings.count < fingers else {
                    fail(.tooManyFingers(touched: landings.count + 1))
                    return
                }
                landings.append((touch.id, touch.x, touch.y, phase.isContact))
            }
        }
        // A button is down while any finger presses on the surface: the user clicked. A physical click needs
        // a pressing finger for as long as the button is down, so some frame shows both. (macOS's own click
        // for tap to click comes as the fingers let go, on frames where none presses any more; a button held
        // from before this touch is not its click.)
        if frame.pressed == true, anyPressing, !buttonHeldFromBefore {
            fail(.tapClicked)
        }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        if tracker.maxFingers == fingers,
           timestamp - tracker.startTime <= settings.tapMaxDuration,
           tracker.displacement(invertY: false).distance <= settings.tapMaxMovement {
            if isSmall {
                if phaseUnknown || !buttonKnown {
                    fail(.tapContactUnknown)
                    return
                }
                if landings.contains(where: { !$0.contact }) {
                    fail(.tapNoContact)
                    return
                }
            }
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

/// How far and which way N fingers have swiped: the one measurement of a swipe (`SwipeRecognizer`) and of a slide
/// (`SlideRecognizer`, #84, ADR-0044), so the slide begins on exactly the frame its swipe would be recognized.
enum SwipeMeasure {
    enum Result: Equatable {
        /// Not decided yet: fewer fingers than the count, or not moved far enough.
        case waiting
        case tooManyFingers(touched: Int)
        /// The fingers moved apart or together while moving: a pinch, not a swipe.
        case spreadChanged
        /// Between a straight and a diagonal direction (only where a diagonal of the count is armed).
        case between(offStraight: Double)
        case direction(SwipeDirection)
    }

    /// Measures the session as `tracker` has it after `frame`. With `diagonalArmed` the circle is split into
    /// eight (`SwipeSettings.sector`), otherwise into four by the larger of the normalized x and y movement, as
    /// before #58. Allocation-free.
    static func measure(_ tracker: SessionTracker, fingers: Int, frame: TouchFrame, settings: GestureSettings,
                        device: TouchDevice?, diagonalArmed: Bool) -> Result {
        if tracker.maxFingers > fingers { return .tooManyFingers(touched: tracker.maxFingers) }
        guard tracker.maxFingers == fingers, frame.touches.count == fingers else { return .waiting }
        let d = tracker.displacement(invertY: settings.invertY)
        guard d.distance >= settings.swipeMinDistance else { return .waiting }
        // A pinch also moves the centroid a little; a real swipe keeps the fingers' spread.
        if abs(tracker.spreadRatio - 1) >= settings.pinchChange(fingers: fingers) { return .spreadChanged }
        if diagonalArmed {
            let scale = device?.millimetreScale ?? (x: 1, y: 1)
            switch settings.swipes.sector(dx: d.dx * scale.x, dy: d.dy * scale.y) {
            case .direction(let found): return .direction(found)
            case .between(let off): return .between(offStraight: off)
            }
        }
        // As before #58: four sectors, nothing else changed.
        if abs(d.dx) > abs(d.dy) { return .direction(d.dx > 0 ? .right : .left) }
        return .direction(d.dy > 0 ? .up : .down)
    }
}

/// N-finger swipe: fires during the gesture, as soon as the distance threshold is crossed.
/// Only recognizes directions that have rules; a swipe in another direction fails, so it does not
/// steal the session from other recognizers.
///
/// Diagonals (#58, ADR-0041). With no diagonal among `directions`, the circle is split into four exactly as
/// before #58: by the larger of the normalized x and y movement, nothing else. With a diagonal, into eight
/// (`SwipeSettings.sector`): straight within `straightMaxAngle` of an axis, diagonal from `diagonalMinAngle`
/// off every axis, and nothing in between (`GestureMiss.swipeBetweenDirections`). Those angles are measured
/// in millimetres where the device reports its size, so a 45° movement of the hand is 45° on a wide trackpad
/// too; normalized otherwise. The distance threshold is the same in both cases.
public final class SwipeRecognizer: MovementRecognizer {
    public let fingers: Int
    public var directions: Set<SwipeDirection>
    public var settings: GestureSettings
    /// The device, for the angles of diagonals (#58); nil: normalized.
    public let device: TouchDevice?
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "swipe.\(fingers)" }
    public var kind: GestureKind? { .swipe(fingers: fingers) }
    public var priority: Int { 20 }
    private let tracker = SessionTracker()

    public init(fingers: Int, directions: Set<SwipeDirection>, settings: GestureSettings, device: TouchDevice? = nil) {
        self.fingers = fingers
        self.directions = directions
        self.settings = settings
        self.device = device
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        tracker.begin(at: frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        tracker.update(with: frame)
        switch SwipeMeasure.measure(tracker, fingers: fingers, frame: frame, settings: settings, device: device,
                                    diagonalArmed: directions.contains(where: \.isDiagonal)) {
        case .waiting:
            return
        case .tooManyFingers(let touched):
            fail(.tooManyFingers(touched: touched))
        case .spreadChanged:
            fail(.swipeSpreadChanged)
        case .between(let off):
            fail(.swipeBetweenDirections(offStraight: off, straightMax: settings.swipes.straightMaxAngle,
                                         diagonalMin: settings.swipes.diagonalMinAngle))
        case .direction(let direction):
            if directions.contains(direction) {
                state = .recognized(.trackpadSwipe(fingers: fingers, direction: direction))
            } else {
                fail(.otherDirection)
            }
        }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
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

/// The measurement of a pinch, in one place for `PinchRecognizer` (discrete) and `SpreadRecognizer` (continuous,
/// ADR-0044): a spread begins on the very frame a pinch would be recognized, by this code. `tracker` has seen the
/// frame already.
///
/// More than N fingers fail it; with N down the centre's travel of a swipe's distance fails it (`moved`); then
/// the spread's change from when the N-th finger landed, normalized, at `pinchMinRatioChange` either way.
enum PinchMeasure {
    enum Result {
        /// Nothing decided yet: fingers still landing, or the spread has not changed enough.
        case waiting
        case tooManyFingers(touched: Int)
        /// The centre moved as far as a swipe needs: never a pinch now.
        case moved
        /// The spread changed enough: the ratio of the spread now to the spread when all fingers had landed.
        case changed(ratio: Double)
    }

    static func measure(_ tracker: SessionTracker, fingers: Int, settings: GestureSettings) -> Result {
        if tracker.maxFingers > fingers { return .tooManyFingers(touched: tracker.maxFingers) }
        guard tracker.maxFingers == fingers, fingers >= 2 else { return .waiting }
        if tracker.displacement(invertY: false).distance >= settings.giveWayDistance { return .moved }
        let ratio = tracker.spreadRatio
        guard abs(ratio - 1) >= settings.pinchChange(fingers: fingers) else { return .waiting }
        return .changed(ratio: ratio)
    }
}

/// N-finger pinch: the fingers' spread changes while the centroid stays roughly in place.
public final class PinchRecognizer: MovementRecognizer {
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
        switch PinchMeasure.measure(tracker, fingers: fingers, settings: settings) {
        case .waiting:
            return
        case .tooManyFingers(let touched):
            fail(.tooManyFingers(touched: touched))
        case .moved:
            fail(.pinchMoved)
        case .changed(let ratio):
            let direction: PinchDirection = ratio < 1 ? .inward : .outward
            if directions.contains(direction) {
                state = .recognized(.trackpadPinch(fingers: fingers, direction: direction))
            } else {
                fail(.otherDirection)
            }
        }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        fail(tracker.maxFingers < fingers
            ? .tooFewFingers(touched: tracker.maxFingers)
            : .pinchTooSmall(change: abs(tracker.spreadRatio - 1), needed: settings.pinchChange(fingers: fingers)))
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}
