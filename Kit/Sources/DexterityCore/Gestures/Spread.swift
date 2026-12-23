import Foundation

/// 2-5 fingers move apart or together and a level follows the spread (#91, ADR-0044). Continuous.
///
/// - It **begins on the very frame the pinch of that finger count would be recognized**, by the same
///   measurement (`PinchMeasure`, shared with `PinchRecognizer`): the spread has changed by
///   `pinchMinRatioChange` either way with the centre not as far as a swipe. Anything else fails it for the
///   session, and the pinch recognizer of the count (priority 10) goes on as if the spread had not been armed.
/// - **One condition more than the pinch**: a touch that was already recognizable as a rotation is never a spread
///   (found with real recordings: some 2-finger rotations go on and draw the fingers together by 35 % long after
///   the rotation was recognized, and a pinch armed alone fires on them). Until it begins, the recognizer also feeds
///   a `RotateMeasure` of its finger count (the rotation's own, shared, no copy); once that says `.turned` on a frame
///   before the spread would begin, the spread fails (`spreadAfterRotation`). The rotation's other answers
///   (centre moved, spread changed, lost) only mean "no rotation" and never fail the spread; after one of them
///   the rotation is not asked again, as the rotation recognizer has failed for good there. On the same frame
///   both would happen, the spread wins, as its priority says. An armed pinch is untouched and still fires.
/// - Priority 9: on that frame the spread is asked first (`shouldBegin`, GestureArbiter rule 7). Refused, it
///   fails and the pinch, recognized on the same frame, fires.
/// - After the start the measure is freed: the centre's travel and the turning are ignored. `progress` is
///   `ln(spread / spread at the start) / ln(full range ratio)` (a doubling is the full range, apart is more), so
///   what the fingers did before the start changes nothing. The spread is the mean distance of the fingers from
///   their centre in millimetres where the device reports its size (as the turn measures): the pinch's own
///   normalized measure stretches with the trackpad's shape, so fingers that only turn would change it. A frame whose spread is at or near zero, or is not
///   a number, adds nothing: the progress stays where it was.
/// - Only the fingers end it: fewer of them ends it as `.lifted`; more, or another finger in the place of one
///   (the spread would jump), as `.interrupted`.
/// - It holds nothing: no pointer, no key. A frame does arithmetic over at most five fingers and allocates nothing.
public final class SpreadRecognizer: ContinuousGestureRecognizer, MovementRecognizer {
    public let fingers: Int
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var progress: Double = 0
    public private(set) var miss: GestureMiss?
    public private(set) var endReason: GestureEndReason = .interrupted
    public var id: String { "spread.\(fingers)" }
    public var kind: GestureKind? { .spread(fingers: fingers) }
    /// Before the pinch (10): both are decided on the same frame, and the spread asks first.
    public var priority: Int { 9 }

    /// A spread below this is no spread: fingers that close are jitter, not a shape, and the logarithm of a vanishing
    /// number is a jump. A millimetre (mean distance from the centre; real fingers are never nearer than five), or a
    /// hundredth of the trackpad where its size is unknown.
    static let minSpreadMM = 1.0
    static let minSpreadNormalized = 0.01

    private let tracker = SessionTracker()
    private let scale: (x: Double, y: Double)
    private let minSpread: Double
    /// The rotation's measurement of the same touch (see above), and whether it has said `.turned` already, or
    /// failed for good.
    private var rotation: RotateMeasure
    private var rotated = false
    private var rotationOver = false
    /// The ids of the fingers when the spread began (room for five, reserved once).
    private var ids: [Int] = []
    /// The spread when it began (millimetres, or normalized where the device's size is unknown).
    private var origin = 0.0

