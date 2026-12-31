import Foundation

/// The chips above the list of rules (#180, ADR-0064 point 3). Every trigger belongs to exactly one of the three kinds.
public enum RuleFilter: String, CaseIterable, Sendable {
    case all, trackpad, keyboard, others

    /// The kind of a trigger. A switch over every kind: a new one does not compile until it has a chip.
    public static func kind(of trigger: Trigger?) -> RuleFilter {
        // A new rule without a trigger yet.
        guard let trigger else { return .others }
        switch trigger {
        case .trackpadTap, .trackpadDoubleTap, .trackpadSwipe, .trackpadPinch, .trackpadEdgeSlide, .trackpadClick,
             .trackpadForceClick, .trackpadEdgeSwipe, .trackpadRotate, .trackpadHold, .trackpadTipTap, .trackpadSlide,
             .trackpadTurn, .trackpadSpread, .trackpadShape:
            return .trackpad
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .modifierTap:
            return .keyboard
        case .mouseButton, .screenEdge, .systemEvent:
            return .others
        // An abbreviation belongs to the words typed, not to keys.
        case .typedText:
            return .others
        }
    }

    public func shows(_ trigger: Trigger?) -> Bool {
        self == .all || Self.kind(of: trigger) == self
    }
}

/// The search field of the list of rules: every word typed must be somewhere in what is searched (name, sentence with its apps),
/// ignoring case and diacritics. No copy of the searched texts is made.
public enum RuleSearch {
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public static func matches(_ words: [String], in texts: [String]) -> Bool {
        words.allSatisfy { word in
            texts.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
