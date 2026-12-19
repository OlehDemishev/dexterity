import Foundation

/// A point of a shape, in whatever unit its path is in.
public struct ShapePoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// The finger's path while it draws (ADR-0046): what the recognizer collects, one point per frame that moved. Its arrays
/// are reserved once, for the most points a drawing may have, and never grow: a frame adds one point or none.
struct ShapePath {
    private(set) var xs: [Double] = []
    private(set) var ys: [Double] = []
    /// The time the finger began to move (the last frame it was still at its first point), and the newest frame time.
    /// Time the keys or the landing took before that does not count.
    private(set) var startTime = 0.0
    private(set) var endTime = 0.0
    /// The path has left its first point: the clock of the drawing runs from `startTime`.
    private(set) var moved = false
    /// The length of the path so far, and the box around it.
    private(set) var length = 0.0
    private(set) var minX = 0.0, maxX = 0.0, minY = 0.0, maxY = 0.0
    /// A frame did not fit: the drawing has more points than the buffer holds.
    private(set) var overflowed = false
    private let capacity: Int
    private let minStep: Double

    init(capacity: Int, minStep: Double) {
        self.capacity = capacity
        self.minStep = minStep
        xs.reserveCapacity(capacity)
        ys.reserveCapacity(capacity)
    }

    var count: Int { xs.count }
    var isEmpty: Bool { xs.isEmpty }
    /// How long the drawing took from its first real movement to `end`, the time of the frame that ends it. Zero while
    /// the finger has not moved.
    func duration(until end: Double) -> Double { moved ? max(0, end - startTime) : 0 }
    /// The longer side of the box around the path.
    var extent: Double { count == 0 ? 0 : max(maxX - minX, maxY - minY) }

    /// Forgets the drawing; keeps the buffers.
    mutating func removeAll() {
        xs.removeAll(keepingCapacity: true)
        ys.removeAll(keepingCapacity: true)
        length = 0
        overflowed = false
        startTime = 0
        endTime = 0
        moved = false
    }

    /// One frame of the drawing. A point too near the last one is dropped (a finger at rest makes none), but the time
    /// goes on. No allocation: the buffers were reserved.
    mutating func add(x: Double, y: Double, at time: Double) {
        // A value that is not a number would poison the length and the box: the frame is ignored. A buffer of no
        // room takes not even a first point.
        guard x.isFinite, y.isFinite, time.isFinite, capacity > 0 else { return }
        if xs.isEmpty {
            startTime = time
            minX = x; maxX = x; minY = y; maxY = y
        }
        endTime = time
        if let lastX = xs.last, let lastY = ys.last {
            let dx = x - lastX, dy = y - lastY
            let step = (dx * dx + dy * dy).squareRoot()
            guard step >= minStep else {
                if !moved { startTime = time }
                return
            }
            if !moved { moved = true }
            guard xs.count < capacity else {
                overflowed = true
                return
            }
            length += step
        }
        xs.append(x)
        ys.append(y)
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y)
    }

    /// The path leaves the straight line between its ends by less than `deviation` of its length. A path whose ends are
    /// near each other (a loop) is never straight.
    func isStraight(deviation: Double) -> Bool {
        guard count >= 2, length > 0 else { return false }
        let ax = xs[0], ay = ys[0]
        let bx = xs[count - 1] - ax, by = ys[count - 1] - ay
        let chord = (bx * bx + by * by).squareRoot()
        guard chord >= 0.5 * length else { return false }
        var farthest = 0.0
        for i in 1..<count {
            let px = xs[i] - ax, py = ys[i] - ay
            farthest = max(farthest, abs(px * by - py * bx) / chord)
        }
        return farthest < deviation * length
    }

    /// The path's points as they are, for drawing it.
    var points: [ShapePoint] {
        (0..<count).map { ShapePoint(x: xs[$0], y: ys[$0]) }
    }
}

/// A path resampled to `n` points at equal distances, moved to its centre and scaled so that the root of the mean of
/// the squares of its points' distances from the centre is 1: evenly in both directions, and the same however the
/// drawing is turned, so a tilted square is as big as a straight one. Interleaved x, y.
enum ShapeNormalizer {
    /// Resamples a polyline given by `xs`, `ys`; nil if it has no length.
    static func resample(xs: [Double], ys: [Double], count n: Int) -> [Double]? {
        guard xs.count == ys.count, xs.count >= 2, n >= 2 else { return nil }
        var total = 0.0
        for i in 1..<xs.count { total += hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1]) }
        guard total > 0, total.isFinite else { return nil }
        let step = total / Double(n - 1)
        var out = [Double]()
        out.reserveCapacity(2 * n)
        out.append(xs[0]); out.append(ys[0])
        var accumulated = 0.0
        var px = xs[0], py = ys[0]
        var i = 1
        while i < xs.count, out.count < 2 * n {
            let qx = xs[i], qy = ys[i]
            let d = hypot(qx - px, qy - py)
            if d > 0, accumulated + d >= step {
                let t = (step - accumulated) / d
                let nx = px + t * (qx - px), ny = py + t * (qy - py)
                out.append(nx); out.append(ny)
                px = nx; py = ny
                accumulated = 0
            } else {
                accumulated += d
                px = qx; py = qy
                i += 1
            }
        }
        // Rounding may leave the last point out.
        while out.count < 2 * n {
            out.append(xs[xs.count - 1]); out.append(ys[ys.count - 1])
        }
        return out
    }

    /// Centres `points` (interleaved) on their mean and scales them to a root-mean-square distance of 1. False if all
    /// points are one.
    @discardableResult
    static func normalize(_ points: inout [Double]) -> Bool {
        let n = points.count / 2
        guard n > 0 else { return false }
        var cx = 0.0, cy = 0.0
        for i in 0..<n { cx += points[2 * i]; cy += points[2 * i + 1] }
        cx /= Double(n); cy /= Double(n)
        var sum = 0.0
        for i in 0..<n {
            points[2 * i] -= cx
            points[2 * i + 1] -= cy
            sum += points[2 * i] * points[2 * i] + points[2 * i + 1] * points[2 * i + 1]
        }
        let rms = (sum / Double(n)).squareRoot()
        guard rms > 1e-12, rms.isFinite else { return false }
        for i in 0..<(2 * n) { points[i] /= rms }
        return true
    }
}
