import Foundation

/// Where a rule works, as the editor shows it: one choice instead of two lists.
public enum AppScopeMode: String, CaseIterable, Hashable, Sendable {
    /// Everywhere: no app lists.
    case anyApp
    /// `onlyInApps`.
    case onlyIn
    /// `exceptApps`.
    case except

    public var title: String {
        switch self {
        case .anyApp: return Loc.string("Any app", comment: "“Works in” picker of a rule: every app.")
        case .onlyIn: return Loc.string("Only in", comment: "“Works in” picker of a rule: only in the apps listed below.")
        case .except: return Loc.string("Any app except", comment: "“Works in” picker of a rule: every app but the ones listed below.")
        }
    }
}

/// One action in a draft, with an identity of its own so the list can reorder and edit it in place.
public struct DraftAction: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var action: Action

    public init(id: UUID = UUID(), action: Action) {
        self.id = id
        self.action = action
    }
}

/// One condition in a draft ("While"), with an identity of its own so the list can edit it in place (#108, ADR-0053).
public struct DraftCondition: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var condition: RuleCondition

    public init(id: UUID = UUID(), condition: RuleCondition) {
        self.id = id
        self.condition = condition
    }
}

/// A rule being edited (#6, ADR-0017): "When <trigger> in <apps> do <actions>".
///
/// Unlike `Rule` it may be incomplete (no trigger yet, no actions, empty parameters); `problems` says why it
/// cannot be saved and `rule` builds the `Rule` only when there are none.
public struct RuleDraft: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var trigger: Trigger?
    public var scope: AppScopeMode
    /// Bundle IDs for `scope`. Kept when switching to `.anyApp`, so switching back loses nothing;
    /// not saved while the scope is `.anyApp`.
    public var apps: [String]
    public var actions: [DraftAction]
    public var allowExternalRun: Bool
    /// The click rule keeps back the normal click (#56, `Rule.suppressClick`). Kept while another trigger is
    /// chosen, so choosing the click again loses nothing; saved only for a click.
    public var suppressClick: Bool
    /// "While" (#108, ADR-0053): every one must hold for the rule to run. Edited in place; none is ever dropped or changed by saving.
    public var conditions: [DraftCondition]

    public init(
        id: UUID = UUID(),
        name: String = "",
        enabled: Bool = true,
        trigger: Trigger? = nil,
        scope: AppScopeMode = .anyApp,
        apps: [String] = [],
        actions: [DraftAction] = [],
        allowExternalRun: Bool = false,
        suppressClick: Bool = false,
        conditions: [DraftCondition] = []
    ) {
        self.conditions = conditions
        self.id = id
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.scope = scope
        self.apps = apps
        self.actions = actions
        self.allowExternalRun = allowExternalRun
        self.suppressClick = suppressClick
    }

    /// A draft of a saved rule.
    ///
    /// A rule written by hand may have both `onlyInApps` and `exceptApps`. That is the same as
    /// "only in" the first list minus the second, which is what the editor shows; the rule still works
    /// the same after saving.
    public init(rule: Rule) {
        let only = rule.onlyInApps ?? []
        let except = rule.exceptApps ?? []
        let scope: AppScopeMode
        let apps: [String]
        if !only.isEmpty {
            scope = .onlyIn
            let skipped = Set(except.map { $0.lowercased() })
            apps = only.filter { !skipped.contains($0.lowercased()) }
        } else if !except.isEmpty {
            scope = .except
            apps = except
        } else {
            scope = .anyApp
            apps = []
        }
        self.init(
            id: rule.id,
            name: rule.name,
            enabled: rule.enabled,
            trigger: rule.trigger,
            scope: scope,
            apps: apps,
            actions: rule.actions.enumerated().map { index, action in
                DraftAction(id: Self.actionID(rule: rule.id, index: index), action: action)
            },
            allowExternalRun: rule.allowExternalRun,
            suppressClick: rule.suppressClick,
            conditions: rule.conditions.enumerated().map { index, condition in
                DraftCondition(id: Self.actionID(rule: rule.id, index: index + 0x4000), condition: condition)
            }
        )
    }

    /// Action identities of a draft made from a saved rule depend only on the rule and the position, so
    /// two drafts of the same rule agree and SwiftUI keeps its views (and the text field focus).
    static func actionID(rule: UUID, index: Int) -> UUID {
        var bytes = rule.uuid
        withUnsafeMutableBytes(of: &bytes) { raw in
            raw[15] ^= UInt8(truncatingIfNeeded: index)
            raw[14] ^= UInt8(truncatingIfNeeded: index >> 8)
            raw[13] ^= 0x5A
        }
        return UUID(uuid: bytes)
    }

    // MARK: - Editing

    /// Sets the trigger from the picker or a recording. An edge slide chosen for a rule without actions
    /// gets the level that edge has by default (left brightness, right volume, ADR-0036), so the simple case
    /// is one choice; a slide with 3-5 fingers gets "Adjust volume" (ADR-0044).
    public mutating func setTrigger(_ newTrigger: Trigger?) {
        trigger = newTrigger
        if case .trackpadEdgeSlide(let edge)? = newTrigger, actions.isEmpty {
            let level = SystemLevel.allCases.first { $0.defaultEdge == edge } ?? .volume
            actions = [DraftAction(action: .adjustLevel(level: level))]
        } else if let newTrigger, newTrigger.isSlide || newTrigger.isTurn || newTrigger.isSpread, actions.isEmpty {
            // A slide, a turn or a spread has no edge to suggest a level (ADR-0044): the volume, the one people reach for.
            actions = [DraftAction(action: .adjustLevel(level: .volume))]
        }
    }

    public mutating func addApp(_ bundleID: String) {
        let id = bundleID.trimmed
        guard !id.isEmpty, !apps.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else { return }
        apps.append(id)
    }

    public mutating func removeApp(_ bundleID: String) {
        apps.removeAll { $0 == bundleID }
    }

    @discardableResult
    public mutating func addAction(_ kind: ActionKind) -> UUID {
        let item = DraftAction(action: kind.makeDefault())
        actions.append(item)
        return item.id
    }

    /// A new condition: `variable` is `on`. Starts with the name empty, so the editor asks for it before the rule can be saved.
    @discardableResult
    public mutating func addCondition(variable: String = "") -> UUID {
        let item = DraftCondition(condition: RuleCondition(variable: variable))
        conditions.append(item)
        return item.id
    }

    public mutating func removeCondition(id: UUID) {
        conditions.removeAll { $0.id == id }
    }

    public mutating func updateCondition(id: UUID, _ change: (RuleCondition) -> RuleCondition) {
        guard let i = conditions.firstIndex(where: { $0.id == id }) else { return }
        conditions[i].condition = change(conditions[i].condition)
    }

    public mutating func removeAction(id: UUID) {
        actions.removeAll { $0.id == id }
    }

    /// Moves an action one place up (-1) or down (+1). Does nothing at the ends.
    public mutating func moveAction(id: UUID, by offset: Int) {
        guard let from = actions.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard actions.indices.contains(to) else { return }
        actions.swapAt(from, to)
    }

    /// `List.onMove` semantics.
    public mutating func moveActions(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { actions[$0] }
        var rest = actions.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(insertAt, rest.count)))
        actions = rest
    }

    public mutating func updateAction(id: UUID, _ change: (Action) -> Action) {
        guard let i = actions.firstIndex(where: { $0.id == id }) else { return }
        actions[i].action = change(actions[i].action)
    }

    // MARK: - Saving

    /// The bundle IDs saved as `onlyInApps` / `exceptApps`.
    public var onlyInApps: [String]? { scope == .onlyIn && !apps.isEmpty ? apps : nil }
    public var exceptApps: [String]? { scope == .except && !apps.isEmpty ? apps : nil }

    /// The name that is saved: the one typed, or the actions' titles if none was typed.
    public var effectiveName: String {
        let typed = name.trimmed
        if !typed.isEmpty { return typed }
        let titles = actions.map(\.action.title)
        return titles.isEmpty
            ? Loc.string("Untitled", comment: "Name of a rule that has no name and no actions.")
            : RuleSentence.then(titles)
    }

    /// Why the draft cannot be saved. Empty if it can.
    public var problems: [DraftProblem] {
        var list: [DraftProblem] = []
        if trigger == nil { list.append(.noTrigger) }
        if case .systemEvent? = trigger, trigger?.hasUsableKeys == false { list.append(.noEventApp) }
        if scope == .onlyIn && apps.isEmpty { list.append(.noApps) }
        if actions.isEmpty { list.append(.noActions) }
        if let typed = trigger?.typedParts, let problem = Abbreviation.problem(typed.text) {
            list.append(.abbreviation(problem.message))
        }
        if savesSuppressClick, case .trackpadClick(let fingers, let zone)? = trigger,
           !ClickSuppression.allows(fingers: fingers, zone: zone) {
            list.append(.oneFingerClickKept)
        }
        if let trigger {
            if trigger.isContinuous, !actions.isEmpty, actions.count != 1 || !actions[0].action.isContinuous {
                list.append(.continuousNeedsOneLevel)
            } else if !trigger.isContinuous, actions.contains(where: { $0.action.isContinuous }) {
                list.append(.levelNeedsContinuousTrigger)
            }
        }
        for (index, item) in actions.enumerated() {
            if let message = ActionCatalog.problem(in: item.action) {
                list.append(.action(id: item.id, position: index + 1, message: message))
            }
        }
        for (index, item) in conditions.enumerated() {
            if let message = Self.problem(in: item.condition) {
                list.append(.condition(id: item.id, position: index + 1, message: message))
            }
        }
        return list
    }

    /// Why a condition cannot be saved, or nil.
    public static func problem(in condition: RuleCondition) -> String? {
        if let problem = ActionCatalog.variableProblem(name: condition.variable) { return problem }
        return ActionCatalog.valueProblem(condition.value)
    }

    /// The conditions as saved: exactly as in the draft. A name or value with blanks at an end is a problem, never trimmed silently.
    public var savedConditions: [RuleCondition] {
        conditions.map(\.condition)
    }

    public var canSave: Bool { problems.isEmpty }

    /// The rule to save, or nil while there are problems.
    public var rule: Rule? {
        guard canSave, let trigger else { return nil }
        return Rule(
            id: id,
            name: effectiveName,
            enabled: enabled,
            trigger: trigger,
            onlyInApps: onlyInApps,
            exceptApps: exceptApps,
            actions: actions.map(\.action.trimmedForSaving),
            allowExternalRun: allowExternalRun,
            suppressClick: savesSuppressClick,
            conditions: savedConditions
        )
    }

    /// Whether `suppressClick` is saved: only for a click (#56).
    var savesSuppressClick: Bool {
        guard suppressClick, case .trackpadClick? = trigger else { return false }
        return true
    }

    /// The rule would keep back the normal click (`Rule.suppressesNormalClick`).
    public var suppressesNormalClick: Bool {
        guard savesSuppressClick, case .trackpadClick(let fingers, let zone)? = trigger else { return false }
        return ClickSuppression.allows(fingers: fingers, zone: zone)
    }

    /// The name shown in the list, the title bar and the name field's placeholder: "New rule" for a new
    /// draft with no name typed, otherwise the name that would be saved.
    public func displayName(isNew: Bool) -> String {
        isNew && name.trimmed.isEmpty ? Loc.string("New rule", comment: "Name shown for a new rule before a name is typed.") : effectiveName
    }

    /// Whether the draft says the same as `rule` (action identities and the hidden app list of
    /// `.anyApp` do not count).
    public func sameContent(as rule: Rule?) -> Bool {
        guard let rule else { return false }
        return normalized == RuleDraft(rule: rule).normalized
    }

    private var normalized: RuleDraft {
        var copy = self
        copy.name = effectiveName
        copy.actions = actions.map { DraftAction(id: Self.zeroID, action: $0.action.trimmedForSaving) }
        copy.suppressClick = savesSuppressClick
        copy.conditions = savedConditions.map { DraftCondition(id: Self.zeroID, condition: $0) }
        if scope == .anyApp || (scope == .except && apps.isEmpty) {
            copy.scope = .anyApp
            copy.apps = []
        }
        return copy
    }

    private static let zeroID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// A copy under a new id for "Duplicate". Off, so it never fights the original for the same trigger.
    public func duplicated() -> RuleDraft {
        var copy = self
        copy.id = UUID()
        copy.name = Loc.format("%@ copy", effectiveName, comment: "Name of a duplicated rule, like Finder's “copy” suffix. %@ is the original name.")
        copy.enabled = false
        copy.actions = actions.map { DraftAction(action: $0.action) }
        copy.conditions = conditions.map { DraftCondition(condition: $0.condition) }
        return copy
    }

    public var executesCode: Bool { actions.contains { $0.action.executesCode } }
}

