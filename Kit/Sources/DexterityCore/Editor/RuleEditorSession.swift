import Foundation

/// The rule editor's state (#6) without any UI: the saved rules as the engine reports them, plus the drafts
/// the user has opened.
///
/// Outside edits (the file watcher reloads the rules while a draft is open) are resolved like this:
/// - a draft without changes follows the saved rule silently;
/// - a draft that now says the same as the saved rule becomes clean (this is also how our own save lands);
/// - a draft with changes is never overwritten. It shows `.changedElsewhere` or `.deletedElsewhere`, and
///   the user either saves it (their version wins, they were told) or discards it (the saved one wins).
public struct RuleEditorSession: Sendable {
    public enum DraftState: Hashable, Sendable {
        /// No unsaved changes.
        case clean
        /// Unsaved changes on top of the saved rule.
        case modified
        /// Never saved.
        case new
        /// Unsaved changes, and the saved rule changed outside the editor since editing began.
        case changedElsewhere
        /// Unsaved changes, and the saved rule was deleted outside the editor.
        case deletedElsewhere

        public var hasUnsavedChanges: Bool { self != .clean }
    }

    /// One row of the rule list.
    public struct Row: Identifiable, Hashable, Sendable {
        public var draft: RuleDraft
        public var state: DraftState
        public var id: UUID { draft.id }
    }

    private struct Edit: Hashable, Sendable {
        var draft: RuleDraft
        /// The saved rule the draft started from, or last matched. nil for a new rule.
        var base: Rule?
        /// For a new draft copied from a saved rule (Duplicate): that rule, as it was.
        var madeFrom: Rule?
    }

    public private(set) var rules: [Rule]
    private var edits: [UUID: Edit] = [:]
    /// Drafts without a saved rule, listed after the saved rules in this order: new drafts, and drafts
    /// with changes whose rule was deleted outside the editor (so their edits stay reachable).
    private var newIDs: [UUID] = []

    public init(rules: [Rule] = []) {
        self.rules = rules
    }

    // MARK: - Reading

    public func savedRule(_ id: UUID) -> Rule? {
        rules.first { $0.id == id }
    }

    /// The draft to show for `id`: the open one, or a fresh one of the saved rule.
    public func draft(for id: UUID) -> RuleDraft? {
        if let edit = edits[id] { return edit.draft }
        return savedRule(id).map(RuleDraft.init(rule:))
    }

    /// The saved rule the draft of `id` was made from, as the user saw it: the base of an open draft, the
    /// rule a new draft was copied from, or the saved rule itself. nil for a rule started empty. Sent with
    /// a save (`upsertRule(basedOn:)`, ADR-0034): the engine approves only what was made from something
    /// allowed to run and still in the file.
    public func madeFrom(_ id: UUID) -> Rule? {
        if let edit = edits[id] { return edit.base ?? edit.madeFrom }
        return savedRule(id)
    }

    public func state(of id: UUID) -> DraftState? {
        guard let edit = edits[id] else { return savedRule(id) == nil ? nil : .clean }
        let current = savedRule(id)
        guard let base = edit.base else { return current == nil ? .new : .changedElsewhere }
        if edit.draft.sameContent(as: base) && current == base { return .clean }
        guard let current else { return .deletedElsewhere }
        if current != base { return .changedElsewhere }
        return .modified
    }

    /// Saved rules in file order, then new drafts.
    public var rows: [Row] {
        let saved = rules.map { rule in
            // Without an edit nothing is searched for: thousands of rules stay fast.
            guard edits[rule.id] != nil else { return Row(draft: RuleDraft(rule: rule), state: .clean) }
            return Row(draft: draft(for: rule.id) ?? RuleDraft(rule: rule), state: state(of: rule.id) ?? .clean)
        }
        let fresh = newIDs.compactMap { id -> Row? in
            guard let edit = edits[id], savedRule(id) == nil else { return nil }
            return Row(draft: edit.draft, state: state(of: id) ?? .new)
        }
        return saved + fresh
    }

    public var hasUnsavedChanges: Bool {
        edits.keys.contains { state(of: $0)?.hasUnsavedChanges == true }
    }

    // MARK: - Editing

    /// Stores an edited draft.
    public mutating func setDraft(_ draft: RuleDraft) {
        if var edit = edits[draft.id] {
            edit.draft = draft
            edits[draft.id] = edit
        } else {
            edits[draft.id] = Edit(draft: draft, base: savedRule(draft.id))
        }
    }

