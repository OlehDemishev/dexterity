import Foundation

/// The three parts of "When <trigger> in <apps> do <actions>" for a draft, with app names (#6, ADR-0017).
public struct RuleSentence: Hashable, Sendable {
    public var trigger: String
    public var apps: String
    public var actions: String

    public init(_ draft: RuleDraft, appName: (String) -> String = { $0 }) {
        trigger = draft.trigger?.title ?? "…"
        let names = draft.apps.map(appName)
        switch draft.scope {
        case .onlyIn where !names.isEmpty:
            apps = Self.list(names)
        case .except where !names.isEmpty:
            apps = "any app except " + Self.list(names)
        case .onlyIn:
            apps = "…"
        default:
            apps = "any app"
        }
        let titles = draft.actions.map { item -> String in
            if case .openApp(let bundleID) = item.action, !bundleID.isEmpty { return "Open \(appName(bundleID))" }
            return item.action.title
        }
        actions = titles.isEmpty ? "…" : titles.joined(separator: ", then ")
    }

    public var text: String { "When \(trigger) in \(apps), do \(actions)" }

    /// "A", "A or B", "A, B or C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " or " + names.last!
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
