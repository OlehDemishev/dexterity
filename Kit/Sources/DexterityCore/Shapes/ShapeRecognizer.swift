import Foundation

/// How a drawing begins (ADR-0046): one finger while exactly these modifier keys are held, or 3, 4 or 5 fingers.
public struct ShapeWay: Hashable, Sendable {
    public var fingers: Int
    /// The keys held, for one finger; none for 3-5 fingers.
    public var keys: ModifierKeys

    public init(fingers: Int, keys: ModifierKeys = []) {
        self.fingers = fingers
        self.keys = keys
    }

    /// The ways a rule may have: one finger with at least one key, or 3-5 fingers with none. One finger without keys
    /// would be every movement of the pointer, two fingers every scroll, and keys with 3-5 fingers are not offered.
    public var isValid: Bool {
        fingers == 1 ? !keys.isEmpty : (3...5).contains(fingers) && keys.isEmpty
    }
}

/// What came of a finished drawing, for the touch visualizer (ADR-0046).
public enum ShapeOutcome: Hashable, Sendable {
    /// The best of the armed shapes, and the next one if another was armed.
    case matched(best: ShapeScore, next: ShapeScore?)
    /// Not a shape of the armed ones, and why.
    case missed(GestureMiss)
}

/// The drawing of a touch and what came of it, for the touch visualizer: the path in the trackpad's own coordinates
/// (0…1, y up), as the fingers moved.
public struct ShapeReadout: Hashable, Sendable {
    public var points: [ShapePoint]
    /// nil while the drawing goes on.
    public var outcome: ShapeOutcome?

    public init(points: [ShapePoint], outcome: ShapeOutcome? = nil) {
        self.points = points
        self.outcome = outcome
    }

    /// One sentence, in the app's language: the shape and its score, or why it is none.
    public var sentence: String? {
        switch outcome {
        case nil:
            return nil
        case .missed(let miss)?:
            return miss.message
        case .matched(let best, let next)?:
            let name = ShapeLibrary.title(for: best.id) ?? best.id
            let score = Loc.percent(Int((best.score * 100).rounded()))
            guard let next else {
                return Loc.format("Drawn: %1$@, %2$@.", name, score, comment: "Touch Visualizer: a drawing was recognized as this shape. %1$@ is the shape's name, e.g. “Circle”; %2$@ is how well the drawing fits it, a percentage, e.g. “92%”.")
            }
            let otherName = ShapeLibrary.title(for: next.id) ?? next.id
            let otherScore = Loc.percent(Int((next.score * 100).rounded()))
            return Loc.format("Drawn: %1$@, %2$@ (next: %3$@, %4$@).", name, score, otherName, otherScore, comment: "Touch Visualizer: a drawing was recognized as this shape. %1$@ is the shape's name, e.g. “Circle”; %2$@ is how well the drawing fits it, a percentage, e.g. “92%”; %3$@ and %4$@ are the next best armed shape and its percentage.")
        }
    }
}

/// A drawn shape (#61, ADR-0046). Discrete, decided at the end of the drawing, after everything else has had its chance:
/// priority 40, GestureArbiter rule 15.
///
/// - **One finger with keys held** (`way.keys`): the drawing begins at the first frame with exactly those keys and one
///   finger down, so the finger may already rest. It ends when the finger lifts or the keys are let go, whichever is
///   first, and is decided then. A second finger landing cancels it. The frames' keys (`TouchFrame.keys`) say nothing
///   else: a frame without them is a frame with no key held.
/// - **3-5 fingers**: the drawing is the path of the fingers' centre from the frame all of them are down to the first
///   frame fewer are (or the lift). More fingers, or other ones, cancel it.
/// - It is no shape if it takes longer than `maxDuration`, is shorter than `minLength` or smaller than `minExtent`, or is
///   nearly a straight line. Otherwise the path is compared with the armed shapes (`ShapeMatcher`): it fires with a
///   score of at least `minScore` and `minMargin` above the next armed shape's.
/// - The buffer of the path is reserved once and holds at most `maxPoints`; a frame adds one point or none, and nothing
///   is allocated until the comparison at the end.
/// - One drawing per touch: whatever it comes to, it is decided once, and keys pressed again later in the same touch
///   begin nothing.
public final class ShapeRecognizer: GestureRecognizer {
    public let way: ShapeWay
    public let shapeIDs: [String]
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    /// What came of the drawing, once it is decided; nil while it goes on and when it never began.
    public private(set) var outcome: ShapeOutcome?
    public var id: String { "shape.\(way.fingers).\(way.keys.rawValue)" }
    public var kind: GestureKind? { .shape(fingers: way.fingers) }
    /// After the tap (30): decided at the end, when everything else has had its chance.
    public var priority: Int { 40 }

    private let templates: [ShapeTemplate]
    private let scale: (x: Double, y: Double)
    private var path: ShapePath
    private var drawing = false
    private var decided = false
    private var maxFingers = 0
    /// The ids of the fingers when the drawing began (room for five, reserved once).
    private var ids: [Int] = []

    /// - Parameters:
    ///   - shapes: the shape ids armed for this way; an id that names no shape is left out.
    public init(way: ShapeWay, shapes: Set<String>, device: TouchDevice? = nil, settings: GestureSettings) {
        self.way = way
        self.device = device
        self.settings = settings
        let known = shapes.sorted().compactMap { ShapeLibrary.template(for: $0) }
        templates = known
        shapeIDs = known.map(\.id)
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        let reportsSize = (device?.width ?? 0) > 1 && (device?.height ?? 0) > 1
        let shape = settings.shapes
        path = ShapePath(capacity: shape.maxPoints, minStep: reportsSize ? shape.minStepMM : shape.minStepNormalized)
        ids.reserveCapacity(5)
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        outcome = nil
        drawing = false
        decided = false
        maxFingers = 0
        ids.removeAll(keepingCapacity: true)
        path.removeAll()
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        let count = frame.touches.count
        maxFingers = max(maxFingers, count)
        if way.fingers == 1 {
            updateWithKeys(frame, count: count)
        } else {
            updateWithFingers(frame, count: count)
        }
    }

