import Foundation

/// How far a continuous gesture goes for the full range of a level (#84, ADR-0044). The one place for these
/// travels, beside `EdgeSlideSettings` (which keeps its own, unchanged: edge slides behave as before). Not
/// written to config.json: first values, tuned on recordings, in code.
///
/// Millimetres where the device reports its size, normalized fallbacks otherwise, like `EdgeSlideSettings`.
public struct ContinuousSettings: Hashable, Sendable {
    /// Travel of the fingers' centre from 0 % to 100 % of a level, for a slide with 3-5 fingers. The edge
    /// slide's travel.
    public var slideFullRangeMM: Double
    public var slideFullRangeFallback: Double
    /// Degrees the fingers turn from 0 % to 100 % of a level, for a turn with 2-5 fingers (ADR-0044). An angle,
    /// the same on every device.
    public var turnFullRangeDegrees: Double
    /// The factor by which the fingers' spread grows from 0 % to 100 % of a level, for a spread with 2-5 fingers
    /// (ADR-0044): a doubling. A ratio, so the same on every device and in normalized units.
    public var spreadFullRangeRatio: Double

    public init(slideFullRangeMM: Double = 60, slideFullRangeFallback: Double = 0.6, turnFullRangeDegrees: Double = 120,
                spreadFullRangeRatio: Double = 2) {
        self.slideFullRangeMM = slideFullRangeMM
        self.slideFullRangeFallback = slideFullRangeFallback
        self.turnFullRangeDegrees = turnFullRangeDegrees
        self.spreadFullRangeRatio = spreadFullRangeRatio
    }

    /// The device's geometry for a slide: normalized differences times `scaleX` / `scaleY` are in the unit of
    /// `fullRange` (millimetres, or normalized when the size is unknown).
    public struct SlideGeometry: Hashable, Sendable {
        public var scaleX: Double
        public var scaleY: Double
        public var fullRange: Double
        public var inMillimetres: Bool
    }

    public func slideGeometry(for device: TouchDevice?) -> SlideGeometry {
        if let width = device?.width, let height = device?.height, width > 1, height > 1 {
            return SlideGeometry(scaleX: width, scaleY: height, fullRange: slideFullRangeMM, inMillimetres: true)
        }
        return SlideGeometry(scaleX: 1, scaleY: 1, fullRange: slideFullRangeFallback, inMillimetres: false)
    }
}

/// 3-5 fingers slide along an axis and a level follows their centre (#84, ADR-0044). Continuous.
///
/// - It **begins on the very frame the swipe of that finger count would be recognized**, by the same measurement
///   (`SwipeMeasure`, shared with `SwipeRecognizer`): the centre has moved `swipeMinDistance` with the spread
///   unchanged, in the sector of its axis (the four-sector rule, or within `straightMaxAngle` of straight where a
///   diagonal swipe of that count is armed, ADR-0041). Anything else fails it for the session, and the swipe
///   recognizer of the count (priority 20) goes on as if the slide had not been armed.
/// - Priority 19: on that frame the slide is asked first (`shouldBegin`, GestureArbiter rule 7). Refused, it
///   fails and the swipe, recognized on the same frame, fires.
/// - After the start the measure is freed: sideways drift and a changing spread are ignored. `progress` is the
///   travel of the centre along the axis since the start, in units of the full range (`ContinuousSettings`), up
///   and right positive (after `invertY`), so the travel before the start changes nothing.
/// - Only the fingers end it: fewer of them ends it as `.lifted`, more, or another finger in the place of one
///   (the centre would jump, and the level with it), as `.interrupted`.
public final class SlideRecognizer: ContinuousGestureRecognizer, MovementRecognizer {
    public let fingers: Int
    public let axis: SlideAxis
    /// A diagonal swipe of this finger count is armed: the circle is split into eight, as the swipe does.
    public let diagonalArmed: Bool
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var progress: Double = 0
    public private(set) var miss: GestureMiss?
    public private(set) var endReason: GestureEndReason = .interrupted
    public var id: String { "slide.\(fingers).\(axis.rawValue)" }
    public var kind: GestureKind? { .slide(fingers: fingers) }
    /// After the edge swipe (15), before the swipe (20): both are decided on the same frame, and the slide asks
    /// first (ADR-0044).
    public var priority: Int { 19 }

    private let tracker = SessionTracker()
    private var geometry: ContinuousSettings.SlideGeometry
    /// The centre's position along the axis (normalized, up positive) when the slide began.
    private var origin = 0.0
    /// The fingers it began with.
    private var ids: [Int] = []

    public init(fingers: Int, axis: SlideAxis, diagonalArmed: Bool, device: TouchDevice?, settings: GestureSettings) {
        self.fingers = fingers
        self.axis = axis
        self.diagonalArmed = diagonalArmed
        self.device = device
        self.settings = settings
        geometry = settings.continuous.slideGeometry(for: device)
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        progress = 0
        miss = nil
        endReason = .interrupted
        geometry = settings.continuous.slideGeometry(for: device)
        ids.removeAll(keepingCapacity: true)
        tracker.begin(at: frame)
    }

    /// The centre of `frame` along the axis: x for a horizontal slide, y (after `invertY`) for a vertical one.
    private func position(_ frame: TouchFrame) -> Double {
        let centre = frame.centroid
        switch axis {
        case .horizontal: return centre.x
        case .vertical: return settings.invertY ? 1 - centre.y : centre.y
        }
    }

    public func update(with frame: TouchFrame) {
        switch state {
        case .possible:
            tracker.update(with: frame)
            switch SwipeMeasure.measure(tracker, fingers: fingers, frame: frame, settings: settings, device: device,
                                        diagonalArmed: diagonalArmed) {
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
                let along: Bool
                switch axis {
                case .vertical: along = direction == .up || direction == .down
                case .horizontal: along = direction == .left || direction == .right
                }
                guard along else {
                    fail(.otherDirection)
                    return
                }
                origin = position(frame)
                for touch in frame.touches { ids.append(touch.id) }
                progress = 0
                state = .began(.trackpadSlide(fingers: fingers, axis: axis))
            }
        case .began:
            if let reason = FollowedFingers.end(frame, ids: ids, fingers: fingers) {
                endReason = reason
                state = .failed
                return
            }
            let scale = axis == .vertical ? geometry.scaleY : geometry.scaleX
            progress = (position(frame) - origin) * scale / geometry.fullRange
        case .recognized, .failed:
            return
        }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        // Lifted before the start; after a start the slide is simply over.
        if state == .possible {
            fail(tracker.maxFingers < fingers
                ? .tooFewFingers(touched: tracker.maxFingers)
                : .swipeTooShort(moved: tracker.displacement(invertY: settings.invertY).distance,
                                 needed: settings.swipeMinDistance))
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
