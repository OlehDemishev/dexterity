import Foundation

/// The small drawing of a trackpad beside a gesture (#180, ADR-0064 point 3): what is drawn where, in the surface's own space
/// (x 0…1 from left to right, y 0…1 from the bottom up). nil for keys and typing, and wherever a picture would lie. Borders and
/// zones are the recognizers' own (`TouchSurface`, `TapZone`).
public struct TriggerPicture: Hashable, Sendable {
    public typealias Point = TouchSurface.Point

    public struct Arrow: Hashable, Sendable {
        public var from: Point
        public var to: Point
        /// A head at both ends: both ways count.
        public var twoHeads: Bool
    }

    /// An arc around `center`, `radius` in units of the width, angles in degrees counterclockwise from the right; `end` has
    /// the head (both ends if `twoHeads`).
    public struct Arc: Hashable, Sendable {
        public var center: Point
        public var radius: Double
        public var start: Double
        public var end: Double
        public var twoHeads: Bool
    }

    /// The part of the trackpad that counts.
    public var zone: TouchSurface.Rect?
    /// Fingers that tap, press or move.
    public var fingers: [Point] = []
    /// Fingers that rest while another taps.
    public var resting: [Point] = []
    /// A ring round each finger: a double tap, or a hold.
    public var ringed = false
    public var arrows: [Arrow] = []
    public var arc: Arc?
    /// A drawn shape, as a line.
    public var path: [Point] = []

    public static func of(_ trigger: Trigger, surface: TouchSurface, shapes: ShapeLibrary = .readyMade) -> TriggerPicture? {
        switch trigger {
        case .trackpadTap(let fingers, let zone), .trackpadClick(let fingers, let zone), .trackpadForceClick(let fingers, let zone):
            return tap(fingers, zone, double: false, surface: surface)
        case .trackpadDoubleTap(let fingers, let zone):
            return tap(fingers, zone, double: true, surface: surface)
        case .trackpadSwipe(let fingers, let direction):
            return swipe(fingers, direction)
        case .trackpadEdgeSwipe(let edge):
            return edgeSwipe(edge, surface: surface)
        case .trackpadEdgeSlide(let edge):
            return edgeSlide(edge, surface: surface)
        case .trackpadPinch(let fingers, let direction):
            return radial(fingers, from: direction == .inward ? 0.30 : 0.14, to: direction == .inward ? 0.16 : 0.29, twoHeads: false)
        case .trackpadSpread(let fingers):
            return radial(fingers, from: 0.14, to: 0.30, twoHeads: true)
        case .trackpadRotate(let fingers, let direction):
            return turning(fingers, clockwise: direction == .clockwise, both: false)
        case .trackpadTurn(let fingers):
            return turning(fingers, clockwise: true, both: true)
        case .trackpadHold(let fingers):
            guard let points = cluster(fingers, at: Point(x: 0.5, y: 0.5)) else { return nil }
            return TriggerPicture(fingers: points, ringed: true)
        case .trackpadTipTap(let resting, let side):
            return tipTap(resting, side)
        case .trackpadSlide(let fingers, let axis):
            return slide(fingers, axis)
        case .trackpadShape(let shape, _, _):
            guard let preview = shapes.template(for: shape)?.preview, preview.count > 1 else { return nil }
            // A square in the middle of the trackpad: a shape keeps its own proportions.
            let height = 0.7, width = min(0.9, height / surface.aspectRatio)
            return TriggerPicture(path: preview.map {
                Point(x: 0.5 - width / 2 + unit($0.x) * width, y: 0.5 - height / 2 + unit($0.y) * height)
            })
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText, .modifierTap, .mouseButton, .screenEdge, .systemEvent:
            return nil
        }
    }

    // MARK: - Parts

    private static func unit(_ value: Double) -> Double { min(1, max(0, value)) }

    /// The distance between two fingers side by side.
    private static let step = 0.12

    /// Fingers side by side in a shallow arc whose middle is `middle`, moved inside the surface as a whole.
    private static func cluster(_ count: Int, at middle: Point) -> [Point]? {
        guard (1...5).contains(count) else { return nil }
        let half = Double(count - 1) / 2
        var points = (0..<count).map { index -> Point in
            let t = half == 0 ? 0 : (Double(index) - half) / half
            return Point(x: middle.x + (Double(index) - half) * step, y: middle.y - 0.09 * t * t)
        }
        let meanY = points.map(\.y).reduce(0, +) / Double(count)
        points = points.map { Point(x: $0.x, y: $0.y + middle.y - meanY) }
        let dx = shift(points.map(\.x)), dy = shift(points.map(\.y))
        return points.map { Point(x: $0.x + dx, y: $0.y + dy) }
    }

