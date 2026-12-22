import Foundation

/// Where and how an edge slide starts (#65, ADR-0036). The one place for its thresholds.
///
/// Distances are in millimetres where the device reports its surface size (`TouchDevice.width`/`height`),
/// so a small built-in trackpad and a large Magic Trackpad feel alike; a device that does not report it
/// (and recordings made before #53) uses the normalized fallbacks (0…1 of the surface).
///
/// First values, to be tuned on real recordings of edge slides and of noise near the edges (pointing that
/// ends at an edge, scrolling near it, a resting palm or thumb).
public struct EdgeSlideSettings: Hashable, Sendable {
    /// Width of the strip along each edge where the finger has to land. It may drift a little out of it
    /// after that: the start distance and angle say how far (2 mm), and a finger that lands near the inner
    /// border rarely moves exactly along the edge.
    public var stripWidthMM: Double
    public var stripWidthFallback: Double
    /// How far the finger moves from where it landed before the slide starts. Up to the start the touch is
    /// ordinary pointing (the pointer may move this much); a tap or a click never gets that far.
    public var startDistanceMM: Double
    public var startDistanceFallback: Double
    /// Largest angle, in degrees, between the finger's path up to the start and the edge's direction.
    /// A finger that moves more across than along is pointing, not sliding.
    public var maxStartAngle: Double
    /// The slide must start this soon after the finger landed, in seconds. A thumb or a palm that rests
    /// on the edge and moves later is not a slide.
    public var maxStartDelay: Double
    /// Travel along the edge from 0 % to 100 % of a level.
    public var fullRangeMM: Double
    public var fullRangeFallback: Double

    public init(
        stripWidthMM: Double = 12,
        stripWidthFallback: Double = 0.08,
        startDistanceMM: Double = 4,
        startDistanceFallback: Double = 0.04,
        maxStartAngle: Double = 30,
        maxStartDelay: Double = 0.8,
        fullRangeMM: Double = 60,
        fullRangeFallback: Double = 0.6
    ) {
        self.stripWidthMM = stripWidthMM
        self.stripWidthFallback = stripWidthFallback
        self.startDistanceMM = startDistanceMM
        self.startDistanceFallback = startDistanceFallback
        self.maxStartAngle = maxStartAngle
        self.maxStartDelay = maxStartDelay
        self.fullRangeMM = fullRangeMM
        self.fullRangeFallback = fullRangeFallback
    }

    /// The device's geometry for these settings: the strip in normalized x, the rest in the device's
    /// units (millimetres, or normalized when the size is unknown).
    public struct Geometry: Hashable, Sendable {
        /// Width of the edge strip, 0…1 of the surface's width.
        public var strip: Double
        /// Multiply a normalized x or y difference by these to get the units below.
        public var scaleX: Double
        public var scaleY: Double
        public var startDistance: Double
        public var fullRange: Double
        /// The units above are millimetres (the device reports its size), not normalized.
        public var inMillimetres: Bool
    }

    public func geometry(for device: TouchDevice?) -> Geometry {
        if let width = device?.width, let height = device?.height, width > 1, height > 1 {
            return Geometry(strip: min(0.25, stripWidthMM / width), scaleX: width, scaleY: height,
                            startDistance: startDistanceMM, fullRange: fullRangeMM, inMillimetres: true)
        }
        return Geometry(strip: stripWidthFallback, scaleX: 1, scaleY: 1,
                        startDistance: startDistanceFallback, fullRange: fullRangeFallback, inMillimetres: false)
    }

    /// The edge strip a point lies in, or nil. Exactly on the strip's inner border counts as inside.
    public static func edge(atX x: Double, strip: Double) -> TrackpadEdge? {
        if x <= strip { return .left }
        if x >= 1 - strip { return .right }
        return nil
    }
}

