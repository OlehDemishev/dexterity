import Foundation
@testable import DexterityCore

/// A small deterministic random generator, so a synthetic drawing is the same on every machine.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
}

/// How a person might draw a shape: its size, tilt, direction, start, hand tremor and speed.
struct DrawnShape {
    var shape: ReadyMadeShape
    /// A shape of one's own instead of `shape`: its polyline (y up, any box) and whether its ends meet.
    var custom: (polyline: [ShapePoint], closed: Bool)?
    /// The longer side of the shape, millimetres.
    var size = 50.0
    /// Degrees, counterclockwise.
    var tilt = 0.0
    var reversed = false
    /// Where on a closed shape the drawing starts, 0…1 of its way round.
    var start = 0.0
    /// Hand tremor: the size of a slow wobble and of a quick jitter, as fractions of `size`.
    var wobble = 0.02
    var jitter = 0.004
    /// Millimetres per second and frames per second.
    var speed = 150.0
    var frameRate = 100.0
    var seed: UInt64 = 1

    /// The path in millimetres, one point every `step`.
    func path() -> [(x: Double, y: Double)] {
        var rng = SeededRandom(seed: seed)
        var polyline = custom?.polyline ?? shape.polyline
        let isClosed = custom?.closed ?? shape.isClosed
        if isClosed, let first = polyline.first { polyline.append(first) }
        // Cumulative length.
        var cumulative = [0.0]
        for i in 1..<polyline.count {
            cumulative.append(cumulative[i - 1] + hypot(polyline[i].x - polyline[i - 1].x, polyline[i].y - polyline[i - 1].y))
        }
        let total = cumulative[cumulative.count - 1]
        // Walk the shape (a closed one from `start`, a little over the whole way round).
        let overlap = isClosed ? 0.04 : 0
        let count = 400
        var raw: [(Double, Double)] = []
        for i in 0..<count {
            var along = Double(i) / Double(count - 1)
            if reversed { along = 1 - along }
            var fraction = isClosed ? start + along * (1 + overlap) : along
            if isClosed { fraction -= fraction.rounded(.down) }
            let d = fraction * total
            var k = 0
            while k < polyline.count - 2, cumulative[k + 1] < d { k += 1 }
            let len = cumulative[k + 1] - cumulative[k]
            let t = len > 0 ? (d - cumulative[k]) / len : 0
            let a = polyline[k], b = polyline[k + 1]
            let x: Double = a.x + t * (b.x - a.x)
            let y: Double = a.y + t * (b.y - a.y)
            raw.append((x, y))
        }
        // Centre, scale, tilt.
        let xs: [Double] = raw.map { $0.0 }, ys: [Double] = raw.map { $0.1 }
        let side: Double = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        let angle = tilt * Double.pi / 180
        let phases = (0..<4).map { _ in (rng.between(0, 6.28), rng.between(0, 6.28)) }
        var out: [(x: Double, y: Double)] = []
        for (i, point) in raw.enumerated() {
            let u = Double(i) / Double(count - 1)
            var x = (point.0 - 0.5) * size / side, y = (point.1 - 0.5) * size / side
            // A slow wobble (two frequencies) and a quick jitter.
            let turn: Double = 2 * Double.pi * u
            let slowX: Double = sin(turn * 1.3 + phases[0].0), fastX: Double = sin(turn * 3.1 + phases[1].0)
            let slowY: Double = sin(turn * 1.7 + phases[0].1), fastY: Double = sin(turn * 2.9 + phases[1].1)
            x += size * wobble * (slowX + 0.5 * fastX)
            y += size * wobble * (slowY + 0.5 * fastY)
            x += size * jitter * rng.between(-1, 1)
            y += size * jitter * rng.between(-1, 1)
            let c: Double = cos(angle), s: Double = sin(angle)
            let turnedX: Double = x * c - y * s
            let turnedY: Double = x * s + y * c
            out.append((x: turnedX, y: turnedY))
        }
        return out
    }

