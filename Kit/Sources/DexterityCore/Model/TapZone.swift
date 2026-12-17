import Foundation

/// Where on the trackpad a tap landed (#19, #55). A tap trigger without a zone means the whole trackpad.
///
/// Zones:
/// - parts: the upper and the lower part, split by a horizontal line at `splitY`;
/// - quarters: cut by the same horizontal line and a vertical one at `splitX`;
/// - edges (#55): a strip along each edge of the trackpad, as wide as `TapZoneSettings` says (millimetres
///   where the device reports its size, a fraction of the surface otherwise);
/// - corners (#55): where two edge strips cross.
///
/// A tap is matched from the most specific zone to the least (`lessSpecificZones`, ADR-0039):
/// - corner → its top or bottom edge → its left or right edge → its quarter → its part → whole trackpad;
/// - top or bottom edge → its part → whole trackpad (an edge crosses the middle line, so it lies in no quarter);
/// - left or right edge → whole trackpad (it crosses the part line too);
/// - quarter → its part → whole trackpad; part → whole trackpad.
///
/// The set of zones, the split lines and the chains live only in this file: `splitX`, `splitY`,
/// `zone(x:y:precision:border:)` and `lessSpecificZones`. Code and tests elsewhere refer to them by name.
public enum TapZone: String, Codable, CaseIterable, Hashable, Sendable {
    case upper, lower
    case topLeft, topRight, bottomLeft, bottomRight
    case topEdge, bottomEdge, leftEdge, rightEdge
    case topLeftCorner, topRightCorner, bottomLeftCorner, bottomRightCorner

    /// The line between the upper and the lower part, in normalized units with 0 at the bottom (after
    /// `invertY`). A point exactly on the line counts as lower, the harmless side.
    ///
    /// Not the middle, on purpose: the upper part is the top 40 %, the lower part the other 60 %. The
    /// owner's upper tap quits the app and the lower one only minimizes it, so a tap near the middle must
    /// do the harmless thing. The quarters use the same line, so each lies inside its part.
    public static let splitY = 0.6
    /// Where the trackpad is split into left and right parts, 0 at the left. A point on the line is right.
    public static let splitX = 0.5

    /// How finely a recognizer needs to tell zones apart. Ordered: more precise is greater.
    public enum Precision: Int, Comparable, Sendable {
        /// The whole trackpad: no zone.
        case none = 0
        /// Upper or lower part.
        case part = 1
        case quarter = 2
        /// Edges and corners (#55). A point in no edge strip gets its quarter.
        case border = 3

        public static func < (a: Precision, b: Precision) -> Bool { a.rawValue < b.rawValue }
    }

    public var precision: Precision {
        switch self {
        case .upper, .lower: return .part
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .quarter
        case .topEdge, .bottomEdge, .leftEdge, .rightEdge,
             .topLeftCorner, .topRightCorner, .bottomLeftCorner, .bottomRightCorner: return .border
        }
    }

    /// The smallest zone that holds every point of this one: a corner's quarter, a quarter's part, a top or
    /// bottom edge's part; nil (the whole trackpad) for a part and for a left or right edge. Matching uses
    /// the longer `lessSpecificZones`, which also tries a corner's two edges.
    public var enclosing: TapZone? {
        switch self {
        case .topLeft, .topRight, .topEdge: return .upper
        case .bottomLeft, .bottomRight, .bottomEdge: return .lower
        case .topLeftCorner: return .topLeft
        case .topRightCorner: return .topRight
        case .bottomLeftCorner: return .bottomLeft
        case .bottomRightCorner: return .bottomRight
        case .upper, .lower, .leftEdge, .rightEdge: return nil
        }
    }

    /// The zones a tap in this one also lies in, most specific first, without the whole trackpad: what a
    /// rule matcher tries after this zone (ADR-0039). Stored once, so reading it allocates nothing.
    public var lessSpecificZones: [TapZone] {
        Self.chains[self] ?? []
    }

    private static let chains: [TapZone: [TapZone]] = {
        var chains: [TapZone: [TapZone]] = [:]
        for zone in TapZone.allCases {
            switch zone {
            case .topLeftCorner: chains[zone] = [.topEdge, .leftEdge, .topLeft, .upper]
            case .topRightCorner: chains[zone] = [.topEdge, .rightEdge, .topRight, .upper]
            case .bottomLeftCorner: chains[zone] = [.bottomEdge, .leftEdge, .bottomLeft, .lower]
            case .bottomRightCorner: chains[zone] = [.bottomEdge, .rightEdge, .bottomRight, .lower]
            default:
                var chain: [TapZone] = []
                var next = zone.enclosing
                while let current = next {
                    chain.append(current)
                    next = current.enclosing
                }
                chains[zone] = chain
            }
        }
        return chains
    }()

