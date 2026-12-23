import Foundation

/// Diagonal swipes and swipes in from an edge (#58, ADR-0041). The one place for their thresholds;
/// `GestureSettings.swipes`. Not written to config.json: tuned on recordings, in code.
///
/// The sectors were set from the first real diagonal swipes (#82, ADR-0041): at the moment of the decision real
/// diagonals were 21°-45° off straight and real straight swipes, also after resting fingers, at most 15°, on
/// the Magic Trackpad (in millimetres). The edge swipe values are still first guesses: no swipe near an edge
/// that must not count has been recorded (`Fixtures/touches/README.md`).
public struct SwipeSettings: Hashable, Sendable {
    /// With a diagonal armed for a finger count: a swipe at most this many degrees off a straight direction
    /// is that straight swipe.
    public var straightMaxAngle: Double
    /// ... and at least this many degrees off every straight direction (so at most 45° − this off a diagonal)
    /// is a diagonal swipe. Between the two nothing fires: a hair's difference never turns one into the other.
    public var diagonalMinAngle: Double
    /// Swipes in from an edge: all fingers land within this many seconds of the first. Fingers that land
    /// one by one, a resting finger and then another, are not a fresh touch on the edge.
    public var edgeMaxLandingSpread: Double
    /// ... and have swiped `GestureSettings.swipeMinDistance` within this many seconds of landing. Fingers that
    /// rest on the edge and move later are scrolling, not swiping in.
    public var edgeMaxDuration: Double
    /// ... at most this many degrees off straight inwards (away from the edge).
    public var edgeMaxAngle: Double

    public init(
        straightMaxAngle: Double = 18,
        diagonalMinAngle: Double = 20,
        edgeMaxLandingSpread: Double = 0.15,
        edgeMaxDuration: Double = 0.5,
        edgeMaxAngle: Double = 30
    ) {
        self.straightMaxAngle = straightMaxAngle
        self.diagonalMinAngle = diagonalMinAngle
        self.edgeMaxLandingSpread = edgeMaxLandingSpread
        self.edgeMaxDuration = edgeMaxDuration
        self.edgeMaxAngle = edgeMaxAngle
    }

    /// Where a movement points when the circle is split into eight (a diagonal is armed).
    public enum Sector: Equatable, Sendable {
        case direction(SwipeDirection)
        /// Between a straight and a diagonal direction: nothing. `offStraight` in degrees, 0…45.
        case between(offStraight: Double)
    }

    /// The sector of a movement `dx`, `dy` (up positive, both in the same unit). Exactly on a sector's border
    /// counts as inside it. Without movement: up (never asked: a swipe has moved).
    public func sector(dx: Double, dy: Double) -> Sector {
        let ax = abs(dx), ay = abs(dy)
        // 0° is straight along an axis, 45° exactly diagonal.
        let off = atan2(min(ax, ay), max(ax, ay)) * 180 / .pi
        if off <= straightMaxAngle {
            if ax > ay { return .direction(dx > 0 ? .right : .left) }
            return .direction(dy >= 0 ? .up : .down)
        }
        guard off >= diagonalMinAngle else { return .between(offStraight: off) }
        switch (dy > 0, dx > 0) {
        case (true, false): return .direction(.upLeft)
        case (true, true): return .direction(.upRight)
        case (false, false): return .direction(.downLeft)
        case (false, true): return .direction(.downRight)
        }
    }
}

extension TouchDevice {
    /// Multiply a normalized x and y difference by these to get millimetres; 1 and 1 (normalized) when the
    /// device does not report its size.
    var millimetreScale: (x: Double, y: Double) {
        if let width, let height, width > 1, height > 1 { return (width, height) }
        return (1, 1)
    }
}

