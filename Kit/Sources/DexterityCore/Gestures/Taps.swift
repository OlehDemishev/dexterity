import Foundation

/// The thresholds of 1- and 2-finger taps, double taps and the corner and edge zones (#55, ADR-0039). The
/// one place for them; `GestureSettings.taps`. Not written to config.json: they are tuned on recordings, in code.
///
/// Distances are in millimetres where the device reports its surface size (`TouchDevice.width`/`height`),
/// a fraction of the surface otherwise (recordings made before #53 and devices that do not say).
///
/// Every value here is a first guess, made without recordings of 1- or 2-finger taps; see the recordings
/// listed in ADR-0039 and `Fixtures/touches/README.md`.
public struct TapSettings: Hashable, Sendable {
    /// How far each finger of a 1- or 2-finger tap may move from where it landed. Pointing moves farther
    /// almost at once; a tap's finger only rolls a little. (3–5 finger taps keep `tapMaxMovement`.)
    public var smallTapMaxMovementMM: Double
    public var smallTapMaxMovementFallback: Double
    /// Largest contact size (`TouchPoint.size`, no unit) of a finger of a 1- or 2-finger tap. A palm or the
    /// side of a thumb is larger. Only where the device reports sizes.
    public var smallTapMaxContactSize: Double
    /// How far apart the two taps of a double tap may land (centre of the fingers to centre of the fingers).
    public var doubleTapMaxDistanceMM: Double
    public var doubleTapMaxDistanceFallback: Double
    /// The corner and edge zones.
    public var zones: TapZoneSettings

    public init(
        smallTapMaxMovementMM: Double = 2,
        smallTapMaxMovementFallback: Double = 0.015,
        smallTapMaxContactSize: Double = 2.5,
        doubleTapMaxDistanceMM: Double = 10,
        doubleTapMaxDistanceFallback: Double = 0.08,
        zones: TapZoneSettings = TapZoneSettings()
    ) {
        self.smallTapMaxMovementMM = smallTapMaxMovementMM
        self.smallTapMaxMovementFallback = smallTapMaxMovementFallback
        self.smallTapMaxContactSize = smallTapMaxContactSize
        self.doubleTapMaxDistanceMM = doubleTapMaxDistanceMM
        self.doubleTapMaxDistanceFallback = doubleTapMaxDistanceFallback
        self.zones = zones
    }

    /// The device's scale: multiply a normalized difference by `scaleX`/`scaleY` to get the units of the
    /// distances, millimetres when `inMillimetres`.
    public struct Geometry: Hashable, Sendable {
        public var scaleX: Double
        public var scaleY: Double
        public var inMillimetres: Bool
        public var smallTapMaxMovement: Double
        public var doubleTapMaxDistance: Double
        public var border: TapZone.Border
    }

    public func geometry(for device: TouchDevice?) -> Geometry {
        let border = zones.border(for: device)
        if let width = device?.width, let height = device?.height, width > 1, height > 1 {
            return Geometry(scaleX: width, scaleY: height, inMillimetres: true,
                            smallTapMaxMovement: smallTapMaxMovementMM, doubleTapMaxDistance: doubleTapMaxDistanceMM,
                            border: border)
        }
        return Geometry(scaleX: 1, scaleY: 1, inMillimetres: false,
                        smallTapMaxMovement: smallTapMaxMovementFallback, doubleTapMaxDistance: doubleTapMaxDistanceFallback,
                        border: border)
    }
}

extension TapSettings.Geometry {
    /// Distance between two points in normalized coordinates, in this geometry's units.
    func distance(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
        let dx = (a.x - b.x) * scaleX, dy = (a.y - b.y) * scaleY
        return (dx * dx + dy * dy).squareRoot()
    }
}
