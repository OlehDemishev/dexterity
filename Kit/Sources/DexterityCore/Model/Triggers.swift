import Foundation

public enum SwipeDirection: String, Codable, CaseIterable, Sendable {
    case up, down, left, right
}

public enum PinchDirection: String, Codable, CaseIterable, Sendable {
    case inward = "in"
    case outward = "out"
}

/// An edge of the trackpad that a finger can slide along (#65, ADR-0036). Top and bottom may follow.
public enum TrackpadEdge: String, Codable, CaseIterable, Sendable {
    case left, right
}

/// What starts a rule. JSON example: {"trackpadSwipe": {"fingers": 4, "direction": "down"}}.
/// Adding a case: give it a `title`, teach a module to emit it, add a JSON test (CLAUDE.md).
///
/// A tap may carry a zone (#19): {"trackpadTap": {"fingers": 4, "zone": "upper"}}. No "zone" key, or
/// a nil zone, is the whole trackpad, and a nil zone is encoded without the key, so files written before
/// zones existed keep loading and are written back unchanged.
public enum Trigger: Codable, Hashable, Sendable {
    case trackpadTap(fingers: Int, zone: TapZone? = nil)
    case trackpadSwipe(fingers: Int, direction: SwipeDirection)
    case trackpadPinch(fingers: Int, direction: PinchDirection)
    case keyboardShortcut(combo: KeyCombo)
    /// One finger lands on the edge strip and slides along it (#65). Continuous (ADR-0036): its rule has
    /// exactly one action that follows the finger (`Action.adjustLevel`). Up is more.
    case trackpadEdgeSlide(edge: TrackpadEdge)

    /// "4-finger tap on the upper part", in the app's language (#41). Whole texts per zone and direction,
    /// never glued words: other languages put them in another order and form.
    public var title: String {
        switch self {
        case .trackpadTap(let fingers, let zone):
            let n = fingers
            switch zone {
            case nil: return Loc.format("%lld-finger tap", n, comment: "Trigger: a tap with this many fingers on the whole trackpad. A noun phrase: it also stands first in the rule sentence.")
            case .upper?: return Loc.format("%lld-finger tap on the upper part", n, comment: "Trigger: a tap in the upper part of the trackpad (the top 40 %).")
            case .lower?: return Loc.format("%lld-finger tap on the lower part", n, comment: "Trigger: a tap in the lower part of the trackpad.")
            case .topLeft?: return Loc.format("%lld-finger tap on the top left quarter", n, comment: "Trigger: a tap in the top left quarter of the trackpad.")
            case .topRight?: return Loc.format("%lld-finger tap on the top right quarter", n, comment: "Trigger: a tap in the top right quarter of the trackpad.")
            case .bottomLeft?: return Loc.format("%lld-finger tap on the bottom left quarter", n, comment: "Trigger: a tap in the bottom left quarter of the trackpad.")
            case .bottomRight?: return Loc.format("%lld-finger tap on the bottom right quarter", n, comment: "Trigger: a tap in the bottom right quarter of the trackpad.")
            }
        case .trackpadSwipe(let fingers, let direction):
            switch direction {
            case .up: return Loc.format("%lld-finger swipe up", fingers, comment: "Trigger: a swipe up on the trackpad with this many fingers. A noun phrase.")
            case .down: return Loc.format("%lld-finger swipe down", fingers, comment: "Trigger: a swipe down on the trackpad with this many fingers.")
            case .left: return Loc.format("%lld-finger swipe left", fingers, comment: "Trigger: a swipe to the left on the trackpad with this many fingers.")
            case .right: return Loc.format("%lld-finger swipe right", fingers, comment: "Trigger: a swipe to the right on the trackpad with this many fingers.")
            }
        case .trackpadPinch(let fingers, let direction):
            switch direction {
            case .inward: return Loc.format("%lld-finger pinch in", fingers, comment: "Trigger: fingers move together on the trackpad (zoom out). A noun phrase.")
            case .outward: return Loc.format("%lld-finger pinch out", fingers, comment: "Trigger: fingers spread apart on the trackpad (zoom in). A noun phrase.")
            }
        case .keyboardShortcut(let combo):
            return combo.title
        case .trackpadEdgeSlide(let edge):
            switch edge {
            case .left: return Loc.string("Slide along the left edge", comment: "Trigger: one finger lands on the left edge of the trackpad and slides up or down along it. A noun phrase: it also stands first in the rule sentence.")
            case .right: return Loc.string("Slide along the right edge", comment: "Trigger: one finger lands on the right edge of the trackpad and slides up or down along it. A noun phrase.")
            }
        }
    }

    /// The trigger goes on while the finger moves and its rule follows it (ADR-0036), instead of firing once.
    public var isContinuous: Bool {
        if case .trackpadEdgeSlide = self { return true }
        return false
    }

    /// Which module produces this trigger. Used to tell a module which triggers it must watch for.
    public var sourceModuleID: String {
        switch self {
        case .trackpadTap, .trackpadSwipe, .trackpadPinch, .trackpadEdgeSlide: return "trackpad"
        case .keyboardShortcut: return "keyboard"
        }
    }

    /// The same trigger one step less specific, or nil if there is none: a quarter tap → its part → the
    /// whole trackpad → nil. RuleIndex walks this chain so the most specific rule that applies wins.
    public var lessSpecific: Trigger? {
        guard case .trackpadTap(let fingers, let zone?) = self else { return nil }
        return .trackpadTap(fingers: fingers, zone: zone.enclosing)
    }

    /// The trigger without a zone. Trigger recording returns taps like this; the editor offers the zone.
    public var withoutZone: Trigger {
        guard case .trackpadTap(let fingers, _) = self else { return self }
        return .trackpadTap(fingers: fingers)
    }
}