/// One finger slides along the left or right edge (#65, ADR-0036). Continuous.
///
/// - Only a fresh touch counts (owner's rule): the session's first frame has exactly one finger, and it
///   lies in an armed edge's strip. A finger that came to the edge from elsewhere was not there in the
///   first frame, so it never starts a slide, however long it stays.
/// - It begins once that finger has moved `startDistance` from where it landed, within `maxStartAngle` of
///   the edge's direction, within `maxStartDelay`. Anything else before that fails it:
///   a second finger, moving inwards or across, resting too long. A touch, a tap or a click
///   at the edge never gets that far and stays what it was.
/// - After the start, `progress` is the travel along the edge since the start, in units of a whole level
///   (`fullRange`), up positive (after `invertY`). Where the finger is across the edge no longer matters.
///   A second finger, or another finger instead of it, ends it.
public final class EdgeSlideRecognizer: ContinuousGestureRecognizer, AnchoredRecognizer {
    public let edges: Set<TrackpadEdge>
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var progress: Double = 0
    public private(set) var miss: GestureMiss?
    public var id: String { "edgeSlide" }
    public var kind: GestureKind? { .edgeSlide }
    /// Wins a tie: once it has begun, the session is its own.
    public var priority: Int { 5 }

    private var geometry: EdgeSlideSettings.Geometry
    private var finger = 0
    private var edge: TrackpadEdge = .left
    private var landing = (x: 0.0, y: 0.0)
    private var landedAt = 0.0
    private var originY = 0.0

    public init(edges: Set<TrackpadEdge>, device: TouchDevice?, settings: GestureSettings) {
        self.edges = edges
        self.device = device
        self.settings = settings
        geometry = settings.edgeSlide.geometry(for: device)
    }

    private func y(_ point: TouchPoint) -> Double {
        settings.invertY ? 1 - point.y : point.y
    }

    func takeOver(_ old: GestureRecognizer) -> Bool {
        guard let old = old as? EdgeSlideRecognizer, old.edges == edges else { return false }
        state = old.state
        progress = old.progress
        miss = old.miss
        geometry = old.geometry
        finger = old.finger
        edge = old.edge
        landing = old.landing
        landedAt = old.landedAt
        originY = old.originY
        return true
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        progress = 0
        miss = nil
        geometry = settings.edgeSlide.geometry(for: device)
        guard frame.touches.count == 1, let point = frame.touches.first else {
            fail(.edgeNotAlone(fingers: frame.touches.count))
            return
        }
        guard let edge = EdgeSlideSettings.edge(atX: point.x, strip: geometry.strip), edges.contains(edge) else {
            // How far from the nearer edge it landed, for the touch visualizer (#54).
            let mm = geometry.inMillimetres
            fail(.edgeOutsideStrip(distanceMM: mm ? min(point.x, 1 - point.x) * geometry.scaleX : nil,
                                   stripMM: mm ? geometry.strip * geometry.scaleX : nil))
            return
        }
        self.edge = edge
        finger = point.id
        landing = (point.x, y(point))
        landedAt = frame.timestamp
    }

    public func update(with frame: TouchFrame) {
        switch state {
        case .possible:
            guard frame.touches.count == 1, let point = frame.touches.first, point.id == finger else {
                fail(.edgeSecondFinger)
                return
            }
            guard frame.timestamp - landedAt <= settings.edgeSlide.maxStartDelay else {
                fail(.edgeTooSlow(limit: settings.edgeSlide.maxStartDelay))
                return
            }
            let dx = (point.x - landing.x) * geometry.scaleX
            let dy = (y(point) - landing.y) * geometry.scaleY
            guard (dx * dx + dy * dy).squareRoot() >= geometry.startDistance else { return }
            // 0° is straight along the edge, 90° straight across it.
            let angle = atan2(abs(dx), abs(dy)) * 180 / .pi
            guard angle <= settings.edgeSlide.maxStartAngle else {
                fail(.edgeAcross(angle: angle, limit: settings.edgeSlide.maxStartAngle))
                return
            }
            originY = y(point)
            progress = 0
            state = .began(.trackpadEdgeSlide(edge: edge))
        case .began:
            guard frame.touches.count == 1, let point = frame.touches.first, point.id == finger else {
                state = .failed
                return
            }
            progress = (y(point) - originY) * geometry.scaleY / geometry.fullRange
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
        if state == .possible { miss = .edgeLiftedEarly }
        state = .failed
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }

    public func refuse() {
        state = .failed
    }
}
