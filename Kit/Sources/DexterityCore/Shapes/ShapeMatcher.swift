import Foundation

/// How a drawing scores against one shape (ADR-0046).
public struct ShapeScore: Hashable, Sendable {
    public var id: String
    /// 1 for the same shape, 0 for one nothing like it.
    public var score: Double

    public init(id: String, score: Double) {
        self.id = id
        self.score = score
    }
}

/// The result of comparing a drawing with the armed shapes: the best, and the next best (nil with one shape armed).
public struct ShapeRanking: Hashable, Sendable {
    public var best: ShapeScore
    public var next: ShapeScore?

    public init(best: ShapeScore, next: ShapeScore?) {
        self.best = best
        self.next = next
    }
}

/// Compares a drawing with shapes the way $1 does (ADR-0046): the path resampled to 64 points, centred, scaled evenly,
/// then compared point by point, the drawing turned by at most `maxRotationDegrees` either way.
///
/// The best turn needs no search. For two centred point lists `a` (the drawing) and `b` (the shape), the sum of the
/// squares of the distances after turning `a` by θ is `Σ|a|² + Σ|b|² - 2 (C cos θ + S sin θ)`, with `C = Σ a·b` and
/// `S = Σ a×b`: smallest at θ = atan2(S, C), and falling steadily towards it from either side, so the best turn
/// within the limit is that angle held to the limit. One pass over the points per variant (direction, start of a
/// closed shape) finds it; the mean distance, the score's measure, is worked out once for the winner.
public enum ShapeMatcher {
    /// The drawing, resampled and normalized, ready to compare; nil if it has no length or no size.
    static func prepare(_ path: ShapePath, settings: ShapeSettings) -> [Double]? {
        prepare(xs: path.xs, ys: path.ys, settings: settings)
    }

    /// The same for a path given as coordinates (a drawing the editor holds).
    static func prepare(xs: [Double], ys: [Double], settings: ShapeSettings) -> [Double]? {
        guard var points = ShapeNormalizer.resample(xs: xs, ys: ys, count: settings.pointCount),
              ShapeNormalizer.normalize(&points) else { return nil }
        return points
    }

    /// The score of a prepared drawing against a template: the best of its variants, the drawing turned as the
    /// limit allows.
    static func score(of drawing: [Double], against template: ShapeTemplate, settings: ShapeSettings) -> Double {
        let n = drawing.count / 2
        guard n > 1 else { return 0 }
        let limit = settings.maxRotationDegrees * Double.pi / 180
        var bestFit = -Double.infinity
        var bestVariant = 0
        var bestAngle = 0.0
        for (index, variant) in template.variants.enumerated() where variant.count == drawing.count {
            var c = 0.0, s = 0.0
            for i in 0..<n {
                let ax = drawing[2 * i], ay = drawing[2 * i + 1]
                let bx = variant[2 * i], by = variant[2 * i + 1]
                c += ax * bx + ay * by
                s += ax * by - ay * bx
            }
            let angle = min(max(atan2(s, c), -limit), limit)
            let fit = c * cos(angle) + s * sin(angle)
            if fit > bestFit {
                bestFit = fit
                bestVariant = index
                bestAngle = angle
            }
        }
        guard bestFit.isFinite, settings.zeroDistance > 0 else { return 0 }
        let variant = template.variants[bestVariant]
        let cosA = cos(bestAngle), sinA = sin(bestAngle)
        var total = 0.0
        for i in 0..<n {
            let ax = drawing[2 * i], ay = drawing[2 * i + 1]
            let rx = ax * cosA - ay * sinA, ry = ax * sinA + ay * cosA
            let dx = rx - variant[2 * i], dy = ry - variant[2 * i + 1]
            total += (dx * dx + dy * dy).squareRoot()
        }
        let distance = total / Double(n)
        // `min(1, .nan)` is 1 in Swift: a perfect score. A distance that is no number is no match.
        guard distance.isFinite else { return 0 }
        return max(0, min(1, 1 - distance / settings.zeroDistance))
    }

    /// Every template's score for the path, best first. Nil if the path cannot be compared.
    static func scores(of path: ShapePath, against templates: [ShapeTemplate], settings: ShapeSettings) -> [ShapeScore]? {
        guard let drawing = prepare(path, settings: settings) else { return nil }
        return scores(ofPrepared: drawing, against: templates, settings: settings)
    }

    static func scores(ofPrepared drawing: [Double], against templates: [ShapeTemplate], settings: ShapeSettings) -> [ShapeScore] {
        templates.map { ShapeScore(id: $0.id, score: score(of: drawing, against: $0, settings: settings)) }
            .sorted { $0.score > $1.score }
    }

    /// The best two of `scores`, best first (they are sorted).
    static func ranking(_ scores: [ShapeScore]) -> ShapeRanking? {
        guard let best = scores.first else { return nil }
        return ShapeRanking(best: best, next: scores.count > 1 ? scores[1] : nil)
    }

    /// Whether `ranking` is a match: a score of at least `minScore`, and `minMargin` above the next shape's.
    static func isMatch(_ ranking: ShapeRanking, settings: ShapeSettings) -> Bool {
        guard ranking.best.score >= settings.minScore else { return false }
        guard let next = ranking.next else { return true }
        return ranking.best.score - next.score >= settings.minMargin
    }

    /// How alike two shapes are: the score of one's points as a drawing against the other. For tests and for the
    /// editor's warning about shapes that look alike.
    public static func similarity(_ a: ShapeTemplate, _ b: ShapeTemplate, settings: ShapeSettings = ShapeSettings()) -> Double {
        guard let drawing = a.variants.first else { return 0 }
        return score(of: drawing, against: b, settings: settings)
    }
}