    public mutating func updateDraft(_ id: UUID, _ change: (inout RuleDraft) -> Void) {
        guard var draft = draft(for: id) else { return }
        change(&draft)
        setDraft(draft)
    }

    /// Starts a new, unsaved rule and returns its id.
    @discardableResult
    public mutating func newDraft(_ draft: RuleDraft = RuleDraft(), madeFrom: Rule? = nil) -> UUID {
        edits[draft.id] = Edit(draft: draft, base: nil, madeFrom: madeFrom)
        newIDs.append(draft.id)
        return draft.id
    }

    /// Drops unsaved changes: the saved rule shows again; a new rule disappears.
    public mutating func discardChanges(_ id: UUID) {
        edits[id] = nil
        newIDs.removeAll { $0 == id }
    }

    /// The enabled switch in the list was flipped (and a command sent). Moves the draft and its base
    /// along, so the coming reload is not mistaken for an outside change.
    public mutating func noteEnabledChange(_ id: UUID, enabled: Bool) {
        guard var edit = edits[id] else { return }
        edit.draft.enabled = enabled
        edit.base?.enabled = enabled
        edits[id] = edit
    }

    // MARK: - Saved rules from the engine

    /// New saved rules from the engine: after our own command or an outside edit of the file.
    public mutating func update(rules newRules: [Rule]) {
        rules = newRules
        for (id, edit) in edits {
            let current = savedRule(id)
            if let current, edit.draft.sameContent(as: current) {
                // Saved as the draft says (our own save, or the same edit made elsewhere): clean.
                // Keep the draft itself so its action identities, and the UI's focus, survive.
                edits[id]?.base = current
                newIDs.removeAll { $0 == id }
            } else if current == nil, edit.base != nil, !edit.draft.sameContent(as: edit.base) {
                // Deleted elsewhere while the draft has changes: keep listing it.
                if !newIDs.contains(id) { newIDs.append(id) }
            } else if let base = edit.base, edit.draft.sameContent(as: base) {
                // No changes of ours: follow the file.
                if let current {
                    // Actions keep their identity by position, as in a draft of a rule never edited here: a notice or
                    // a text field stays with its action, also for a rule made in this session.
                    var followed = RuleDraft(rule: current)
                    for (index, action) in zip(followed.actions.indices, edit.draft.actions) {
                        followed.actions[index].id = action.id
                    }
                    // An action that is new here must not get the identity of one that moved up when another was removed.
                    var used = Set(edit.draft.actions.map(\.id))
                    for index in followed.actions.indices.dropFirst(edit.draft.actions.count)
                    where !used.insert(followed.actions[index].id).inserted {
                        followed.actions[index].id = UUID()
                    }
                    edits[id] = Edit(draft: followed, base: current)
                } else {
                    edits[id] = nil
                }
            }
            // Otherwise the draft has changes: keep them; `state` reports any outside change.
        }
    }

    // MARK: - Recording

    /// What a trigger recording was started for.
    public enum RecordingTarget: Hashable, Sendable {
        /// The rule's trigger.
        case trigger(ruleID: UUID)
        /// The keys of a "Press keys" action.
        case keys(ruleID: UUID, actionID: UUID)
        /// One key of a "Press several keys" action (#108): the one at `index`, or a new one at the end when `index` is the count.
        /// `keys` are the keys of the action when the recording began: a recording is applied only to the list it was started for, so
        /// a key removed or added meanwhile never lands in another place.
        case keyInSequence(ruleID: UUID, actionID: UUID, index: Int, keys: [KeyCombo])
        /// The key of the step at `index` of a macro (#114). `steps` as `keys` above.
        case macroKey(ruleID: UUID, actionID: UUID, index: Int, steps: [MacroStep])

        /// A key of a Press several keys action is being recorded for a list that is not the action's list now, for any reason (an edit,
        /// a reload, a revert): the recording has to end, and its notice stands under the action, not under a row of the old list.
        public func isStale(in draft: RuleDraft?) -> Bool {
            if case .macroKey(_, let actionID, _, let steps) = self {
                return draft?.actions.first(where: { $0.id == actionID })?.action.macro?.steps != steps
            }
            guard case .keyInSequence(_, let actionID, _, let keys) = self else { return false }
            guard let combos = draft?.actions.first(where: { $0.id == actionID })?.action.keyCombos else { return true }
            return combos != keys
        }

