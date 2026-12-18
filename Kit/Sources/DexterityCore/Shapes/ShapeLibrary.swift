import Foundation

/// A shape to compare a drawing with (ADR-0046): its 64 points, centred and scaled as drawings are, and every way a
/// drawing of it may come out: both directions (unless it is only as drawn) and, for a closed shape, every start.
public struct ShapeTemplate: Sendable {
    public let id: String
    /// A closed shape (circle, triangle, square): a drawing may start anywhere on it.
    public let closed: Bool
    /// Only the direction of the points counts: an arrow drawn backwards is another thing.
    public let onlyAsDrawn: Bool
    /// The shape as it is drawn, as 64 points for a preview, in the unit box (0…1, y up), from its start.
    public let preview: [ShapePoint]
    /// The comparable versions: interleaved x, y, normalized.
    let variants: [[Double]]

    /// A template of the points of a polyline (`closed`: the last point joins the first), as the ready-made shapes are.
    init?(id: String, polyline: [ShapePoint], closed: Bool, onlyAsDrawn: Bool = false, settings: ShapeSettings = ShapeSettings()) {
        let n = settings.pointCount
        var path = polyline
        if closed, let first = polyline.first { path.append(first) }
        let source = ShapeTemplate.resampleLoop(path.map(\.x), path.map(\.y), count: n)
        guard let source else { return nil }
        self.id = id
        self.closed = closed
        self.onlyAsDrawn = onlyAsDrawn
        // The preview: the shape in the unit box, y up.
        var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<n {
            minX = min(minX, source[2 * i]); maxX = max(maxX, source[2 * i])
            minY = min(minY, source[2 * i + 1]); maxY = max(maxY, source[2 * i + 1])
        }
        let side = max(maxX - minX, maxY - minY, 1e-12)
        preview = (0..<n).map { ShapePoint(x: (source[2 * $0] - minX) / side, y: (source[2 * $0 + 1] - minY) / side) }

        var all: [[Double]] = []
        let starts = closed ? max(1, settings.closedStarts) : 1
        for directionIsForward in (onlyAsDrawn ? [true] : [true, false]) {
            for k in 0..<starts {
                var points = closed
                    ? ShapeTemplate.loopPoints(path: path, count: n, start: Double(k) / Double(starts), forward: directionIsForward)
                    : (directionIsForward ? source : ShapeTemplate.reversed(source))
                if ShapeNormalizer.normalize(&points) { all.append(points) }
            }
        }
        guard !all.isEmpty else { return nil }
        variants = all
    }

    /// Resamples the polyline to `count` points at equal distances along it.
    private static func resampleLoop(_ xs: [Double], _ ys: [Double], count: Int) -> [Double]? {
        ShapeNormalizer.resample(xs: xs, ys: ys, count: count)
    }

    private static func reversed(_ points: [Double]) -> [Double] {
        let n = points.count / 2
        var out = [Double](repeating: 0, count: points.count)
        for i in 0..<n {
            out[2 * i] = points[2 * (n - 1 - i)]
            out[2 * i + 1] = points[2 * (n - 1 - i) + 1]
        }
        return out
    }

    /// `count` points around a closed polyline (its last point is its first), from the fraction `start` of its
    /// length, forward or backwards, the last at the place of the first: one whole turn.
    private static func loopPoints(path: [ShapePoint], count: Int, start: Double, forward: Bool) -> [Double] {
        var cumulative = [0.0]
        for i in 1..<path.count {
            cumulative.append(cumulative[i - 1] + hypot(path[i].x - path[i - 1].x, path[i].y - path[i - 1].y))
        }
        let total = cumulative[cumulative.count - 1]
        var out = [Double]()
        out.reserveCapacity(2 * count)
        var segment = 0
        for i in 0..<count {
            let along = Double(i) / Double(count - 1)
            var fraction = forward ? start + along : start - along
            fraction -= fraction.rounded(.down)
            let distance = fraction * total
            // The segment that holds `distance`; the walk goes back to the start when the loop wraps.
            if distance < cumulative[segment] { segment = 0 }
            while segment < path.count - 2, cumulative[segment + 1] < distance { segment += 1 }
            let length = cumulative[segment + 1] - cumulative[segment]
            let t = length > 0 ? (distance - cumulative[segment]) / length : 0
            out.append(path[segment].x + t * (path[segment + 1].x - path[segment].x))
            out.append(path[segment].y + t * (path[segment + 1].y - path[segment].y))
        }
        return out
    }
}

/// The ready-made shapes, named in a rule file by a word (ADR-0046).
public enum ReadyMadeShape: String, CaseIterable, Sendable {
    case circle, triangle, square, check, caret, zigzag, l, s

