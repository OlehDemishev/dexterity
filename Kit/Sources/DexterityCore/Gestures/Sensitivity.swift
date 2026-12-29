import Foundation

/// The kinds of gesture that have a sensitivity of their own (#62, ADR-0047).
public enum SensitivityKind: String, CaseIterable, Codable, Hashable, Sendable {
    case taps, swipes, pinches, rotations, holds, following, shapes
}

/// Five steps per kind of gesture, from -2 (less sensitive) to 2 (more); 0 is how Dexterity always was (ADR-0047).
///
/// `config.json`, in `gestures`: `"sensitivity":{"taps":0,"swipes":1}`. Every key is optional and so is the whole
/// object: a missing or unreadable one is 0, a number beyond the range is clamped, so no schema version moves. Only
/// the kinds that are not 0 are written, and nothing at all while all are 0, so a file of someone who changes nothing
/// stays as it was.
public struct GestureSensitivity: Hashable, Sendable, Codable {
    public static let range: ClosedRange<Int> = -2...2

    /// The nearest step to any number: a fraction rounds, anything beyond the range is clamped, what is no number is 0.
    public static func step(from number: Double) -> Int {
        guard number.isFinite else { return 0 }
        return Int(max(Double(range.lowerBound), min(Double(range.upperBound), number.rounded())))
    }

    private static func clamp(_ step: Int) -> Int { max(range.lowerBound, min(range.upperBound, step)) }

    public var taps = 0 { didSet { taps = Self.clamp(taps) } }
    public var swipes = 0 { didSet { swipes = Self.clamp(swipes) } }
    public var pinches = 0 { didSet { pinches = Self.clamp(pinches) } }
    public var rotations = 0 { didSet { rotations = Self.clamp(rotations) } }
    public var holds = 0 { didSet { holds = Self.clamp(holds) } }
    public var following = 0 { didSet { following = Self.clamp(following) } }
    public var shapes = 0 { didSet { shapes = Self.clamp(shapes) } }

    public init(taps: Int = 0, swipes: Int = 0, pinches: Int = 0, rotations: Int = 0, holds: Int = 0, following: Int = 0,
                shapes: Int = 0) {
        self.taps = Self.clamp(taps)
        self.swipes = Self.clamp(swipes)
        self.pinches = Self.clamp(pinches)
        self.rotations = Self.clamp(rotations)
        self.holds = Self.clamp(holds)
        self.following = Self.clamp(following)
        self.shapes = Self.clamp(shapes)
    }

    public subscript(kind: SensitivityKind) -> Int {
        get {
            switch kind {
            case .taps: return taps
            case .swipes: return swipes
            case .pinches: return pinches
            case .rotations: return rotations
            case .holds: return holds
            case .following: return following
            case .shapes: return shapes
            }
        }
        set {
            switch kind {
            case .taps: taps = newValue
            case .swipes: swipes = newValue
            case .pinches: pinches = newValue
            case .rotations: rotations = newValue
            case .holds: holds = newValue
            case .following: following = newValue
            case .shapes: shapes = newValue
            }
        }
    }