    /// Width of the edge strips as fractions of the surface: `x` of its width (left and right strips), `y`
    /// of its height (top and bottom strips). From `TapZoneSettings.border(for:)`.
    public struct Border: Hashable, Sendable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }

        /// The fallback of the default settings, for callers that know no device.
        public static let standard = TapZoneSettings().border(for: nil)
    }

    /// The zone of a point at `precision`. `y` must already have 0 at the bottom (invertY applied). A point
    /// exactly on a strip's inner border counts as inside the strip.
    public static func zone(x: Double, y: Double, precision: Precision, border: Border = .standard) -> TapZone? {
        let upper = y > splitY
        let right = x >= splitX
        switch precision {
        case .none:
            return nil
        case .part:
            return upper ? .upper : .lower
        case .quarter:
            return quarter(upper: upper, right: right)
        case .border:
            let left = x <= border.x, rightStrip = x >= 1 - border.x
            let bottom = y <= border.y, top = y >= 1 - border.y
            switch (top, bottom, left, rightStrip) {
            case (true, _, true, _): return .topLeftCorner
            case (true, _, _, true): return .topRightCorner
            case (_, true, true, _): return .bottomLeftCorner
            case (_, true, _, true): return .bottomRightCorner
            case (true, _, _, _): return .topEdge
            case (_, true, _, _): return .bottomEdge
            case (_, _, true, _): return .leftEdge
            case (_, _, _, true): return .rightEdge
            default: return quarter(upper: upper, right: right)
            }
        }
    }

    private static func quarter(upper: Bool, right: Bool) -> TapZone {
        switch (upper, right) {
        case (true, false): return .topLeft
        case (true, true): return .topRight
        case (false, false): return .bottomLeft
        case (false, true): return .bottomRight
        }
    }

    /// The zone's name in lower case, for the zone picker (`TriggerCatalog.tapZoneTitle` capitalizes it).
    /// Trigger titles have their own whole texts per zone (`Trigger.title`).
    public var title: String {
        switch self {
        case .upper: return Loc.string("upper part", comment: "Tap zone: the upper part of the trackpad (top 40 %). Lower case; shown capitalized in the zone picker.")
        case .lower: return Loc.string("lower part", comment: "Tap zone: the lower part of the trackpad. Lower case; shown capitalized in the zone picker.")
        case .topLeft: return Loc.string("top left quarter", comment: "Tap zone: the top left quarter of the trackpad. Lower case; shown capitalized.")
        case .topRight: return Loc.string("top right quarter", comment: "Tap zone: the top right quarter of the trackpad. Lower case; shown capitalized.")
        case .bottomLeft: return Loc.string("bottom left quarter", comment: "Tap zone: the bottom left quarter of the trackpad. Lower case; shown capitalized.")
        case .bottomRight: return Loc.string("bottom right quarter", comment: "Tap zone: the bottom right quarter of the trackpad. Lower case; shown capitalized.")
        case .topEdge: return Loc.string("top edge", comment: "Tap zone: a narrow strip along the top edge of the trackpad. Lower case; shown capitalized.")
        case .bottomEdge: return Loc.string("bottom edge", comment: "Tap zone: a narrow strip along the bottom edge of the trackpad. Lower case; shown capitalized.")
        case .leftEdge: return Loc.string("left edge", comment: "Tap zone: a narrow strip along the left edge of the trackpad. Lower case; shown capitalized.")
        case .rightEdge: return Loc.string("right edge", comment: "Tap zone: a narrow strip along the right edge of the trackpad. Lower case; shown capitalized.")
        case .topLeftCorner: return Loc.string("top left corner", comment: "Tap zone: the small square in the top left corner of the trackpad, where two edge strips cross. Lower case; shown capitalized.")
        case .topRightCorner: return Loc.string("top right corner", comment: "Tap zone: the small square in the top right corner of the trackpad. Lower case; shown capitalized.")
        case .bottomLeftCorner: return Loc.string("bottom left corner", comment: "Tap zone: the small square in the bottom left corner of the trackpad. Lower case; shown capitalized.")
        case .bottomRightCorner: return Loc.string("bottom right corner", comment: "Tap zone: the small square in the bottom right corner of the trackpad. Lower case; shown capitalized.")
        }
    }
}

/// How wide the edge strips of the tap zones are (#55, ADR-0039). Like `EdgeSlideSettings`: millimetres where
/// the device reports its surface size, a fraction of the surface otherwise. Not written to config.json yet.
///
/// First values, guesses: to be tuned on recordings of taps at the edges and in the corners.
public struct TapZoneSettings: Hashable, Sendable {
    public var edgeWidthMM: Double
    /// Fraction of the surface's width (left and right) and height (top and bottom).
    public var edgeWidthFallback: Double

    public init(edgeWidthMM: Double = 12, edgeWidthFallback: Double = 0.1) {
        self.edgeWidthMM = edgeWidthMM
        self.edgeWidthFallback = edgeWidthFallback
    }

    /// The strips for a device. At most a quarter of the surface, so a corner always lies in its quarter
    /// and a top or bottom edge in its part.
    public func border(for device: TouchDevice?) -> TapZone.Border {
        if let width = device?.width, let height = device?.height, width > 1, height > 1 {
            return TapZone.Border(x: min(0.25, edgeWidthMM / width), y: min(0.25, edgeWidthMM / height))
        }
        let f = min(0.25, edgeWidthFallback)
        return TapZone.Border(x: f, y: f)
    }
}