/// Two fingers land in the strip along an edge and swipe inwards (#58, ADR-0041). Discrete: fires during the
/// gesture, like a swipe.
///
/// - Where the fingers **landed** decides, never where they pass: each finger's first position in the touch.
///   At least one must lie in the strip of an armed edge (the tap zones' strips, `TapZoneSettings`:
///   millimetres per device). A finger that comes to the edge from elsewhere has landed elsewhere.
/// - Both fingers land within `edgeMaxLandingSpread` of the first: a fresh two-finger touch, not a resting
///   finger joined by another.
/// - The movement is measured exactly as a swipe's (`SessionTracker`, from the frame with both fingers down,
///   `GestureSettings.swipeMinDistance`), so an edge swipe and a swipe of two fingers decide on the same frame,
///   and the arbiter's priority settles it: the edge swipe (15) before the swipe (20), GestureArbiter rule 10.
/// - It must get that far within `edgeMaxDuration` of landing, at most `edgeMaxAngle` off straight inwards
///   (in millimetres where the device reports its size), without the fingers' spread changing as much as a
///   pinch, and with no third finger.
/// - A click of the trackpad during the touch (`clicked()`) makes it none.
public final class EdgeSwipeRecognizer: AnchoredRecognizer {
    /// An edge swipe is made with two fingers (ADR-0041).
    public static let fingers = 2
    public let edges: Set<SwipeEdge>
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "edgeSwipe" }
    public var kind: GestureKind? { .edgeSwipe }
    /// Before the swipe (20): on the same frame, the edge swipe wins (rule 10). After the pinch (10), which
    /// can never be recognized together with it (a pinch fails once the centre moved a swipe's distance).
    public var priority: Int { 15 }

    private let tracker = SessionTracker()
    private var border: TapZone.Border
    private var scale: (x: Double, y: Double)
    /// Where each finger landed (y after `invertY`). At most `fingers` entries.
    private var landings: [(id: Int, x: Double, y: Double)] = []
    private var firstLanding = 0.0
    /// When both fingers were down; nil before.
    private var landedAt: Double?
    /// The armed edges whose strip a finger landed in.
    private var candidates: [SwipeEdge] = []

    public init(edges: Set<SwipeEdge>, device: TouchDevice?, settings: GestureSettings) {
        self.edges = edges
        self.device = device
        self.settings = settings
        border = settings.taps.zones.border(for: device)
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        landings.reserveCapacity(Self.fingers)
        candidates.reserveCapacity(SwipeEdge.allCases.count)
    }

    private func y(_ point: TouchPoint) -> Double {
        settings.invertY ? 1 - point.y : point.y
    }

    func takeOver(_ old: GestureRecognizer) -> Bool {
        guard let old = old as? EdgeSwipeRecognizer, old.edges == edges else { return false }
        state = old.state
        miss = old.miss
        tracker.copy(from: old.tracker)
        border = old.border
        scale = old.scale
        landings = old.landings
        firstLanding = old.firstLanding
        landedAt = old.landedAt
        candidates = old.candidates
        return true
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        border = settings.taps.zones.border(for: device)
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        landings.removeAll(keepingCapacity: true)
        candidates.removeAll(keepingCapacity: true)
        landedAt = nil
        firstLanding = frame.timestamp
        tracker.begin(at: frame)
        check(frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        tracker.update(with: frame)
        check(frame)
    }

    private func check(_ frame: TouchFrame) {
        guard state == .possible else { return }
        if tracker.maxFingers > Self.fingers {
            fail(.tooManyFingers(touched: tracker.maxFingers))
            return
        }
        for touch in frame.touches where !landings.contains(where: { $0.id == touch.id }) {
            // A finger that landed after another one lifted: more fingers than the swipe has, in all.
            guard landings.count < Self.fingers else {
                fail(.tooManyFingers(touched: landings.count + 1))
                return
            }
            guard frame.timestamp - firstLanding <= settings.swipes.edgeMaxLandingSpread else {
                fail(.edgeSwipeLandedApart(limit: settings.swipes.edgeMaxLandingSpread))
                return
            }
            landings.append((touch.id, touch.x, y(touch)))
        }
        if landedAt == nil {
            guard landings.count == Self.fingers else { return }
            landedAt = frame.timestamp
            findCandidates()
            guard !candidates.isEmpty else {
                fail(outsideStrip())
                return
            }
        }
        guard let landedAt else { return }
        guard frame.touches.count == Self.fingers else { return }
        let d = tracker.displacement(invertY: settings.invertY)
        guard d.distance >= settings.swipeMinDistance else {
            if frame.timestamp - landedAt > settings.swipes.edgeMaxDuration {
                fail(.edgeSwipeTooSlow(limit: settings.swipes.edgeMaxDuration))
            }
            return
        }
        if frame.timestamp - landedAt > settings.swipes.edgeMaxDuration {
            fail(.edgeSwipeTooSlow(limit: settings.swipes.edgeMaxDuration))
            return
        }
        if abs(tracker.spreadRatio - 1) >= settings.pinchMinRatioChange {
            fail(.swipeSpreadChanged)
            return
        }
        let dx = d.dx * scale.x, dy = d.dy * scale.y
        var best: (edge: SwipeEdge, angle: Double)?
        for edge in candidates {
            let angle = Self.angle(dx: dx, dy: dy, inwardFrom: edge)
            if best == nil || angle < best!.angle { best = (edge, angle) }
        }
        guard let best else { return }
        if best.angle <= settings.swipes.edgeMaxAngle {
            state = .recognized(.trackpadEdgeSwipe(edge: best.edge))
        } else {
            fail(.edgeSwipeNotInward(angle: best.angle, limit: settings.swipes.edgeMaxAngle))
        }
    }

    /// Degrees between a movement and straight inwards from `edge`: 0 straight in, 90 along the edge, 180 out.
    static func angle(dx: Double, dy: Double, inwardFrom edge: SwipeEdge) -> Double {
        let (nx, ny): (Double, Double)
        switch edge {
        case .left: (nx, ny) = (1, 0)
        case .right: (nx, ny) = (-1, 0)
        case .bottom: (nx, ny) = (0, 1)
        case .top: (nx, ny) = (0, -1)
        }
        return atan2(abs(dx * ny - dy * nx), dx * nx + dy * ny) * 180 / .pi
    }

    /// Whether a point (y after `invertY`) lies in an edge's strip. Exactly on the inner border is inside.
    private func inStrip(_ edge: SwipeEdge, x: Double, y: Double) -> Bool {
        switch edge {
        case .left: return x <= border.x
        case .right: return x >= 1 - border.x
        case .bottom: return y <= border.y
        case .top: return y >= 1 - border.y
        }
    }

    private func findCandidates() {
        for edge in SwipeEdge.allCases where edges.contains(edge) {
            if landings.contains(where: { inStrip(edge, x: $0.x, y: $0.y) }) { candidates.append(edge) }
        }
    }

    /// No finger landed in an armed strip: how far the nearest one was, in millimetres where known.
    private func outsideStrip() -> GestureMiss {
        guard scale.x > 1 else { return .edgeSwipeOutsideStrip(distanceMM: nil, stripMM: nil) }
        var nearest: (distance: Double, strip: Double)?
        for edge in edges {
            for landing in landings {
                let distance: Double, strip: Double
                switch edge {
                case .left: (distance, strip) = (landing.x * scale.x, border.x * scale.x)
                case .right: (distance, strip) = ((1 - landing.x) * scale.x, border.x * scale.x)
                case .bottom: (distance, strip) = (landing.y * scale.y, border.y * scale.y)
                case .top: (distance, strip) = ((1 - landing.y) * scale.y, border.y * scale.y)
                }
                if nearest == nil || distance < nearest!.distance { nearest = (distance, strip) }
            }
        }
        return .edgeSwipeOutsideStrip(distanceMM: nearest?.distance, stripMM: nearest?.strip)
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        fail(tracker.maxFingers < Self.fingers
            ? .tooFewFingers(touched: tracker.maxFingers)
            : .swipeTooShort(moved: tracker.displacement(invertY: settings.invertY).distance, needed: settings.swipeMinDistance))
    }

    /// The mouse tap saw these fingers click the trackpad (#56): a click and a drag, not a swipe from the edge.
    public func clicked() {
        guard state == .possible else { return }
        fail(.edgeSwipeClicked)
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}
