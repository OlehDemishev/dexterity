import Foundation

/// The triggers the rule editor offers in its searchable list (#6, ADR-0017).
///
/// The list holds every trackpad trigger the user could also record (`TriggerRecording.recordableTrackpadTriggers`),
/// so picking and recording offer the same set. Key combos have no list: there are too many, they are recorded.
///
/// Adding a trigger: a new `Trigger` case lands here in `entries`, `group(of:)` and `symbol(for:)`; the compiler
/// points at the switches. Options of a trigger (for example a tap zone) are edited next to the chosen trigger,
/// not as separate list entries, so the list stays short.
public enum TriggerCatalog {
    public enum Group: String, CaseIterable, Sendable {
        case tap, swipe, pinch, keyboard

        public var title: String {
            switch self {
            case .tap: return "Tap"
            case .swipe: return "Swipe"
            case .pinch: return "Pinch"
            case .keyboard: return "Keyboard"
            }
        }
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public var trigger: Trigger
        public var title: String
        public var keywords: [String]
        public var symbol: String
        public var group: Group

        public var id: String { title }
    }

    /// All list entries, grouped tap → swipe → pinch, then by finger count.
    public static let entries: [Entry] = {
        let all = TriggerRecording.recordableTrackpadTriggers.map(entry(for:))
        return all.sorted { a, b in
            let ga = Group.allCases.firstIndex(of: a.group)!, gb = Group.allCases.firstIndex(of: b.group)!
            if ga != gb { return ga < gb }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }()

    public static func search(_ query: String) -> [Entry] {
        entries.filter { CatalogSearch.matches(query, title: $0.title, keywords: $0.keywords) }
    }

    public static func entry(for trigger: Trigger) -> Entry {
        let group = group(of: trigger)
        var keywords = ["trackpad", "fingers", group.title]
        switch trigger {
        case .trackpadSwipe(_, let direction):
            keywords.append(direction.rawValue)
        case .trackpadPinch(_, let direction):
            keywords += direction == .inward ? ["zoom out", "squeeze"] : ["zoom in", "spread"]
        case .keyboardShortcut:
            keywords = ["key", "shortcut", "combo"]
        default:
            break
        }
        return Entry(trigger: trigger, title: trigger.title, keywords: keywords, symbol: symbol(for: trigger), group: group)
    }

    public static func group(of trigger: Trigger) -> Group {
        switch trigger {
        case .trackpadTap: return .tap
        case .trackpadSwipe: return .swipe
        case .trackpadPinch: return .pinch
        case .keyboardShortcut: return .keyboard
        }
    }

    /// SF Symbol name for a trigger.
    public static func symbol(for trigger: Trigger) -> String {
        switch trigger {
        case .trackpadTap: return "hand.tap"
        case .trackpadSwipe(_, let direction):
            switch direction {
            case .up: return "arrow.up"
            case .down: return "arrow.down"
            case .left: return "arrow.left"
            case .right: return "arrow.right"
            }
        case .trackpadPinch(_, let direction):
            return direction == .inward
                ? "arrow.down.right.and.arrow.up.left"
                : "arrow.up.left.and.arrow.down.right"
        case .keyboardShortcut: return "keyboard"
        }
    }
}

// MARK: - Tap zones (#19)

extension Trigger {
    /// The tap's zone; nil for the whole trackpad and for triggers that are not taps.
    public var tapZone: TapZone? {
        if case .trackpadTap(_, let zone) = self { return zone }
        return nil
    }

    /// Whether the trigger can carry a zone (only taps can).
    public var acceptsTapZone: Bool {
        if case .trackpadTap = self { return true }
        return false
    }

    /// The same tap with another zone (nil: the whole trackpad). Other triggers are returned unchanged.
    public func withTapZone(_ zone: TapZone?) -> Trigger {
        guard case .trackpadTap(let fingers, _) = self else { return self }
        return .trackpadTap(fingers: fingers, zone: zone)
    }
}

extension TriggerCatalog {
    /// Choices of the zone picker, in order: the whole trackpad (nil), the two parts, the four quarters.
    public static let tapZoneChoices: [TapZone?] = [nil] + TapZone.allCases.map { Optional($0) }

    public static func tapZoneTitle(_ zone: TapZone?) -> String {
        guard let zone else { return "Whole trackpad" }
        return zone.title.prefix(1).uppercased() + zone.title.dropFirst()
    }
}
