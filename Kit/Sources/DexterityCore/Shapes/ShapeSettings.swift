import Foundation

/// Every number of drawn shapes (ADR-0046) in one place. All of them are first guesses, to be tuned on real drawings
/// (the owner records each ready-made shape five times with one finger and keys held, and with five fingers); none is
/// written to config.json, like the other recognizers' settings. Distances are millimetres where the device reports
/// its size, else fractions of the trackpad (and the ones marked so are always relative).
public struct ShapeSettings: Hashable, Sendable {
    /// The path is resampled to this many points at equal distances before it is compared.
    public var pointCount: Int
    /// A drawing is at least this long, in millimetres (`minLengthNormalized` where the size is unknown).
    public var minLengthMM: Double
    public var minLengthNormalized: Double
    /// A drawing is at least this large, in millimetres: its bounding box's longer side.
    public var minExtentMM: Double
    public var minExtentNormalized: Double
    /// A drawing takes at most this long, in seconds, from where it begins to where it ends.
    public var maxDuration: Double
    /// A path that strays from the straight line between its ends by less than this part of its length is a line, not a
    /// shape: that is a swipe.
    public var straightDeviation: Double
    /// A drawing may be turned by at most this many degrees either way to fit a shape (people draw crooked); never
    /// more: an arrow up and an arrow down are two shapes.
    public var maxRotationDegrees: Double
    /// A shape fires with at least this score ...
    public var minScore: Double
    /// ... and at least this much above the next armed shape's.
    public var minMargin: Double
    /// The mean distance, in units of the drawing's size (its root-mean-square distance from its centre is 1), at
    /// which the score reaches 0: a score is `1 - distance / zeroDistance`.
    public var zeroDistance: Double
    /// How many places around a closed shape a drawing may start at: the shape is compared from this many starts.
    public var closedStarts: Int
    /// Points kept at most for one drawing (4 s at 250 frames per second); the buffer is reserved once.
    public var maxPoints: Int
    /// A frame whose finger has moved less than this many millimetres from the last kept point adds none: a finger at
    /// rest makes no points.
    public var minStepMM: Double
    public var minStepNormalized: Double

    public init(pointCount: Int = 64, minLengthMM: Double = 40, minLengthNormalized: Double = 0.3,
                minExtentMM: Double = 10, minExtentNormalized: Double = 0.08, maxDuration: Double = 4,
                straightDeviation: Double = 0.06, maxRotationDegrees: Double = 20, minScore: Double = 0.80,
                minMargin: Double = 0.05, zeroDistance: Double = 0.5, closedStarts: Int = 64, maxPoints: Int = 1000,
                minStepMM: Double = 0.2, minStepNormalized: Double = 0.0015) {
        self.pointCount = pointCount
        self.minLengthMM = minLengthMM
        self.minLengthNormalized = minLengthNormalized
        self.minExtentMM = minExtentMM
        self.minExtentNormalized = minExtentNormalized
        self.maxDuration = maxDuration
        self.straightDeviation = straightDeviation
        self.maxRotationDegrees = maxRotationDegrees
        self.minScore = minScore
        self.minMargin = minMargin
        self.zeroDistance = zeroDistance
        self.closedStarts = closedStarts
        self.maxPoints = maxPoints
        self.minStepMM = minStepMM
        self.minStepNormalized = minStepNormalized
    }

    /// The most shapes armed at once (ADR-0046): what the comparison is timed for.
    public static let maxArmedShapes = 32

    /// Own shapes (ADR-0046): a drawing whose ends are within this part of its length of each other is a closed shape,
    /// which a later drawing may start anywhere on (unless the shape is only as drawn).
    public static let ownClosedGap = 0.15
    /// How many places around a closed own shape are compared. Fewer than a ready-made shape's: an own shape has up to
    /// three samples, and the comparison with all 32 known shapes is timed.
    public static let ownClosedStarts = 64
}