/// Why a draft cannot be saved. `message` is shown next to the Save button.
public enum DraftProblem: Hashable, Sendable {
    case noTrigger
    case noApps
    case noActions
    /// The trigger is an app opening or quitting and no app is chosen (ADR-0071).
    case noEventApp
    /// An action's parameter is missing or wrong. `position` counts from 1.
    case action(id: UUID, position: Int, message: String)
    /// A gesture that follows the fingers (an edge slide, a slide, a turn) with other actions than one that follows
    /// them: Adjust level or Switch windows (ADR-0036, ADR-0044).
    case continuousNeedsOneLevel
    /// A level action or a window switch under a trigger that fires once.
    case levelNeedsContinuousTrigger
    /// A condition's variable or value is missing or too long. `position` counts from 1.
    case condition(id: UUID, position: Int, message: String)
    /// A one-finger click outside the corners asks to keep back the normal click (#56, ADR-0040).
    case oneFingerClickKept
    /// The abbreviation of a "typing" trigger cannot be used (#109): why.
    case abbreviation(String)

    public var message: String {
        switch self {
        case .noTrigger: return Loc.string("Choose or record a trigger.", comment: "Why a rule cannot be saved.")
        case .noApps: return Loc.string("Choose at least one app, or choose Any app.", comment: "Why a rule cannot be saved. “Any app” is a choice of the Works in picker: use the same words.")
        case .noActions: return Loc.string("Add at least one action.", comment: "Why a rule cannot be saved.")
        case .noEventApp: return Loc.string("Choose the app that opens or quits.", comment: "Why a rule cannot be saved: its trigger is an app opening or quitting and no app is chosen.")
        case .continuousNeedsOneLevel: return Loc.string("A gesture that follows the fingers needs exactly one action: Adjust level or Switch windows.", comment: "Why a rule cannot be saved. A gesture that follows the fingers is one where the volume, the brightness or a list of windows follows the fingers while they move (a slide along an edge, a slide with 3-5 fingers, a turn). “Adjust level” and “Switch windows” are the names of the two actions that can do it: use the same words.")
        case .levelNeedsContinuousTrigger: return Loc.string("Adjust level and Switch windows work only with a gesture that follows the fingers.", comment: "Why a rule cannot be saved. A gesture that follows the fingers is one where the volume, the brightness or a list of windows follows the fingers while they move (a slide along an edge, a slide with 3-5 fingers, a turn). “Adjust level” and “Switch windows” are the names of the two actions that can do it: use the same words.")
        case .oneFingerClickKept: return Loc.string("A click with one finger can replace the normal click only in a corner of the trackpad. Choose a corner, more fingers, or keep the normal click.", comment: "Why a rule cannot be saved: a 1-finger click rule that would stop the normal click anywhere but in a corner (people click with one finger all day).")
        case .abbreviation(let message): return message
        case .condition(_, let position, let message):
            return Loc.format("Condition %1$lld: %2$@.", position, message, comment: "Why a rule cannot be saved: a problem with one condition of the “While” list. %1$lld is the condition's number in the list, %2$@ the problem, e.g. “Enter a name of 1 to 40 characters for the variable”.")
        case .action(_, let position, let message):
            return Loc.format("Action %1$lld: %2$@.", position, message, comment: "Why a rule cannot be saved: a problem with one action. %1$lld is the action's number in the list, %2$@ the problem, e.g. “Enter a link to open”.")
        }
    }
}