    /// The frames of the drawing on a device, `fingers` fingers moving together (their offsets from the centre as
    /// fingers rest), with `keys` held while the finger moves; the lift is the last frame.
    func frames(device: TouchDevice, fingers: Int = 1, keys: ModifierKeys? = nil, startTime: Double = 0) -> [TouchFrame] {
        let path = path()
        var length = 0.0
        var points: [(x: Double, y: Double, t: Double)] = []
        for (i, p) in path.enumerated() {
            if i > 0 { length += hypot(p.x - path[i - 1].x, p.y - path[i - 1].y) }
            points.append((p.x, p.y, length / speed))
        }
        let width = device.width ?? 160, height = device.height ?? 115
        // Fingers spread over about 40 mm.
        // In small typed steps: CI's compiler gives up on it as one expression.
        var offsets: [(x: Double, y: Double)] = []
        for i in 0..<fingers {
            let across: Double = fingers == 1 ? 0 : Double(i - fingers / 2) * 14
            let along: Double = fingers == 1 ? 0 : Double(i % 2) * 6
            offsets.append((x: across, y: along))
        }
        let duration = points.last?.t ?? 0
        var frames: [TouchFrame] = []
        var t = 0.0
        var index = 0
        while t <= duration {
            while index < points.count - 1, points[index + 1].t <= t { index += 1 }
            let p = points[index]
            var touches: [TouchPoint] = []
            for (n, offset) in offsets.enumerated() {
                let x: Double = 80 + p.x + offset.x
                let y: Double = 57 + p.y + offset.y
                touches.append(TouchPoint(id: n + 1, x: x / width, y: y / height))
            }
            frames.append(TouchFrame(timestamp: startTime + t, touches: touches, device: device.id, pressed: false, keys: keys))
            t += 1 / frameRate
        }
        frames.append(TouchFrame(timestamp: startTime + t + 0.01, touches: [], device: device.id, pressed: false, keys: keys == nil ? nil : []))
        return frames
    }
}

/// Shapes of one's own for tests (ADR-0046): a few open and closed polylines no ready-made shape is, and a way to draw a
/// shape of them from noisy drawings, as a person records one.
enum OwnTestShapes {
    static let u = [ShapePoint(x: 0, y: 1), ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0), ShapePoint(x: 1, y: 1)]
    static let z = [ShapePoint(x: 0, y: 1), ShapePoint(x: 1, y: 1), ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0)]
    static let n = [ShapePoint(x: 0, y: 0), ShapePoint(x: 0, y: 1), ShapePoint(x: 1, y: 0), ShapePoint(x: 1, y: 1)]
    /// A tall ellipse, twice as tall as wide, from the top, clockwise.
    static let tallEllipse: [ShapePoint] = (0..<120).map { i in
        let angle = Double.pi / 2 - 2 * Double.pi * Double(i) / 120
        return ShapePoint(x: 0.5 + 0.5 * cos(angle), y: 0.5 + 1.0 * sin(angle))
    }

    /// A shape of one's own, from `samples` noisy drawings of `polyline`.
    static func make(_ name: String, _ polyline: [ShapePoint], closed: Bool = false, onlyAsDrawn: Bool = false,
                     samples: Int = 2) -> OwnShape {
        var made: [[ShapePoint]] = []
        for seed in 0..<samples {
            var drawing = DrawnShape(shape: .circle)
            drawing.custom = (polyline, closed)
            drawing.size = 50
            drawing.wobble = 0.012
            drawing.jitter = 0.003
            drawing.seed = UInt64(100 + seed)
            made.append(OwnShape.sample(from: drawing.path().map { ShapePoint(x: $0.x, y: $0.y) }) ?? [])
        }
        return OwnShape(name: name, onlyAsDrawn: onlyAsDrawn, samples: made)
    }

    /// Four shapes of one's own, none of them a ready-made shape.
    static var library: ShapeLibrary {
        ShapeLibrary(own: [make("U", u), make("Z", z), make("N", n), make("Tall", tallEllipse, closed: true)])
    }
}
