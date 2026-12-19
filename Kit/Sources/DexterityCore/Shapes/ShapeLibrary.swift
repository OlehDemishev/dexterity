import Foundation

/// A shape to compare a drawing with (ADR-0046): its 64 points, centred and scaled as drawings are, and every way a
/// drawing of it may come out: both directions (unless it is only as drawn) and, for a closed shape, every start. An
/// own shape has one template for all its samples: its score is its best sample's, because the best variant decides.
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
        guard let built = ShapeTemplate.build(polyline: polyline, closed: closed, onlyAsDrawn: onlyAsDrawn,
                                              count: settings.pointCount, starts: settings.closedStarts) else { return nil }
        self.id = id
        self.closed = closed
        self.onlyAsDrawn = onlyAsDrawn
        preview = built.preview
        variants = built.variants
    }

    /// The template of an own shape: every sample is compared, whichever is nearest counts. A sample whose ends meet is a
    /// closed shape (a drawing may start anywhere on it, unless `onlyAsDrawn`). nil if no sample can be compared.
    init?(id: String, samples: [[ShapePoint]], onlyAsDrawn: Bool) {
        var all: [[Double]] = []
        var firstPreview: [ShapePoint]?
        var anyClosed = false
        for sample in samples {
            let closed = ShapeTemplate.endsMeet(sample)
            // A loop that went past its start is cut there; if nothing is left of it, the sample as it is.
            var made: (preview: [ShapePoint], variants: [[Double]])?
            if closed {
                made = ShapeTemplate.build(polyline: ShapeTemplate.withoutOvershoot(sample), closed: true, onlyAsDrawn: onlyAsDrawn,
                                           count: ShapeSettings().pointCount, starts: ShapeSettings.ownClosedStarts)
            }
            if made == nil {
                made = ShapeTemplate.build(polyline: sample, closed: closed, onlyAsDrawn: onlyAsDrawn,
                                           count: ShapeSettings().pointCount, starts: ShapeSettings.ownClosedStarts)
            }
            guard let built = made else { return nil }
            if firstPreview == nil { firstPreview = built.preview }
            anyClosed = anyClosed || closed
            all += built.variants
        }
        guard let firstPreview, !all.isEmpty else { return nil }
        self.id = id
        self.closed = anyClosed
        self.onlyAsDrawn = onlyAsDrawn
        preview = firstPreview
        variants = all
    }

    /// Whether the path's ends are near each other (a drawn circle, triangle or square), by `ShapeSettings.ownClosedGap`.
    static func endsMeet(_ path: [ShapePoint]) -> Bool {
        guard path.count > 2, let first = path.first, let last = path.last else { return false }
        var length = 0.0
        for i in 1..<path.count { length += hypot(path[i].x - path[i - 1].x, path[i].y - path[i - 1].y) }
        guard length > 0, length.isFinite else { return false }
        return hypot(last.x - first.x, last.y - first.y) <= ShapeSettings.ownClosedGap * length
    }

    /// A drawn loop usually goes a little past where it began. The part past the point nearest the start is cut off, so the
    /// shape is one loop and not a loop with a stub: only among the last fifth of the points, and only if that point is
    /// nearer the start than the last one is.
    static func withoutOvershoot(_ sample: [ShapePoint]) -> [ShapePoint] {
        guard sample.count >= 8, let first = sample.first else { return sample }
        let from = sample.count - max(2, sample.count / 5)
        var nearest = sample.count - 1
        var nearestDistance = hypot(sample[nearest].x - first.x, sample[nearest].y - first.y)
        for index in from..<(sample.count - 1) {
            let distance = hypot(sample[index].x - first.x, sample[index].y - first.y)
            if distance < nearestDistance {
                nearest = index
                nearestDistance = distance
            }
        }
        return Array(sample.prefix(nearest + 1))
    }

    private static func build(polyline: [ShapePoint], closed: Bool, onlyAsDrawn: Bool, count n: Int, starts closedStarts: Int)
        -> (preview: [ShapePoint], variants: [[Double]])? {
        var path = polyline
        if closed, let first = polyline.first { path.append(first) }
        guard let source = ShapeNormalizer.resample(xs: path.map(\.x), ys: path.map(\.y), count: n) else { return nil }
        // The preview: the shape in the unit box, y up.
        var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<n {
            minX = min(minX, source[2 * i]); maxX = max(maxX, source[2 * i])
            minY = min(minY, source[2 * i + 1]); maxY = max(maxY, source[2 * i + 1])
        }
        let side = max(maxX - minX, maxY - minY, 1e-12)
        let preview = (0..<n).map { ShapePoint(x: (source[2 * $0] - minX) / side, y: (source[2 * $0 + 1] - minY) / side) }

        var all: [[Double]] = []
        let starts = closed && !onlyAsDrawn ? max(1, closedStarts) : 1
        for directionIsForward in (onlyAsDrawn ? [true] : [true, false]) {
            for k in 0..<starts {
                var points = closed
                    ? ShapeTemplate.loopPoints(path: path, count: n, start: Double(k) / Double(starts), forward: directionIsForward)
                    : (directionIsForward ? source : ShapeTemplate.reversed(source))
                if ShapeNormalizer.normalize(&points) { all.append(points) }
            }
        }
        guard !all.isEmpty else { return nil }
        return (preview, all)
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

/// Every shape a rule may name (ADR-0046): the ready-made ones and the user's own (`shapes.json`), as one value. The
/// engine builds it on the main thread whenever the file changes and hands it to the touch sessions with the triggers;
/// nothing here is global state. Equal libraries are the same shapes, so a reload that changed nothing changes nothing.
public struct ShapeLibrary: Sendable, Hashable, Codable {
    /// The most own shapes that are used; more in the file are kept but not used (the editor says so). With the
    /// ready-made ones that is `ShapeSettings.maxArmedShapes` known shapes.
    public static let maxOwnShapes = 24

    /// The own shapes in use, in the order of the file.
    public let own: [OwnShape]
    private let templates: [ShapeTemplate]
    private let positions: [String: Int]

    /// The ready-made shapes alone.
    public static let readyMade = ShapeLibrary(own: [])

    /// The ready-made templates, built once: they never change.
    private static let readyMadeTemplates: [ShapeTemplate] = ReadyMadeShape.allCases.compactMap { shape in
        ShapeTemplate(id: shape.rawValue, polyline: shape.polyline, closed: shape.isClosed)
    }

    /// - Parameter own: the own shapes the file holds that can be read, in order; the first `maxOwnShapes` are used. A
    ///   shape whose id is a ready-made word or repeats an earlier one's, or that cannot be compared, is left out.
    public init(own shapes: [OwnShape]) {
        var made = Self.readyMadeTemplates
        var used: [OwnShape] = []
        var ids = Set(made.map(\.id))
        for shape in shapes {
            guard !ids.contains(shape.id) else { continue }
            guard used.count < Self.maxOwnShapes else { continue }
            guard let template = ShapeTemplate(id: shape.id, samples: shape.samples, onlyAsDrawn: shape.onlyAsDrawn) else { continue }
            ids.insert(shape.id)
            used.append(shape)
            made.append(template)
        }
        own = used
        templates = made
        var map: [String: Int] = [:]
        for (index, template) in made.enumerated() { map[template.id] = index }
        positions = map
    }

    private enum CodingKeys: String, CodingKey { case own }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(own: try c.decodeIfPresent([OwnShape].self, forKey: .own) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(own, forKey: .own)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(own)
    }

    public static func == (a: ShapeLibrary, b: ShapeLibrary) -> Bool {
        a.own == b.own
    }

    /// The template of a shape id: nil for an id that is no known shape.
    public func template(for id: String) -> ShapeTemplate? {
        positions[id].map { templates[$0] }
    }

    /// Every known shape's template, ready-made first: what a drawing is compared with, whichever are armed.
    var allTemplates: [ShapeTemplate] { templates }

    /// Whether `id` names a shape.
    public func exists(_ id: String) -> Bool {
        positions[id] != nil
    }

    /// The ids of the ready-made shapes, in the order of the list.
    public static var readyMadeIDs: [String] { ReadyMadeShape.allCases.map(\.rawValue) }

    /// The ids of every known shape, ready-made first.
    public var ids: [String] { templates.map(\.id) }

    /// Whether `id` is an own shape in use.
    public func isOwn(_ id: String) -> Bool {
        positions[id].map { $0 >= Self.readyMadeTemplates.count } ?? false
    }

    /// The own shape with this id, if it is in use.
    public func ownShape(_ id: String) -> OwnShape? {
        own.first { $0.id == id }
    }

    /// The name of a shape in the app's language (an own shape's, as its owner wrote it); nil for an id that is no
    /// known shape.
    public func title(for id: String) -> String? {
        if let ready = ReadyMadeShape(rawValue: id) { return ready.title }
        return ownShape(id)?.name
    }

    /// What to call a shape id in a sentence: its name, or for an id no shape has, a word for a shape that is gone
    /// (an own shape the user deleted) or the id as the file has it (a ready-made word that is no shape).
    public func displayName(for id: String) -> String {
        if let title = title(for: id) { return title }
        if OwnShape.isID(id) {
            return Loc.string("Deleted shape", comment: "Name of a drawn shape that no longer exists: it was one of the user's own and was deleted, but a rule still names it. Stands where the shape's name stands, e.g. after “Drawing:”.")
        }
        return id
    }

    /// How alike two known shapes look, 0…1: the better of each one's points scored as a drawing against the other. nil
    /// if either is unknown.
    public func similarity(_ a: String, _ b: String) -> Double? {
        guard let x = template(for: a), let y = template(for: b) else { return nil }
        return max(ShapeMatcher.similarity(x, y), ShapeMatcher.similarity(y, x))
    }

    /// The known shape a new shape looks most like, and how much, if that is `ShapeSettings.minScore` or more: the editor warns
    /// before saving drawings that are already a shape. The shape is judged as it will be stored: the template of all its
    /// `samples` with `onlyAsDrawn`, each sample compared with every rival and every rival with it, as `similarity` does.
    /// `excluding` is a shape being edited (its old samples are no rival). nil if nothing can be compared or nothing is alike.
    public func lookAlike(samples: [[ShapePoint]], onlyAsDrawn: Bool, excluding: String? = nil,
                          settings: ShapeSettings = ShapeSettings()) -> ShapeScore? {
        var best: ShapeScore?
        for sample in samples {
            guard let mine = ShapeTemplate(id: "draft", samples: [sample], onlyAsDrawn: onlyAsDrawn) else { continue }
            for rival in templates where rival.id != excluding {
                let score = max(ShapeMatcher.similarity(mine, rival, settings: settings),
                                ShapeMatcher.similarity(rival, mine, settings: settings))
                if score >= settings.minScore, best == nil || score > best!.score { best = ShapeScore(id: rival.id, score: score) }
            }
        }
        return best
    }
}
