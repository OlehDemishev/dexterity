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
        case tap, swipe, pinch, edge, keyboard

        public var title: String {
            switch self {
            case .tap: return Loc.string("Tap", comment: "Section of the trigger list: taps on the trackpad. A noun.")
            case .swipe: return Loc.string("Swipe", comment: "Section of the trigger list: swipes on the trackpad. A noun.")
            case .pinch: return Loc.string("Pinch", comment: "Section of the trigger list: pinches on the trackpad. A noun.")
            case .edge: return Loc.string("Edge slide", comment: "Section of the trigger list: one finger slides along an edge of the trackpad to change brightness or volume. A noun.")
            case .keyboard: return Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.")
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

    /// All list entries in the app's language, grouped tap → swipe → pinch, then by finger count. Ordered by
    /// the English titles, so the order is the same in every language.
    public static var entries: [Entry] {
        let all = TriggerRecording.recordableTrackpadTriggers.map { trigger in
            (entry: entry(for: trigger), english: Loc.inEnglish { trigger.title })
        }
        return all.sorted { a, b in
            let ga = Group.allCases.firstIndex(of: a.entry.group)!, gb = Group.allCases.firstIndex(of: b.entry.group)!
            if ga != gb { return ga < gb }
            return a.english.localizedStandardCompare(b.english) == .orderedAscending
        }.map { $0.entry }
    }

    public static func search(_ query: String) -> [Entry] {
        entries.filter { CatalogSearch.matches(query, title: $0.title, keywords: $0.keywords) }
    }

    /// The entry with its search words in the app's language and in English, so "swipe" still finds swipes
    /// in German (#41).
    public static func entry(for trigger: Trigger) -> Entry {
        let localized = keywords(for: trigger)
        // The English title too, as ActionCatalog does: "pinch in" must find the pinch in, not only the
        // pinch out whose English keywords hold "in" (#42 review).
        let english = Loc.inEnglish { CatalogSearch.words(trigger.title) + keywords(for: trigger) }
        return Entry(trigger: trigger, title: trigger.title,
                     keywords: localized == english ? localized : localized + english,
                     symbol: symbol(for: trigger), group: group(of: trigger))
    }

    private static func keywords(for trigger: Trigger) -> [String] {
        let group = group(of: trigger)
        var keywords = [Loc.string("trackpad", comment: "Search word for every trackpad trigger. Not shown. Use the macOS word for trackpad."),
                        Loc.string("fingers", comment: "Search word for every trackpad trigger. Not shown."),
                        group.title]
        switch trigger {
        case .trackpadSwipe(_, let direction):
            switch direction {
            case .up: keywords.append(Loc.string("up", comment: "Search word for swipes up. Not shown."))
            case .down: keywords.append(Loc.string("down", comment: "Search word for swipes down. Not shown."))
            case .left: keywords.append(Loc.string("left", comment: "Search word for swipes to the left. Not shown."))
            case .right: keywords.append(Loc.string("right", comment: "Search word for swipes to the right. Not shown."))
            }
        case .trackpadPinch(_, let direction):
            keywords.append(direction == .inward
                ? Loc.string("zoom out squeeze", comment: "Search words for a pinch in, separated by spaces. Not shown.")
                : Loc.string("zoom in spread", comment: "Search words for a pinch out, separated by spaces. Not shown."))
        case .keyboardShortcut:
            keywords = [Loc.string("key shortcut combo", comment: "Search words for a key combo trigger, separated by spaces. Not shown.")]
        case .trackpadEdgeSlide(let edge):
            keywords.append(Loc.string("edge slider brightness volume sound display", comment: "Search words for the edge slides, separated by spaces. Not shown."))
            keywords.append(edge == .left
                ? Loc.string("left", comment: "Search word for swipes to the left. Not shown.")
                : Loc.string("right", comment: "Search word for swipes to the right. Not shown."))
        default:
            break
        }
        return keywords.flatMap { $0.split(separator: " ").map(String.init) }
    }

    public static func group(of trigger: Trigger) -> Group {
        switch trigger {
        case .trackpadTap: return .tap
        case .trackpadSwipe: return .swipe
        case .trackpadPinch: return .pinch
        case .trackpadEdgeSlide: return .edge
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
        case .trackpadEdgeSlide(let edge):
            return edge == .left ? "rectangle.lefthalf.inset.filled" : "rectangle.righthalf.inset.filled"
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
        guard let zone else { return Loc.string("Whole trackpad", comment: "Tap zone picker: the tap counts anywhere on the trackpad.") }
        return zone.title.prefix(1).uppercased() + zone.title.dropFirst()
    }
}
