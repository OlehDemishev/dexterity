import Foundation

/// The three parts of "When <trigger> in <apps> do <actions>" for a draft, with app names (#6, ADR-0017),
/// in the app's language (#41). The sentence is one text with three values, so every language puts them
/// where its grammar wants them.
public struct RuleSentence: Hashable, Sendable {
    public var trigger: String
    public var apps: String
    public var actions: String
    /// The conditions of the rule (“navigation” is “on”), or nil for a rule without (#108, ADR-0053).
    public var conditions: String?

    public init(_ draft: RuleDraft, shapes: ShapeLibrary = .readyMade, layouts: [KeyboardLayoutInfo] = [],
                appName: (String) -> String = { $0 }) {
        let missing = Loc.string("…", comment: "Stands for a part of the rule sentence that is not chosen yet (no trigger, no app, no action).")
        if let title = draft.trigger?.title(shapes: shapes) {
            // A click rule that keeps back the normal click says so where the trigger is named (#56).
            trigger = draft.suppressesNormalClick
                ? Loc.format("%@ instead of the normal click", title, comment: "Rule sentence, the trigger part of a click rule that keeps back the normal click: the rule runs and the click itself does not happen. %@ is the trigger, e.g. “3-finger click”.")
                : title
        } else {
            trigger = missing
        }
        let names = draft.apps.map(appName)
        switch draft.scope {
        case .onlyIn where !names.isEmpty:
            apps = Self.list(names)
        case .except where !names.isEmpty:
            apps = Loc.format("any app except %@", Self.list(names), comment: "Rule sentence, the apps part after “in”: every app but these. %@ is a list of app names, e.g. “Finder or Mail”.")
        case .onlyIn:
            apps = missing
        default:
            apps = Loc.string("any app", comment: "Rule sentence, the apps part after “in”: the rule works in every app. Must fit the grammar of “in %2$@” in the rule sentence.")
        }
        let titles = draft.actions.map { item -> String in
            if case .openApp(let bundleID) = item.action, !bundleID.isEmpty {
                return Loc.format("Open %@", appName(bundleID), comment: "Action title: open an app or a link. %@ is an app name, a bundle ID or a link.")
            }
            // A layout's name only where it is read off the Mac for the screen; titles never hold it (ADR-0055 point 9).
            if case .switchLayout(.chosen(let id)) = item.action, let name = layouts.first(where: { $0.id == id })?.name {
                return Loc.format("Switch to “%@”", name, comment: "Rule sentence, an action part: select this keyboard layout (input source). %@ is the name macOS shows for it, e.g. “U.S.”. Use the quotation marks of your language.")
            }
            return item.action.title
        }
        actions = titles.isEmpty ? missing : Self.then(titles)
        let wanted = draft.conditions.map(\.condition)
        conditions = wanted.isEmpty ? nil : RuleCondition.phrase(of: wanted)
    }

    /// The whole sentence: "When 4-finger tap in any app, do Quit app".
    public var text: String {
        segments.map(\.text).joined()
    }

    /// The sentence in pieces, so the editor can set the three values in bold: argument 0 is the trigger,
    /// 1 the apps, 2 the actions.
    public var segments: [Loc.Segment] {
        if let conditions {
            return Loc.segments("When %1$@ in %2$@ while %4$@, do %3$@", [trigger, apps, actions, conditions], comment: "The rule sentence of a rule with conditions. %1$@ is the trigger (e.g. “4-finger tap”), %2$@ the apps (e.g. “any app”), %3$@ the actions (e.g. “Quit app, then Open Mail”), %4$@ the conditions (e.g. ““navigation” is “on””). Keep every placeholder.")
        }
        return Loc.segments("When %1$@ in %2$@, do %3$@", [trigger, apps, actions], comment: "The rule sentence. %1$@ is the trigger (e.g. “4-finger tap”), %2$@ the apps (e.g. “any app” or “Safari or Mail”), %3$@ the actions (e.g. “Quit app, then Open Mail”). Titles inside keep their capital letters, so a form like “%1$@ in %2$@: %3$@” may read better than a literal translation.")
    }

    /// "A", "A or B", "A, B or C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        let head = names.dropLast().dropFirst().reduce(names[0]) { result, name in
            Loc.format("%1$@, %2$@", result, name, comment: "Joins app names in a list before the last one: “Safari, Mail”.")
        }
        return Loc.format("%1$@ or %2$@", head, names.last!, comment: "Joins the last app name to a list of apps a rule works in: “Safari, Mail or Notes”.")
    }

    /// "A", "A, then B", "A, then B, then C".
    static func then(_ titles: [String]) -> String {
        guard let first = titles.first else { return "" }
        return titles.dropFirst().reduce(first) { result, title in
            Loc.format("%1$@, then %2$@", result, title, comment: "Joins the actions of a rule in order: “Quit app, then Open Mail”. Also used for the name of a rule without a typed name.")
        }
    }
}

public enum RuleJSON {
    /// The rule as it is written to rules/<profile>.json (same formatting as the config store).
    public static func string(for rule: Rule) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(rule), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}
