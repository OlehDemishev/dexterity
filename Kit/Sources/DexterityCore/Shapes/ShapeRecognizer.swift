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
    public var sentence: String? { sentence(shapes: .readyMade) }

    /// The sentence, with the names of `shapes` (own shapes are named by their owner).
    public func sentence(shapes: ShapeLibrary) -> String? {
        switch outcome {
        case nil:
            return nil
        case .missed(let miss)?:
            return miss.message(shapes: shapes)
        case .matched(let best, let next)?:
            let name = shapes.displayName(for: best.id)
            let score = Loc.percent(Int((best.score * 100).rounded()))
            guard let next else {
                return Loc.format("Drawn: %1$@, %2$@.", name, score, comment: "Touch Visualizer: a drawing was recognized as this shape. %1$@ is the shape's name, e.g. “Circle”; %2$@ is how well the drawing fits it, a percentage, e.g. “92%”.")
            }
            let otherName = shapes.displayName(for: next.id)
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
public final class ShapeRecognizer: AnchoredRecognizer {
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

    /// Every known shape (ready-made and own): a drawing is compared with all of them, so a sloppy square never runs a
    /// circle rule just because no square rule exists. Only `shapeIDs` can fire.
    private let templates: [ShapeTemplate]
    /// Recording a new shape (ADR-0046) instead of recognizing one: the drawing is checked the same way and, if it passes,
    /// kept (`captured`) instead of compared. With one finger, at least one key must be held, the same ones for the whole
    /// drawing: one finger with no key is only pointing and gives nothing, not even a reason.
    private let capturing: Bool
    /// The keys held when a capturing one-finger drawing began.
    private var drawnKeys: ModifierKeys = []
    /// The drawing of a capturing recognizer once it passed every check, as a sample (`OwnShape.sample`).
    public private(set) var captured: [ShapePoint]?
    private let scale: (x: Double, y: Double)
    /// The device reports its size: the path is in millimetres and the limits are too. One value for every check.
    private let inMillimetres: Bool
    private var path: ShapePath
    private var drawing = false
    private var decided = false
    private var maxFingers = 0
    /// The ids of the fingers when the drawing began (room for five, reserved once).
    private var ids: [Int] = []

    /// - Parameters:
    ///   - shapes: the shape ids armed for this way; an id that names no shape is left out.
    ///   - library: the known shapes; a drawing is compared with every one of them.
    public init(way: ShapeWay, shapes: Set<String>, library: ShapeLibrary = .readyMade, device: TouchDevice? = nil,
                settings: GestureSettings) {
        self.way = way
        self.device = device
        self.settings = settings
        capturing = false
        let known = shapes.sorted().compactMap { library.template(for: $0) }
        templates = library.allTemplates
        shapeIDs = known.map(\.id)
        let reportsSize = (device?.width ?? 0) > 1 && (device?.height ?? 0) > 1
        inMillimetres = reportsSize
        scale = reportsSize ? (device?.millimetreScale ?? (x: 1, y: 1)) : (x: 1, y: 1)
        let shape = settings.shapes
        path = ShapePath(capacity: shape.maxPoints, minStep: reportsSize ? shape.minStepMM : shape.minStepNormalized)
        ids.reserveCapacity(5)
    }

    /// A recognizer that records a drawing for a new shape (ADR-0046): `fingers` is 1 (any keys, or none) or 3-5, and it
    /// compares nothing.
    public init(capturingWith fingers: Int, device: TouchDevice? = nil, settings: GestureSettings) {
        way = ShapeWay(fingers: fingers)
        self.device = device
        self.settings = settings
        capturing = true
        templates = []
        shapeIDs = []
        let reportsSize = (device?.width ?? 0) > 1 && (device?.height ?? 0) > 1
        inMillimetres = reportsSize
        scale = reportsSize ? (device?.millimetreScale ?? (x: 1, y: 1)) : (x: 1, y: 1)
        let shape = settings.shapes
        path = ShapePath(capacity: shape.maxPoints, minStep: reportsSize ? shape.minStepMM : shape.minStepNormalized)
        ids.reserveCapacity(5)
    }

    /// The drawing so far is the same whichever shapes are armed for it.
    func takeOver(_ old: GestureRecognizer) -> Bool {
        guard let old = old as? ShapeRecognizer else { return false }
        state = old.state
        miss = old.miss
        outcome = old.outcome
        captured = old.captured
        drawnKeys = old.drawnKeys
        path = old.path
        drawing = old.drawing
        decided = old.decided
        maxFingers = old.maxFingers
        ids = old.ids
        return true
    }

    public func begin(at frame: TouchFrame) {
        captured = nil
        state = .possible
        miss = nil
        outcome = nil
        drawing = false
        decided = false
        maxFingers = 0
        drawnKeys = []
        ids.removeAll(keepingCapacity: true)
        path.removeAll()
    }

    /// A drawing that counts is under way (keys held with one finger, or the fingers of the way), and nothing has ended it:
    /// what a sheet shows live. Millimetres where the device reports its size, y up (`liveBox` is its size).
    public var isLive: Bool { capturing && drawing && state == .possible }

    /// The path so far (allocates: ask only when it is to be shown), with the size of the trackpad's area in the same units
    /// and y up from the bottom edge, whatever `invertY` says.
    public var livePath: (points: [ShapePoint], width: Double, height: Double)? {
        guard isLive else { return nil }
        let width = inMillimetres ? scale.x : 1
        let height = inMillimetres ? scale.y : 1
        var points = path.points
        if settings.invertY {
            for index in points.indices { points[index].y += height }
        }
        return (points, width, height)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        let count = frame.touches.count
        maxFingers = max(maxFingers, count)
        // A drag is never a drawing: with the button down the touch is out, also when it went down before the touch
        // began. A frame that does not say fails too: missing information means no.
        // One finger with no key, recording a shape: only pointing, whatever the button does.
        // Fingers other than this recognizer's count, before it began: not its business, so a click while pointing (on Save)
        // is no rejected drawing.
        let pointing = capturing && !drawing && (way.fingers == 1 ? (frame.keys ?? []).isEmpty : count != way.fingers)
        if count > 0, !pointing {
            if frame.pressed == true {
                fail(.shapeClicked)
                return
            }
            if frame.pressed == nil {
                fail(.shapeButtonUnknown)
                return
            }
        }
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
        let matches = capturing ? (!held.isEmpty && (!drawing || held == drawnKeys)) : held == way.keys
        if !drawing {
            guard matches else { return }
            drawing = true
            drawnKeys = held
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
                decide(at: frame.timestamp)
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
                decide(at: frame.timestamp)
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
        if path.overflowed {
            decided = true
            fail(.shapeTooManyPoints(limit: settings.shapes.maxPoints))
            return
        }
        let taken = path.duration(until: frame.timestamp)
        if taken > settings.shapes.maxDuration {
            decided = true
            fail(.shapeTooSlow(seconds: taken, limit: settings.shapes.maxDuration))
        }
    }


    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        if drawing {
            decide(at: timestamp)
        } else if way.fingers == 1 {
            if !capturing { fail(.shapeKeysNotHeld(keys: way.keys.symbols)) }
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

    /// The comparison, once, at the end of the drawing: `end` is the time of the frame that ends it.
    private func decide(at end: Double) {
        guard !decided else { return }
        decided = true
        let shape = settings.shapes
        let minLength = inMillimetres ? shape.minLengthMM : shape.minLengthNormalized
        let minExtent = inMillimetres ? shape.minExtentMM : shape.minExtentNormalized
        if path.overflowed {
            fail(.shapeTooManyPoints(limit: shape.maxPoints))
            return
        }
        let taken = path.duration(until: end)
        if taken > shape.maxDuration {
            fail(.shapeTooSlow(seconds: taken, limit: shape.maxDuration))
            return
        }
        if path.length < minLength {
            fail(.shapeTooShort(length: path.length, needed: minLength, inMillimetres: inMillimetres))
            return
        }
        if path.extent < minExtent {
            fail(.shapeTooSmall(size: path.extent, needed: minExtent, inMillimetres: inMillimetres))
            return
        }
        if path.isStraight(deviation: shape.straightDeviation) {
            fail(.shapeStraightLine)
            return
        }
        if capturing {
            // Recording a shape: the drawing passed every check; it is kept as a sample, not compared.
            // What can be taken is exactly what can be saved: the resampled, rounded sample is judged as the file will judge it,
            // so a drawing on the border of "straight" is turned away here and not at Save.
            guard let sample = OwnShape.sample(from: path.points) else {
                fail(.shapeTooSmall(size: path.extent, needed: minExtent, inMillimetres: inMillimetres))
                return
            }
            guard OwnShape.isAcceptable(sample) else {
                fail(.shapeStraightLine)
                return
            }
            captured = sample
            // Done: the touch gives this one result, at the lift, and nothing more is looked at.
            state = .failed
            return
        }
        guard let scores = ShapeMatcher.scores(of: path, against: templates, settings: shape), let best = scores.first else {
            fail(.shapeTooSmall(size: path.extent, needed: minExtent, inMillimetres: inMillimetres))
            return
        }
        // The best of every known shape decides. Below the threshold it is like none; above it, an unarmed best means
        // nothing runs; an armed one must also beat the next ARMED shape by the margin.
        guard best.score >= shape.minScore else {
            fail(.shapeLikeNone(closest: best.id, score: best.score))
            return
        }
        guard shapeIDs.contains(best.id) else {
            fail(.shapeNotArmed(shape: best.id, score: best.score))
            return
        }
        let next = scores.first { $0.id != best.id && shapeIDs.contains($0.id) }
        let ranking = ShapeRanking(best: best, next: next)
        if ShapeMatcher.isMatch(ranking, settings: shape) {
            outcome = .matched(best: best, next: next)
            state = .recognized(.trackpadShape(shape: best.id, fingers: way.fingers,
                                               modifiers: way.keys.isEmpty ? nil : way.keys))
        } else if let next {
            fail(.shapeBetween(first: best.id, firstScore: best.score, second: next.id, secondScore: next.score))
        } else {
            fail(.shapeLikeNone(closest: best.id, score: best.score))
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
