import Foundation

/// 2-5 fingers turn around their centre, like a knob, and a level follows the turn (#86, ADR-0044). Continuous.
///
/// - It **begins on the very frame the rotation of that finger count would be recognized**, by the same
///   measurement (`RotateMeasure`, shared with `RotateRecognizer`, ADR-0042): the turn has reached `minTurn` with
///   the arc at least `minArcToTravel` times the centre's travel (two fingers: `minArcToTravelTwoFingers`), the
///   spread within its limit, the centre not as far as a swipe. Either direction begins it. Anything else fails it
///   for the session, and the rotation recognizer of the count (priority 12) goes on as if the turn had not been
///   armed.
/// - Priority 11: on that frame the turn is asked first (`shouldBegin`, GestureArbiter rule 7). Refused, it fails
///   and the rotation, recognized on the same frame, fires. After the pinch (10): a pinch decides first, as it
///   does for a rotation.
/// - After the start the measure is freed: the centre's travel and the spread are ignored. `progress` is the turn
///   since the start in units of the full range (`ContinuousSettings.turnFullRangeDegrees`), clockwise positive,
///   unwrapped past 180 degrees. A frame whose fingers are closer to their centre than the minimum radius adds
///   nothing and is no reference.
/// - Only the fingers end it: fewer of them ends it as `.lifted`, more, or another finger in the place of one
///   (the angle would jump), as `.interrupted`.
public final class TurnRecognizer: ContinuousGestureRecognizer, MovementRecognizer {
    public let fingers: Int
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var progress: Double = 0
    public private(set) var miss: GestureMiss?
    public private(set) var endReason: GestureEndReason = .interrupted
    public var id: String { "turn.\(fingers)" }
    public var kind: GestureKind? { .turn(fingers: fingers) }
    /// After the pinch (10), before the rotation (12): both are decided on the same frame, and the turn asks first.
    public var priority: Int { 11 }

    private let tracker = SessionTracker()
    private var measure: RotateMeasure
    /// `measure.turn` (radians, counterclockwise positive) when the turn began.
    private var origin = 0.0
    /// The fingers it began with.
    private var ids: [Int] = []

    public init(fingers: Int, device: TouchDevice? = nil, settings: GestureSettings) {
        self.fingers = fingers
        self.device = device
        self.settings = settings
        measure = RotateMeasure(fingers: fingers, device: device)
        ids.reserveCapacity(5)
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        progress = 0
        miss = nil
        endReason = .interrupted
        ids.removeAll(keepingCapacity: true)
        measure.reset(device: device)
        tracker.begin(at: frame)
        check(frame)
    }

    public func update(with frame: TouchFrame) {
        switch state {
        case .possible:
            tracker.update(with: frame)
            check(frame)
        case .began:
            if let reason = FollowedFingers.end(frame, ids: ids, fingers: fingers) {
                endReason = reason
                state = .failed
                return
            }
            guard measure.follow(frame, settings: settings) else {
                endReason = .interrupted
                state = .failed
                return
            }
            progress = -(measure.turn - origin) * 180 / .pi / settings.continuous.turnFullRangeDegrees
        case .recognized, .failed:
            return
        }
    }

    private func check(_ frame: TouchFrame) {
        guard state == .possible else { return }
        switch measure.measure(tracker, frame: frame, settings: settings) {
        case .waiting:
            return
        case .tooManyFingers(let touched):
            fail(.tooManyFingers(touched: touched))
        case .lost:
            fail(measure.unfinished(settings))
        case .centreMoved(let turned, let movedMM):
            fail(.rotateCentreMoved(turned: turned, movedMM: movedMM))
        case .spreadChanged(let change):
            fail(.rotateSpreadChanged(change: change, limit: settings.rotate.maxSpreadChange))
        case .turned:
            origin = measure.turn
            ids.removeAll(keepingCapacity: true)
            for touch in frame.touches { ids.append(touch.id) }
            progress = 0
            state = .began(.trackpadTurn(fingers: fingers))
        }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        // Lifted before the start; after a start the turn is simply over.
        if state == .possible {
            fail(tracker.maxFingers < fingers ? .tooFewFingers(touched: tracker.maxFingers) : measure.unfinished(settings))
        } else {
            if state != .failed { endReason = .lifted }
            state = .failed
        }
    }

    /// The mouse tap saw these fingers click the trackpad (#56): a click and a drag, not a turn. Only before it began.
    public func clicked() {
        guard state == .possible else { return }
        fail(.rotateClicked)
    }

    public func refuse() {
        state = .failed
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}
