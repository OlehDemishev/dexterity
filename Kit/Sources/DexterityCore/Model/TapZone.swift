import Foundation

/// Where on the trackpad a tap landed (#19). A tap trigger without a zone means the whole trackpad.
///
/// Zones: the upper and the lower part, split by a horizontal line at `splitY`, and four quarters, cut by
/// the same horizontal line and a vertical one at `splitX`. Zones nest: a quarter lies inside its part,
/// a part inside the whole trackpad. A tap is matched from the most specific zone to the least
/// (`Trigger.lessSpecific`), so a quarter rule wins over a part rule, which wins over a whole-trackpad rule.
///
/// Step 2 adds corners and edges as new cases (and a new `Precision`), so the JSON stays a plain string.
///
/// The set of zones and the split lines live only in this file: `splitX`, `splitY` and `zone(x:y:precision:)`.
/// Code and tests elsewhere refer to them by name.
public enum TapZone: String, Codable, CaseIterable, Hashable, Sendable {
    case upper, lower
    case topLeft, topRight, bottomLeft, bottomRight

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

        public static func < (a: Precision, b: Precision) -> Bool { a.rawValue < b.rawValue }
    }

    public var precision: Precision {
        switch self {
        case .upper, .lower: return .part
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .quarter
        }
    }

    /// The next less specific zone: a quarter's part; nil (the whole trackpad) for a part.
    public var enclosing: TapZone? {
        switch self {
        case .topLeft, .topRight: return .upper
        case .bottomLeft, .bottomRight: return .lower
        case .upper, .lower: return nil
        }
    }

    /// The zone of a point at `precision`. `y` must already have 0 at the bottom (invertY applied).
    public static func zone(x: Double, y: Double, precision: Precision) -> TapZone? {
        let upper = y > splitY
        switch precision {
        case .none:
            return nil
        case .part:
            return upper ? .upper : .lower
        case .quarter:
            let right = x >= splitX
            switch (upper, right) {
            case (true, false): return .topLeft
            case (true, true): return .topRight
            case (false, false): return .bottomLeft
            case (false, true): return .bottomRight
            }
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
        }
    }
}