    /// The shape's name in the app's language.
    public var title: String {
        switch self {
        case .circle: return Loc.string("Circle", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: a round shape, “O”. A noun, used on its own in lists and after a colon.")
        case .triangle: return Loc.string("Triangle", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: three straight sides. A noun, used on its own in lists and after a colon.")
        case .square: return Loc.string("Square", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: four straight sides of the same length, joined at right angles. A noun, used on its own in lists and after a colon.")
        case .check: return Loc.string("Check mark", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: a short stroke down and to the right, then a long one up and to the right, “✓”. A noun, used on its own in lists and after a colon.")
        case .caret: return Loc.string("Caret", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: two strokes meeting at the top, like an arrowhead pointing up or the sign “^”. A noun, used on its own in lists and after a colon.")
        case .zigzag: return Loc.string("Zigzag", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: a line that goes up and down in sharp turns, “/\\/\\”. A noun, used on its own in lists and after a colon.")
        case .l: return Loc.string("Letter L", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: a stroke down, then one to the right, like the letter L. A noun, used on its own in lists and after a colon.")
        case .s: return Loc.string("Letter S", comment: "Name of a ready-made shape drawn on the trackpad to run a rule: a curve like the letter S. A noun, used on its own in lists and after a colon.")
        }
    }

    /// The shape's points before they are resampled: y up, in a box of about 1 × 1. A circle and an S are curves,
    /// sampled finely so that the resampling follows them.
    var polyline: [ShapePoint] {
        switch self {
        case .circle:
            // From the top, clockwise.
            return (0..<180).map { i in
                let angle = Double.pi / 2 - 2 * Double.pi * Double(i) / 180
                return ShapePoint(x: 0.5 + 0.5 * cos(angle), y: 0.5 + 0.5 * sin(angle))
            }
        case .triangle:
            return [ShapePoint(x: 0.5, y: 1), ShapePoint(x: 1, y: 0), ShapePoint(x: 0, y: 0)]
        case .square:
            return [ShapePoint(x: 0, y: 1), ShapePoint(x: 1, y: 1), ShapePoint(x: 1, y: 0), ShapePoint(x: 0, y: 0)]
        case .check:
            return [ShapePoint(x: 0, y: 0.45), ShapePoint(x: 0.3, y: 0.1), ShapePoint(x: 1, y: 0.95)]
        case .caret:
            return [ShapePoint(x: 0, y: 0), ShapePoint(x: 0.5, y: 0.8), ShapePoint(x: 1, y: 0)]
        case .zigzag:
            return [ShapePoint(x: 0, y: 0), ShapePoint(x: 0.25, y: 0.6), ShapePoint(x: 0.5, y: 0),
                    ShapePoint(x: 0.75, y: 0.6), ShapePoint(x: 1, y: 0)]
        case .l:
            return [ShapePoint(x: 0, y: 1), ShapePoint(x: 0, y: 0), ShapePoint(x: 0.8, y: 0)]
        case .s:
            // The upper bowl, counterclockwise from its right side over the top to the middle, then the lower bowl,
            // clockwise from the middle over the right side to the bottom left.
            var points: [ShapePoint] = []
            for i in 0...40 {
                let angle = (20.0 + 250.0 * Double(i) / 40) * Double.pi / 180
                points.append(ShapePoint(x: 0.5 + 0.25 * cos(angle), y: 0.75 + 0.25 * sin(angle)))
            }
            for i in 1...40 {
                let angle = (90.0 - 250.0 * Double(i) / 40) * Double.pi / 180
                points.append(ShapePoint(x: 0.5 + 0.25 * cos(angle), y: 0.25 + 0.25 * sin(angle)))
            }
            return points
        }
    }

    var isClosed: Bool {
        switch self {
        case .circle, .triangle, .square: return true
        case .check, .caret, .zigzag, .l, .s: return false
        }
    }
}

/// Every shape a rule may name (ADR-0046). In this step the ready-made ones; own shapes come with `shapes.json`.
public enum ShapeLibrary {
    /// The template of a shape id, built once: nil for an id that is no known shape.
    public static func template(for id: String) -> ShapeTemplate? {
        cache[id]
    }

    /// Every known shape's template, in the order of the list: what a drawing is compared with, whichever are armed.
    static var allTemplates: [ShapeTemplate] { ordered }

    private static let ordered: [ShapeTemplate] = ReadyMadeShape.allCases.compactMap { cache[$0.rawValue] }

    /// Whether `id` names a shape.
    public static func exists(_ id: String) -> Bool {
        cache[id] != nil
    }

    /// The ids of the ready-made shapes, in the order of the list.
    public static var readyMadeIDs: [String] { ReadyMadeShape.allCases.map(\.rawValue) }

    /// The name of a shape in the app's language; nil for an id that is no known shape.
    public static func title(for id: String) -> String? {
        ReadyMadeShape(rawValue: id)?.title
    }

    private static let cache: [String: ShapeTemplate] = {
        var made: [String: ShapeTemplate] = [:]
        for shape in ReadyMadeShape.allCases {
            if let template = ShapeTemplate(id: shape.rawValue, polyline: shape.polyline, closed: shape.isClosed) {
                made[shape.rawValue] = template
            }
        }
        return made
    }()
}