    /// Mean distance of the frame's fingers from their centre in the unit of `scale`. No allocation; NaN if a
    /// coordinate is not a number.
    private func measuredSpread(_ frame: TouchFrame) -> Double {
        var cx = 0.0, cy = 0.0
        for touch in frame.touches {
            cx += touch.x * scale.x
            cy += touch.y * scale.y
        }
        let n = Double(frame.touches.count)
        guard n > 1 else { return 0 }
        cx /= n
        cy /= n
        var total = 0.0
        for touch in frame.touches {
            let dx = touch.x * scale.x - cx, dy = touch.y * scale.y - cy
            total += (dx * dx + dy * dy).squareRoot()
        }
        return total / n
    }

    public init(fingers: Int, device: TouchDevice? = nil, settings: GestureSettings) {
        self.fingers = fingers
        self.device = device
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        // Millimetres where the device reports a size (the rule `millimetreScale` itself follows).
        let reportsSize = (device?.width ?? 0) > 1 && (device?.height ?? 0) > 1
        minSpread = reportsSize ? Self.minSpreadMM : Self.minSpreadNormalized
        rotation = RotateMeasure(fingers: fingers, device: device)
        self.settings = settings
        ids.reserveCapacity(5)
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        progress = 0
        miss = nil
        endReason = .interrupted
        ids.removeAll(keepingCapacity: true)
        rotation.reset(device: device)
        rotated = false
        rotationOver = false
        tracker.begin(at: frame)
    }

    public func update(with frame: TouchFrame) {
        switch state {
        case .possible:
            tracker.update(with: frame)
            check(frame)
        case .began:
            follow(frame)
        case .recognized, .failed:
            return
        }
    }

    private func check(_ frame: TouchFrame) {
        let pinch = PinchMeasure.measure(tracker, fingers: fingers, settings: settings)
        // The rotation of this touch, on every frame until it is over; its answer is used from the next frame on.
        let rotatedBefore = rotated
        if !rotationOver {
            switch rotation.measure(tracker, frame: frame, settings: settings) {
            case .waiting: break
            case .turned: rotated = true
            case .tooManyFingers, .lost, .centreMoved, .spreadChanged: rotationOver = true
            }
        }
        switch pinch {
        case .waiting:
            return
        case .tooManyFingers(let touched):
            fail(.tooManyFingers(touched: touched))
        case .moved:
            fail(.pinchMoved)
        case .changed:
            if rotatedBefore {
                fail(.spreadAfterRotation)
                return
            }
            // Where the pinch would be recognized: all N fingers are down in this very frame (the tracker's
            // spread follows only frames with all of them). Anything else waits for such a frame.
            guard frame.touches.count == fingers else { return }
            let spread = measuredSpread(frame)
            guard spread.isFinite, spread >= minSpread else {
                // The pinch fires here; a spread that cannot be measured must not begin later, nor say "too small".
                fail(.spreadUnmeasurable)
                return
            }
            ids.removeAll(keepingCapacity: true)
            for touch in frame.touches { ids.append(touch.id) }
            origin = spread
            progress = 0
            state = .began(.trackpadSpread(fingers: fingers))
        }
    }

    private func follow(_ frame: TouchFrame) {
        if let reason = FollowedFingers.end(frame, ids: ids, fingers: fingers) {
            endReason = reason
            state = .failed
            return
        }
        let spread = measuredSpread(frame)
        guard spread.isFinite, spread >= minSpread, origin >= minSpread else { return }
        let ratio = settings.continuous.spreadFullRangeRatio
        // A full range that is no number, or no growth at all, is the default: a doubling.
        let range = log(ratio.isFinite && ratio > 1 ? ratio : 2)
        let value = log(spread / origin) / range
        if value.isFinite { progress = value }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        // Lifted before the start; after a start the spread is simply over.
        if state == .possible {
            fail(tracker.maxFingers < fingers
                ? .tooFewFingers(touched: tracker.maxFingers)
                : .pinchTooSmall(change: abs(tracker.spreadRatio - 1), needed: settings.pinchChange(fingers: fingers)))
        } else {
            if state != .failed { endReason = .lifted }
            state = .failed
        }
    }

    public func refuse() {
        state = .failed
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}
