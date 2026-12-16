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
public enum Trigger: Codable, Hashable, Sendable {
    case trackpadTap(fingers: Int)
    case trackpadSwipe(fingers: Int, direction: SwipeDirection)
    case trackpadPinch(fingers: Int, direction: PinchDirection)
    case keyboardShortcut(combo: KeyCombo)

    public var title: String {
        switch self {
        case .trackpadTap(let fingers):
            return "\(fingers)-finger tap"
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
}