    private func updateWithKeys(_ frame: TouchFrame, count: Int) {
        if count > 1 {
            fail(.shapeSecondFinger)
            return
        }
        guard count == 1 else { return }
        let held = frame.keys ?? []
        let matches = held == way.keys
        if !drawing {
            guard matches else { return }
            drawing = true
            ids.removeAll(keepingCapacity: true)
            ids.append(frame.touches[0].id)
        } else {
            if !ids.contains(frame.touches[0].id) {
                // Another finger in the place of the first: no longer one drawing.
                fail(.shapeSecondFinger)
                return
            }
            guard matches else {
                // The keys are let go: the drawing ends here.
                decide()
                return
            }
        }
        addPoint(frame)
    }

    private func updateWithFingers(_ frame: TouchFrame, count: Int) {
        if count > way.fingers {
            fail(.tooManyFingers(touched: count))
            return
        }
        guard count > 0 else { return }
        if !drawing {
            guard count == way.fingers else { return }
            drawing = true
            ids.removeAll(keepingCapacity: true)
            for touch in frame.touches { ids.append(touch.id) }
        } else {
            if count < way.fingers {
                // The first finger to lift ends the drawing: the centre of the rest would jump.
                decide()
                return
            }
            for touch in frame.touches where !ids.contains(touch.id) {
                fail(.shapeSecondFinger)
                return
            }
        }
        addPoint(frame)
    }

    /// The centre of the frame's fingers, in millimetres where the device reports its size.
    private func addPoint(_ frame: TouchFrame) {
        var x = 0.0, y = 0.0
        for touch in frame.touches {
            x += touch.x
            y += touch.y
        }
        let n = Double(frame.touches.count)
        x = x / n * scale.x
        y = y / n * scale.y
        if settings.invertY { y = -y }
        path.add(x: x, y: y, at: frame.timestamp)
        if path.duration > settings.shapes.maxDuration {
            decided = true
            let miss = GestureMiss.shapeTooSlow(seconds: path.duration, limit: settings.shapes.maxDuration)
            outcome = .missed(miss)
            fail(miss)
        }
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        if drawing {
            decide()
        } else if way.fingers == 1 {
            fail(.shapeKeysNotHeld(keys: way.keys.symbols))
        } else {
            fail(.tooFewFingers(touched: maxFingers))
        }
    }

    /// Pause or sleep (ADR-0046): a drawing under way is dropped, and nothing of the touch fires after it.
    public func interrupt() {
        guard state == .possible else { return }
        fail(.shapeInterrupted)
    }

    /// The trackpad was clicked during the touch (GestureArbiter `noteClick`): a click and a drag, not a drawing.
    public func clicked() {
        guard state == .possible else { return }
        fail(.shapeClicked)
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
        if drawing, outcome == nil { outcome = .missed(reason) }
    }

    /// The comparison, once, at the end of the drawing.
    private func decide() {
        guard !decided else { return }
        decided = true
        let shape = settings.shapes
        let millimetres = scale.x != 1 || scale.y != 1
        let minLength = millimetres ? shape.minLengthMM : shape.minLengthNormalized
        let minExtent = millimetres ? shape.minExtentMM : shape.minExtentNormalized
        if path.overflowed || path.duration > shape.maxDuration {
            fail(.shapeTooSlow(seconds: path.duration, limit: shape.maxDuration))
            return
        }
        if path.length < minLength {
            fail(.shapeTooShort(length: path.length, needed: minLength, inMillimetres: millimetres))
            return
        }
        if path.extent < minExtent {
            fail(.shapeTooSmall(size: path.extent, needed: minExtent, inMillimetres: millimetres))
            return
        }
        if path.isStraight(deviation: shape.straightDeviation) {
            fail(.shapeStraightLine)
            return
        }
        guard let scores = ShapeMatcher.scores(of: path, against: templates, settings: shape),
              let ranking = ShapeMatcher.ranking(scores) else {
            fail(.shapeTooSmall(size: path.extent, needed: minExtent, inMillimetres: millimetres))
            return
        }
        if ShapeMatcher.isMatch(ranking, settings: shape) {
            outcome = .matched(best: ranking.best, next: ranking.next)
            state = .recognized(.trackpadShape(shape: ranking.best.id, fingers: way.fingers,
                                               modifiers: way.keys.isEmpty ? nil : way.keys))
            return
        }
        let first = ranking.best
        if let next = ranking.next, first.score >= shape.minScore {
            fail(.shapeBetween(first: first.id, firstScore: first.score, second: next.id, secondScore: next.score))
        } else {
            fail(.shapeLikeNone(closest: first.id, score: first.score))
        }
    }

    /// The drawing so far and what came of it, in the trackpad's own coordinates, for the touch visualizer. Allocates:
    /// only the visualizer asks.
    public var readout: ShapeReadout? {
        guard !path.isEmpty else { return nil }
        let flip = settings.invertY
        let points = path.points.map { point in
            ShapePoint(x: point.x / scale.x, y: (flip ? -point.y : point.y) / scale.y)
        }
        return ShapeReadout(points: points, outcome: outcome)
    }
}