        /// Whether `other` is a recording for the same action (whatever its row or list): a notice for one is shown for the other.
        public func isForSameAction(as other: RecordingTarget) -> Bool {
            guard let mine = actionID, let theirs = other.actionID else { return self == other }
            return ruleID == other.ruleID && mine == theirs
        }

        public var ruleID: UUID {
            switch self {
            case .trigger(let id), .keys(let id, _), .keyInSequence(let id, _, _, _), .macroKey(let id, _, _, _): return id
            }
        }

        /// The action this recording is for, if it is for one.
        public var actionID: UUID? {
            switch self {
            case .trigger: return nil
            case .keys(_, let id), .keyInSequence(_, let id, _, _), .macroKey(_, let id, _, _): return id
            }
        }
    }

    /// What the editor tells the user after a recording that did not set anything.
    /// Never contains the recorded keys (ADR-0015).
    public enum RecordingNotice: Hashable, Sendable {
        case cancelled
        case timedOut(seconds: Int)
        case notAKeyCombo
        /// The keys of a Press several keys action changed while one was being recorded: nothing was put anywhere.
        case keysChanged
        /// The same for the steps of a macro.
        case stepsChanged

        public var message: String {
            switch self {
            case .cancelled: return Loc.string("Recording cancelled.", comment: "After recording a trigger was cancelled (Esc, or the Cancel button).")
            case .timedOut(let seconds): return Loc.format("Nothing was recorded in %lld seconds. Try again.", seconds, comment: "Recording a trigger timed out. %lld is the number of seconds (10).")
            case .keysChanged: return Loc.string("The list of keys changed while recording. Record the key again.", comment: "Rules window: a key of a Press several keys action was being recorded while another key was added or removed, so the recorded key was not put anywhere.")
            case .stepsChanged: return Loc.string("The list of steps changed while recording. Record the key again.", comment: "Rules window: a key of a macro step was being recorded while the steps changed, so the recorded key was not put anywhere.")
            case .notAKeyCombo: return Loc.string("That was a gesture. Record a key combo to press.", comment: "Recording the keys of a Press keys action caught a trackpad gesture instead.")
            }
        }
    }

    /// Applies a finished recording to its target. Returns a notice to show, or nil if the draft
    /// changed (or is gone, in which case there is nothing to say).
    @discardableResult
    public mutating func apply(
        _ outcome: TriggerRecordingOutcome,
        to target: RecordingTarget,
        timeout: TimeInterval = TriggerRecording.defaultTimeout
    ) -> RecordingNotice? {
        switch outcome {
        case .cancelled:
            return .cancelled
        case .timedOut:
            return .timedOut(seconds: Int(timeout.rounded()))
        case .recorded(let trigger):
            guard draft(for: target.ruleID) != nil else { return nil }
            switch target {
            case .trigger(let ruleID):
                updateDraft(ruleID) { $0.setTrigger(trigger) }
                return nil
            case .keys(let ruleID, let actionID):
                guard case .keyboardShortcut(let combo) = trigger else { return .notAKeyCombo }
                updateDraft(ruleID) { draft in draft.updateAction(id: actionID) { $0.withKeyCombo(combo) } }
                return nil
            case .macroKey(let ruleID, let actionID, let index, let steps):
                guard case .keyboardShortcut(let combo) = trigger else { return .notAKeyCombo }
                var notice: RecordingNotice?
                updateDraft(ruleID) { draft in
                    guard var macro = draft.actions.first(where: { $0.id == actionID })?.action.macro else { return }
                    guard macro.steps == steps, macro.steps.indices.contains(index),
                          case .key(_, let app) = macro.steps[index] else {
                        notice = .stepsChanged
                        return
                    }
                    macro.steps[index] = .key(combo: combo, app: app)
                    draft.updateAction(id: actionID) { $0.withMacro(macro) }
                }
                return notice
            case .keyInSequence(let ruleID, let actionID, let index, let keys):
                guard case .keyboardShortcut(let combo) = trigger else { return .notAKeyCombo }
                var notice: RecordingNotice?
                updateDraft(ruleID) { draft in
                    guard let action = draft.actions.first(where: { $0.id == actionID })?.action else { return }
                    var combos = action.keyCombos ?? []
                    guard combos == keys else {
                        notice = .keysChanged
                        return
                    }
                    if combos.indices.contains(index) {
                        combos[index] = combo
                    } else if combos.count < VariableRules.maxPressedKeys {
                        combos.append(combo)
                    }
                    draft.updateAction(id: actionID) { $0.withKeyCombos(combos) }
                }
                return notice
            }
        }
    }
}
