import Foundation

public enum SwipeDirection: String, Codable, CaseIterable, Sendable {
    case up, down, left, right
}

public enum PinchDirection: String, Codable, CaseIterable, Sendable {
    case inward = "in"
    case outward = "out"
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

    public var title: String {
        switch self {
        case .trackpadTap(let fingers, let zone):
            guard let zone else { return "\(fingers)-finger tap" }
            return "\(fingers)-finger tap on the \(zone.title)"
        case .trackpadSwipe(let fingers, let direction):
            return "\(fingers)-finger swipe \(direction.rawValue)"
        case .trackpadPinch(let fingers, let direction):
            return "\(fingers)-finger pinch \(direction.rawValue)"
        case .keyboardShortcut(let combo):
            return combo.title
        }
    }

    /// Which module produces this trigger. Used to tell a module which triggers it must watch for.
    public var sourceModuleID: String {
        switch self {
        case .trackpadTap, .trackpadSwipe, .trackpadPinch: return "trackpad"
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
