import Foundation

/// Whether contacts that are palms are left out (#62, ADR-0047): `"palmRejection":"off"|"normal"|"strong"`. Off at first:
/// nothing is known about real palms yet (the largest recorded finger has a contact size of 2.6), and a wrong guess would
/// take fingers away. The default is decided again after the hand test (#93).
public enum PalmRejection: String, Codable, CaseIterable, Hashable, Sendable {
    case off, normal, strong

    /// A value this version does not know (from a newer file) is off.
    public init(from decoder: Decoder) throws {
        self = PalmRejection(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .off
    }

    /// A contact whose size reaches this is a palm. Both limits lie above the largest recorded finger (2.6, a thumb at
    /// rest; usual ones stay below 1.8). nil: nothing is rejected.
    public var sizeLimit: Double? {
        switch self {
        case .off: return nil
        case .normal: return 4.0
        case .strong: return 3.0
        }
    }

    /// A contact is a palm "from its first frames" within this many seconds of landing, and before any gesture was decided.
    public static let landingWindow: Double = 0.1
}

/// What the palm filter says about the touch under way on one device, for the touch visualizer (#62).
public struct PalmReadout: Hashable, Sendable {
    /// The contacts that are palms now (ids as in `TouchPoint.id`), in the order they became one.
    public var ids: [Int]
    /// At least one contact was left out from its first frames: the fingers beside it counted as if it were not there.
    public var leftOut: Bool
    /// A finger became a palm later: the touch's gestures ended there, and nothing fires until the other fingers lift.
    public var endedTheTouch: Bool

    public init(ids: [Int] = [], leftOut: Bool = false, endedTheTouch: Bool = false) {
        self.ids = ids
        self.leftOut = leftOut
        self.endedTheTouch = endedTheTouch
    }

    public var isEmpty: Bool { ids.isEmpty && !leftOut && !endedTheTouch }

    /// What to tell, in words, in the app's language.
    public var sentence: String? {
        if endedTheTouch {
            return Loc.string("A finger became a palm, so the gesture was ended. Nothing fires until the other fingers lift; the palm then counts as not there.", comment: "Touch Visualizer: with palm rejection on, a contact that was a finger grew as large as a palm during the touch. Dexterity ended the touch's gestures, because changing the number of fingers in the middle of a gesture would invent one. Once the other fingers have lifted, the palm that stays down is ignored and new fingers beside it work.")
        }
        if leftOut {
            return Loc.string("A contact that looks like a palm was left out; the fingers beside it count as if it were not there.", comment: "Touch Visualizer: with palm rejection on, a contact that was as large as a palm from the moment it landed was ignored, and the gesture was judged by the other fingers.")
        }
        return nil
    }
}

/// A tap of the trackpad for what Dexterity does (#62, ADR-0047): `"haptics":"off"|"rules"|"rulesAndSteps"`. Off at first.
public enum HapticFeedbackMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    /// One tap when a trackpad gesture ran a rule that passed every check. A click has its own feel and gets none.
    case rules
    /// Also at each window in window switching, and once when a level reaches its end.
    case rulesAndSteps

    /// A value this version does not know (from a newer file) is off.
    public init(from decoder: Decoder) throws {
        self = HapticFeedbackMode(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .off
    }

    public var playsForRules: Bool { self != .off }
    public var playsForSteps: Bool { self == .rulesAndSteps }
}