    private static func shift(_ values: [Double]) -> Double {
        let low = values.min() ?? 0.5, high = values.max() ?? 0.5
        if low < 0.07 { return 0.07 - low }
        if high > 0.93 { return 0.93 - high }
        return 0
    }

    public static func rect(of zone: TapZone, border: TapZone.Border) -> TouchSurface.Rect {
        let split = TapZone.splitY, middle = TapZone.splitX, x = border.x, y = border.y
        typealias Rect = TouchSurface.Rect
        switch zone.named {
        case .upper: return Rect(x: 0, y: split, width: 1, height: 1 - split)
        case .lower: return Rect(x: 0, y: 0, width: 1, height: split)
        case .topLeft: return Rect(x: 0, y: split, width: middle, height: 1 - split)
        case .topRight: return Rect(x: middle, y: split, width: 1 - middle, height: 1 - split)
        case .bottomLeft: return Rect(x: 0, y: 0, width: middle, height: split)
        case .bottomRight: return Rect(x: middle, y: 0, width: 1 - middle, height: split)
        case .topEdge: return Rect(x: 0, y: 1 - y, width: 1, height: y)
        case .bottomEdge: return Rect(x: 0, y: 0, width: 1, height: y)
        case .leftEdge: return Rect(x: 0, y: 0, width: x, height: 1)
        case .rightEdge: return Rect(x: 1 - x, y: 0, width: x, height: 1)
        case .topLeftCorner: return Rect(x: 0, y: 1 - y, width: x, height: y)
        case .topRightCorner: return Rect(x: 1 - x, y: 1 - y, width: x, height: y)
        case .bottomLeftCorner: return Rect(x: 0, y: 0, width: x, height: y)
        case .bottomRightCorner: return Rect(x: 1 - x, y: 0, width: x, height: y)
        // `named` is never a landing zone.
        case .leftEdgeUpper, .leftEdgeLower, .rightEdgeUpper, .rightEdgeLower,
             .topEdgeLeft, .topEdgeRight, .bottomEdgeLeft, .bottomEdgeRight:
            return Rect(x: 0, y: 0, width: 1, height: 1)
        }
    }

    private static func tap(_ count: Int, _ zone: TapZone?, double: Bool, surface: TouchSurface) -> TriggerPicture? {
        guard (1...5).contains(count) else { return nil }
        guard let zone else {
            return cluster(count, at: Point(x: 0.5, y: 0.5)).map { TriggerPicture(fingers: $0, ringed: double) }
        }
        let area = rect(of: zone, border: surface.tapBorder)
        let middle = Point(x: area.x + area.width / 2, y: area.y + area.height / 2)
        let points: [Point]?
        switch zone.named {
        case .topLeftCorner, .topRightCorner, .bottomLeftCorner, .bottomRightCorner:
            // Several fingers do not fit into a corner.
            points = count == 1 ? [middle] : nil
        case .leftEdge, .rightEdge:
            points = (0..<count).map { Point(x: middle.x, y: 0.5 + (Double($0) - Double(count - 1) / 2) * 0.17) }
        case .topEdge, .bottomEdge:
            points = (0..<count).map { Point(x: 0.5 + (Double($0) - Double(count - 1) / 2) * step, y: middle.y) }
        default:
            points = cluster(count, at: middle)
        }
        guard let points else { return nil }
        return TriggerPicture(zone: area, fingers: points, ringed: double)
    }

    private static func vector(_ direction: SwipeDirection) -> (x: Double, y: Double) {
        let parts = direction.components.map { component -> (Double, Double) in
            switch component {
            case .up: return (0, 1)
            case .down: return (0, -1)
            case .left: return (-1, 0)
            default: return (1, 0)
            }
        }
        let x = parts.map(\.0).reduce(0, +), y = parts.map(\.1).reduce(0, +)
        let length = (x * x + y * y).squareRoot()
        return (x / length, y / length)
    }

    private static func swipe(_ count: Int, _ direction: SwipeDirection) -> TriggerPicture? {
        let v = vector(direction)
        // A sideways swipe: the fingers above, the arrow under them.
        let sideways = v.y == 0
        let middle = sideways ? Point(x: 0.5, y: 0.66) : Point(x: 0.5 - v.x * 0.2, y: 0.5 - v.y * 0.22)
        guard let points = cluster(count, at: middle) else { return nil }
        let base = sideways ? Point(x: 0.5, y: 0.28) : Point(x: 0.5, y: 0.5)
        let from = Point(x: base.x - v.x * (sideways ? 0.2 : -0.02), y: base.y - v.y * -0.02)
        let to = Point(x: base.x + v.x * (sideways ? 0.2 : 0.3), y: base.y + v.y * 0.36)
        return TriggerPicture(fingers: points, arrows: [Arrow(from: from, to: to, twoHeads: false)])
    }

