import Foundation

/// Rules and key remaps read from another app's export (ADR-0072): BetterTouchTool, Karabiner-Elements or Rectangle. Pure: nothing
/// is saved or run here. What cannot be taken over exactly is left out and listed; a rule is never taken in part.
public struct AppImport: Equatable, Sendable {
    public enum Source: String, Sendable {
        case betterTouchTool, karabiner, rectangle

        public var title: String {
            switch self {
            case .betterTouchTool: return "BetterTouchTool"
            case .karabiner: return "Karabiner-Elements"
            case .rectangle: return "Rectangle"
            }
        }
    }

    /// Why one entry was left out.
    public enum Reason: Hashable, Sendable {
        case trigger, action, condition, keys, appNotFound, hyper

        public var message: String {
            switch self {
            case .trigger: return Loc.string("Dexterity has no such trigger.", comment: "Import from another app: why an entry was left out.")
            case .action: return Loc.string("Dexterity has no such action.", comment: "Import from another app: why an entry was left out.")
            case .condition: return Loc.string("It has a condition that cannot be taken over.", comment: "Import from another app: why an entry was left out. A condition limits when the entry works.")
            case .keys: return Loc.string("Its keys cannot be read.", comment: "Import from another app: why an entry was left out.")
            case .appNotFound: return Loc.string("The app it names was not found on this Mac.", comment: "Import from another app: why an entry was left out.")
            case .hyper: return Loc.string("Set this up as Hyper in the section Keyboard.", comment: "Import from another app: why an entry that makes a Hyper key was left out. “Keyboard” is the name of a section.")
            }
        }
    }

    public struct Skipped: Hashable, Sendable {
        /// As the other app has it: shown on screen only.
        public var what: String
        public var reason: Reason

        public init(_ what: String, _ reason: Reason) {
            self.what = what
            self.reason = reason
        }
    }

    public var source: Source
    public var rules: [Rule] = []
    public var remaps: [KeyRemap] = []
    public var skipped: [Skipped] = []

    public init(source: Source) { self.source = source }

    public var isEmpty: Bool { rules.isEmpty && remaps.isEmpty }

    /// An export of these apps is far smaller.
    public static let maxBytes = 10_000_000
    /// More entries than this are not looked at.
    public static let maxEntries = 2000

    /// Nil: not an export of one of the three. `bundleID`: the id of the app at a path, asked only for "open app".
    public static func read(_ data: Data, bundleID: (String) -> String? = { _ in nil }) -> AppImport? {
        guard data.count <= maxBytes, let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let root = json as? [String: Any] {
            if root["shortcuts"] is [String: Any], root["bundleId"] as? String == "com.knollsoft.Rectangle" { return rectangle(root) }
            if let profiles = root["profiles"] as? [[String: Any]] { return karabiner(profiles) }
            if let content = root["BTTPresetContent"] as? [[String: Any]] { return betterTouchTool(content, bundleID: bundleID) }
            return nil
        }
        if let list = json as? [[String: Any]], list.contains(where: { $0.keys.contains { $0.hasPrefix("BTT") } }) {
            return betterTouchTool(list, bundleID: bundleID)
        }
        return nil
    }

    /// Takes the rule if it is one Dexterity can run as it stands.
    mutating func take(_ trigger: Trigger, _ actions: [Action], apps: [String]? = nil, enabled: Bool = true, what: String) {
        var draft = RuleDraft(trigger: trigger, scope: apps == nil ? .anyApp : .onlyIn, apps: apps ?? [],
                              actions: actions.map { DraftAction(action: $0) })
        draft.enabled = enabled
        guard let rule = draft.rule, rule.isWellFormed, rule.trigger.hasUsableKeys, actions.allSatisfy(\.canBeStored) else {
            skipped.append(Skipped(what, .trigger))
            return
        }
        rules.append(rule)
    }
}