    /// Every kind is at its middle step: today's values.
    public var isNormal: Bool { SensitivityKind.allCases.allSatisfy { self[$0] == 0 } }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Lenient: a key that is missing or is no number is 0.
    public init(from decoder: Decoder) throws {
        self.init()
        guard let c = try? decoder.container(keyedBy: AnyKey.self) else { return }
        for kind in SensitivityKind.allCases {
            guard let key = AnyKey(stringValue: kind.rawValue) else { continue }
            if let whole = try? c.decodeIfPresent(Int.self, forKey: key) {
                self[kind] = whole
            } else if let number = try? c.decodeIfPresent(Double.self, forKey: key) {
                self[kind] = Self.step(from: number)
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for kind in SensitivityKind.allCases where self[kind] != 0 {
            guard let key = AnyKey(stringValue: kind.rawValue) else { continue }
            try c.encode(self[kind], forKey: key)
        }
    }
}

/// How far each step moves a kind's thresholds: the one place for these constants (ADR-0047). A step is 20 % of a threshold
/// at most; what a gesture may be made easier by is what the real recordings allow (`SensitivityFixtureTests`): where 20 %
/// let a recording that fires nothing today fire something, or let a real gesture become another one, the kind's factor at
/// that step is smaller, with the recordings' names beside it. The easier steps and the harder ones differ, because what
/// makes a gesture easier is what lets noise in.
public enum SensitivityFactors {
    /// What a step multiplies, by kind, for the steps -2, -1, 1 and 2. For taps the factor is for the time and the
    /// movement a tap may have (more at an easier step); for the swipe distance, the pinch's change, the turn of a
    /// rotation, the time of a hold and the way of the full range, for what has to be done (less at an easier step).
    /// For shapes it is what is added to the score a drawing needs (less at an easier step); the margin to the next shape
    /// stays.
    public static let table: [SensitivityKind: [Double]] = [
        // Easier: noise-touch-02 (a still touch) is a tap beyond 1.32.
        .taps: [0.6, 0.8, 1.2, 1.31],
        // Easier: rotate5-ccw-02 (a real 5-finger rotation) is a swipe below 0.778; the step before is half way. Harder:
        // nothing found to 1.4: a pinch and a rotation give way at the raw distance (`GestureSettings.giveWayDistance`),
        // so a harder swipe gives two-finger scrolls no room to become pinches.
        .swipes: [1.4, 1.2, 0.89, 0.78],
        // Easier: rest2-point-04, scroll-from-edge-03/04/05 and noise-scroll-03 are pinches beyond 0.95.
        .pinches: [1.4, 1.2, 0.975, 0.95],
        // Easier: rotate2-small-01...05 (small twists that are not rotations) are rotations beyond 0.869.
        // Harder: real rotations (rotate2-ccw-05, rotate5-ccw-02) are pinches beyond 1.197.
        .rotations: [1.19, 1.1, 0.93, 0.87],
        .holds: [1.4, 1.2, 0.8, 0.6],
        .following: [1.4, 1.2, 0.8, 0.6],
        .shapes: [0.08, 0.04, -0.04, -0.08]
    ]

    /// What the steps of pinches and rotations multiply for three to five fingers (ADR-0047). Two fingers also scroll, so the
    /// recordings allow them only a little (`table`); with more fingers the easier steps go much further. The harder steps
    /// are the same.
    public static let manyFingers: [SensitivityKind: [Double]] = [
        // Easier: clean as far as 0.6 (the largest asked for); nothing of 3-5 fingers limits it. Harder as for two.
        .pinches: [1.4, 1.2, 0.8, 0.6],
        // Harder: as for two fingers (real rotations of 5 fingers, rotate5-ccw-02, become pinches beyond 1.197).
        .rotations: [1.19, 1.1, 0.8, 0.6]
    ]

    /// The factor of `kind` at `step`; 1 (0 for shapes) at step 0. A step beyond the range counts as the nearest one.
    /// `manyFingers`: the factor for three to five fingers, where it differs from the one for two (pinches and rotations).
    public static func value(_ kind: SensitivityKind, _ step: Int, manyFingers many: Bool = false) -> Double {
        let step = max(GestureSensitivity.range.lowerBound, min(GestureSensitivity.range.upperBound, step))
        if step == 0 { return kind == .shapes ? 0 : 1 }
        let row = (many ? manyFingers[kind] : nil) ?? table[kind] ?? []
        let index = step < 0 ? step + 2 : step + 1
        guard row.indices.contains(index) else { return kind == .shapes ? 0 : 1 }
        return row[index]
    }
}

extension GestureSettings {
    /// What the recognizers use: the raw numbers with the steps of `sensitivity` applied (ADR-0047). The one place where
    /// steps are applied. Every recognizer, the arbiter, the touch visualizer's check and the gesture check get their
    /// settings through `GestureArbiter`, which calls this, so what the visualizer explains is what happens.
    ///
    /// At the middle step of every kind this is the same value as before, bit for bit. The result says "normal" in its own
    /// `sensitivity`, so applying it again changes nothing: a step can never be applied twice, whoever asks. The values
    /// are bounded to what the sliders allow (a value a hand-edited file holds beyond them stays as it is).
    public var effective: GestureSettings {
        applying({ SensitivityFactors.value($0, $1) }, many: { SensitivityFactors.value($0, $1, manyFingers: true) })
    }

    /// `effective` with the factors of another table: the scan that sets `SensitivityFactors` against the recordings.
    /// `factor` is for two fingers (and every other kind), `many` for three to five fingers of pinches and rotations.
    func applying(_ factor: (SensitivityKind, Int) -> Double, many: (SensitivityKind, Int) -> Double) -> GestureSettings {
        guard !sensitivity.isNormal else { return self }
        var s = self
        s.sensitivity = GestureSensitivity()

        let tapsStep = sensitivity.taps
        if tapsStep != 0 {
            let more = factor(.taps, tapsStep)
            s.tapMaxDuration = Self.bounded(tapMaxDuration * more, Self.tapDurationRange, tapMaxDuration)
            s.tapMaxMovement = Self.bounded(tapMaxMovement * more, Self.tapMovementRange, tapMaxMovement)
            s.taps.smallTapMaxMovementMM = taps.smallTapMaxMovementMM * more
            s.taps.smallTapMaxMovementFallback = taps.smallTapMaxMovementFallback * more
            s.taps.doubleTapMaxDistanceMM = taps.doubleTapMaxDistanceMM * more
            s.taps.doubleTapMaxDistanceFallback = taps.doubleTapMaxDistanceFallback * more
            // A tap beside resting fingers: the fingers rest at least as long as a tap may last (ADR-0043).
            if tapsStep > 0 { s.tipTap.minRest = max(tipTap.minRest, s.tapMaxDuration) }
        }

        let swipesStep = sensitivity.swipes
        if swipesStep != 0 {
            s.swipeMinDistance = Self.bounded(swipeMinDistance * factor(.swipes, swipesStep), Self.swipeDistanceRange, swipeMinDistance)
            // A pinch and a rotation give way at the distance as it was, whatever the step (ADR-0047).
            s.swipeGiveWayDistance = swipeMinDistance
        }

        let pinchesStep = sensitivity.pinches
        if pinchesStep != 0 {
            s.pinchMinRatioChange = Self.bounded(pinchMinRatioChange * factor(.pinches, pinchesStep), Self.pinchChangeRange,
                                                 pinchMinRatioChange)
            s.pinchMinRatioChangeManyFingers = Self.bounded(pinchMinRatioChange * many(.pinches, pinchesStep),
                                                            Self.pinchChangeRange, pinchMinRatioChange)
        }

        let rotationsStep = sensitivity.rotations
        if rotationsStep != 0 {
            s.rotate.minTurn = rotate.minTurn * factor(.rotations, rotationsStep)
            s.rotate.minTurnManyFingers = rotate.minTurn * many(.rotations, rotationsStep)
        }

        let holdsStep = sensitivity.holds
        if holdsStep != 0 {
            s.hold.duration = hold.duration * factor(.holds, holdsStep)
        }

        let followingStep = sensitivity.following
        if followingStep != 0 {
            let less = factor(.following, followingStep)
            s.edgeSlide.fullRangeMM = edgeSlide.fullRangeMM * less
            s.edgeSlide.fullRangeFallback = edgeSlide.fullRangeFallback * less
            s.continuous.slideFullRangeMM = continuous.slideFullRangeMM * less
            s.continuous.slideFullRangeFallback = continuous.slideFullRangeFallback * less
            s.continuous.turnFullRangeDegrees = continuous.turnFullRangeDegrees * less
            // A ratio: a spread is measured in doublings, so the way is shortened in the exponent.
            if continuous.spreadFullRangeRatio > 1 {
                s.continuous.spreadFullRangeRatio = pow(continuous.spreadFullRangeRatio, less)
            }
        }

        let shapesStep = sensitivity.shapes
        if shapesStep != 0 {
            s.shapes.minScore = Self.bounded(shapes.minScore + factor(.shapes, shapesStep), Self.shapeScoreRange, shapes.minScore)
        }
        return s
    }

    /// What the sliders of the section Trackpad allow; the shape score has none.
    static let tapDurationRange = 0.1...0.6
    static let tapMovementRange = 0.01...0.1
    static let swipeDistanceRange = 0.05...0.4
    static let pinchChangeRange = 0.1...0.8
    static let shapeScoreRange = 0.5...0.95

    /// `value` inside `range`, the range widened to hold `raw`: a number a hand-edited file holds is never moved by being
    /// clamped, only by its step.
    private static func bounded(_ value: Double, _ range: ClosedRange<Double>, _ raw: Double) -> Double {
        let low = min(range.lowerBound, raw), high = max(range.upperBound, raw)
        return max(low, min(high, value))
    }
}