    private static func edgeSwipe(_ edge: SwipeEdge, surface: TouchSurface) -> TriggerPicture {
        let border = surface.tapBorder
        let zone: TapZone
        switch edge {
        case .left: zone = .leftEdge
        case .right: zone = .rightEdge
        case .top: zone = .topEdge
        case .bottom: zone = .bottomEdge
        }
        let area = rect(of: zone, border: border)
        let x = area.x + area.width / 2, y = area.y + area.height / 2
        switch edge {
        case .left, .right:
            let inward = edge == .left ? 1.0 : -1.0
            return TriggerPicture(zone: area, fingers: [Point(x: x, y: 0.62), Point(x: x, y: 0.38)],
                                  arrows: [Arrow(from: Point(x: x + inward * 0.1, y: 0.5), to: Point(x: x + inward * 0.4, y: 0.5),
                                                 twoHeads: false)])
        case .top, .bottom:
            let inward = edge == .bottom ? 1.0 : -1.0
            return TriggerPicture(zone: area, fingers: [Point(x: 0.43, y: y), Point(x: 0.57, y: y)],
                                  arrows: [Arrow(from: Point(x: 0.5, y: y + inward * 0.14), to: Point(x: 0.5, y: y + inward * 0.55),
                                                 twoHeads: false)])
        }
    }

    private static func edgeSlide(_ edge: TrackpadEdge, surface: TouchSurface) -> TriggerPicture {
        let area = surface.edgeStrips[edge == .left ? 0 : 1]
        let x = area.x + area.width / 2
        let beside = edge == .left ? x + 0.14 : x - 0.14
        return TriggerPicture(zone: area, fingers: [Point(x: x, y: 0.5)],
                              arrows: [Arrow(from: Point(x: beside, y: 0.2), to: Point(x: beside, y: 0.8), twoHeads: true)])
    }

    /// Fingers on a circle round the middle (units of the width; the height is scaled so it looks round on a 1.4 to 1 pad).
    private static func ring(_ count: Int, radius: Double) -> [Point] {
        (0..<count).map { index in
            let angle = Double.pi / 2 + Double(index) * 2 * Double.pi / Double(count)
            return Point(x: 0.5 + radius * cos(angle), y: 0.5 + radius * 1.35 * sin(angle))
        }
    }

    private static func radial(_ count: Int, from: Double, to: Double, twoHeads: Bool) -> TriggerPicture? {
        guard (2...5).contains(count) else { return nil }
        let start = ring(count, radius: from), end = ring(count, radius: to)
        return TriggerPicture(fingers: start, arrows: zip(start, end).map { Arrow(from: $0, to: $1, twoHeads: twoHeads) })
    }

    private static func turning(_ count: Int, clockwise: Bool, both: Bool) -> TriggerPicture? {
        guard (2...5).contains(count) else { return nil }
        let arc = Arc(center: Point(x: 0.5, y: 0.5), radius: 0.27, start: clockwise ? 150 : 30, end: clockwise ? 30 : 150,
                      twoHeads: both)
        return TriggerPicture(fingers: ring(count, radius: 0.15), arc: arc)
    }

    private static func tipTap(_ count: Int, _ side: TipTapSide) -> TriggerPicture? {
        guard (1...3).contains(count),
              let resting = cluster(count, at: Point(x: side == .left ? 0.6 : 0.4, y: 0.5)) else { return nil }
        let xs = resting.map(\.x)
        let x = side == .left ? (xs.min() ?? 0.5) - 0.2 : (xs.max() ?? 0.5) + 0.2
        return TriggerPicture(fingers: [Point(x: x, y: 0.5)], resting: resting, ringed: true)
    }

    private static func slide(_ count: Int, _ axis: SlideAxis) -> TriggerPicture? {
        let vertical = axis == .vertical
        guard let points = cluster(count, at: Point(x: vertical ? 0.42 : 0.5, y: vertical ? 0.5 : 0.66)) else { return nil }
        let arrow = vertical
            ? Arrow(from: Point(x: 0.84, y: 0.2), to: Point(x: 0.84, y: 0.8), twoHeads: true)
            : Arrow(from: Point(x: 0.28, y: 0.28), to: Point(x: 0.72, y: 0.28), twoHeads: true)
        return TriggerPicture(fingers: points, arrows: [arrow])
    }
}
