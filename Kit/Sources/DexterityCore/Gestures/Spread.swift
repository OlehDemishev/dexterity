import Foundation

/// 2-5 fingers move apart or together and a level follows the spread (#91, ADR-0044). Continuous.
///
/// - It **begins on the very frame the pinch of that finger count would be recognized**, by the same
///   measurement (`PinchMeasure`, shared with `PinchRecognizer`): the spread has changed by
///   `pinchMinRatioChange` either way with the centre not as far as a swipe. Anything else fails it for the
///   session, and the pinch recognizer of the count (priority 10) goes on as if the spread had not been armed.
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
public final class SpreadRecognizer: ContinuousGestureRecognizer {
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
        minSpread = scale.x > 1 ? Self.minSpreadMM : Self.minSpreadNormalized
        self.settings = settings
        ids.reserveCapacity(5)
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        progress = 0
        miss = nil
        endReason = .interrupted
        ids.removeAll(keepingCapacity: true)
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
        switch PinchMeasure.measure(tracker, fingers: fingers, settings: settings) {
        case .waiting:
            return
        case .tooManyFingers(let touched):
            fail(.tooManyFingers(touched: touched))
        case .moved:
            fail(.pinchMoved)
        case .changed:
            // Where the pinch would be recognized: all N fingers are down in this very frame (the tracker's
            // spread follows only frames with all of them). Anything else waits for such a frame.
            let spread = measuredSpread(frame)
            guard frame.touches.count == fingers, spread.isFinite, spread >= minSpread else { return }
            ids.removeAll(keepingCapacity: true)
            for touch in frame.touches { ids.append(touch.id) }
            origin = spread
            progress = 0
            state = .began(.trackpadSpread(fingers: fingers))
        }
    }

    private func follow(_ frame: TouchFrame) {
        let count = frame.touches.count
        guard count == fingers else {
            // Fewer fingers: the lift, the normal end. More: a finger landed.
            endReason = count < fingers ? .lifted : .interrupted
            state = .failed
            return
        }
        // Another finger in the place of one between two frames: the spread would jump.
        for touch in frame.touches where !ids.contains(touch.id) {
            endReason = .interrupted
            state = .failed
            return
        }
        let spread = measuredSpread(frame)
        guard spread.isFinite, spread >= minSpread, origin >= minSpread else { return }
        let range = log(max(settings.continuous.spreadFullRangeRatio, 1.0001))
        let value = log(spread / origin) / range
        if value.isFinite { progress = value }
    }

    public func end(at timestamp: Double) {
        // Lifted before the start; after a start the spread is simply over.
        if state == .possible {
            fail(tracker.maxFingers < fingers
                ? .tooFewFingers(touched: tracker.maxFingers)
                : .pinchTooSmall(change: abs(tracker.spreadRatio - 1), needed: settings.pinchMinRatioChange))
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
