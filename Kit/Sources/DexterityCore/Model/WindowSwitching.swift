import Foundation

/// How a rule switches windows (ADR-0044, #88, #90). `windows`: Dexterity's own list of the open windows. `apps`: the
/// app switcher of macOS (Command-Tab), driven by a synthetic Command key that is held for the whole gesture. An older
/// build does not know `apps`: it keeps such a rule as an unreadable one and never runs it (ADR-0030), so this needs no
/// schema bump.
public enum WindowSwitchStyle: String, Codable, CaseIterable, Sendable {
    case windows
    case apps

    /// In the action's choice, in plain words.
    public var title: String {
        switch self {
        case .windows: return Loc.string("Windows, in Dexterity's list", comment: "Choice for what switching windows switches between: the open windows, shown in a list that Dexterity draws. Use the macOS word for windows.")
        case .apps: return Loc.string("Apps, with the macOS app switcher", comment: "Choice for what switching windows switches between: the apps, with the app switcher of macOS (the one Command-Tab opens). Use the macOS name of the app switcher.")
        }
    }

    /// What the choice means, said honestly; nil where there is nothing to add.
    public var note: String? {
        switch self {
        case .windows: return nil
        case .apps: return Loc.string("Switches apps, not windows, with the app switcher of macOS. Dexterity holds the Command key for the whole gesture. If Dexterity is stopped by force in the middle of it, Command can stay pressed until you press it or start Dexterity again.", comment: "Explains the choice to switch apps with the macOS app switcher, under the choice in the rule editor. Dexterity presses the Command key (⌘) down for as long as the gesture lasts; if the app is killed in that moment, the key can stay pressed. Use the macOS name of the Command key.")
        }
    }
}

/// How a window switch ends (ADR-0044, #88).
public enum WindowSwitchPick: String, Codable, CaseIterable, Sendable {
    /// Lifting the fingers picks the selected window. Nothing happens when it is the front one.
    case lift
    /// The selected window is picked only if the fingers rested on it for a moment before they lifted
    /// (`WindowSwitchSelection.restTime`); any other lift cancels.
    case rest

    /// In the action's choice, in plain words.
    public var title: String {
        switch self {
        case .lift: return Loc.string("Lifting the fingers picks the window", comment: "Choice for how switching windows ends: the window that is selected when the fingers lift comes to the front. Sliding back to the first window cancels.")
        case .rest: return Loc.string("Resting on a window picks it", comment: "Choice for how switching windows ends: the selected window comes to the front only if the fingers stay still on it for a moment before they lift; lifting while still moving cancels.")
        }
    }
}

/// What a well-formed continuous rule follows (`Rule.followedTarget`, ADR-0044).
public enum FollowedTarget: Equatable, Sendable {
    case level(SystemLevel)
    case windows(style: WindowSwitchStyle, pick: WindowSwitchPick)
}

extension Rule {
    /// What a well-formed continuous rule follows; nil for every other rule.
    public var followedTarget: FollowedTarget? {
        guard trigger.isContinuous, isWellFormed else { return nil }
        switch actions[0] {
        case .adjustLevel(let level): return .level(level)
        case .switchWindows(let style, let pick): return .windows(style: style, pick: pick)
        default: return nil
        }
    }

    /// The level a well-formed continuous rule follows; nil for every other rule, a window switch too.
    public var followedLevel: SystemLevel? {
        if case .level(let level)? = followedTarget { return level }
        return nil
    }
}

extension Trigger {
    /// The axis along which a gesture that follows the fingers moves, so a list on screen can lie along it: the
    /// selection then moves the way the fingers move (ADR-0044). Edge slides go up and down; a turn is laid out
    /// horizontally.
    public var followAxis: SlideAxis {
        switch self {
        case .trackpadSlide(_, let axis): return axis
        case .trackpadEdgeSlide: return .vertical
        default: return .horizontal
        }
    }
}
