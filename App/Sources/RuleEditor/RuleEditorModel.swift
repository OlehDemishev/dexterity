import AppKit
import Combine
import SwiftUI
import DexterityCore

/// The rule editor's view model (#6). Thin: the logic lives in `RuleEditorSession` and `RuleDraft`
/// (DexterityCore). Every change to saved rules is a command sent through `AppModel.run` (ADR-0003).
final class RuleEditorModel: ObservableObject {
    @Published private(set) var session: RuleEditorSession
    @Published var selection: UUID?
    /// What a trigger recording in progress is for. nil when not recording.
    @Published private(set) var recording: RuleEditorSession.RecordingTarget?
    @Published private(set) var recordingStarted = Date()
    /// The last recording's notice (cancelled, timed out, wrong kind), shown next to what it was for.
    @Published private(set) var notice: (target: RuleEditorSession.RecordingTarget, message: String)?

    let apps = InstalledApps()

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var silentCancel = false

    init(app: AppModel) {
        self.app = app
        session = RuleEditorSession(rules: app.rules)
        app.$rules
            .sink { [weak self] rules in
                guard let self else { return }
                self.session.update(rules: rules)
                self.cancelRecordingIfPointless()
            }
            .store(in: &cancellables)
        app.onTriggerRecordingFinished = { [weak self] outcome in
            self?.recordingFinished(outcome)
        }
    }

    // MARK: - Drafts

    func draft(_ id: UUID) -> RuleDraft? {
        session.draft(for: id)
    }

    func state(_ id: UUID) -> RuleEditorSession.DraftState {
        session.state(of: id) ?? .new
    }

    /// A binding to the draft of rule `id`; writes go to the draft only, never to the file.
    func binding(_ id: UUID) -> Binding<RuleDraft> {
        Binding(
            get: { [weak self] in self?.session.draft(for: id) ?? RuleDraft(id: id) },
            set: { [weak self] draft in
                // Never resurrect a draft that was deleted or discarded meanwhile.
                guard let self, self.session.draft(for: id) != nil else { return }
                self.session.setDraft(draft)
            }
        )
    }

    func update(_ id: UUID, _ change: (inout RuleDraft) -> Void) {
        session.updateDraft(id, change)
        cancelRecordingIfPointless()
    }

    func warnings(_ id: UUID) -> [RuleWarning] {
        guard let draft = session.draft(for: id) else { return [] }
        return RuleWarnings.check(draft, against: session.rules)
    }

    func sentence(_ draft: RuleDraft) -> RuleSentence {
        let catalog = apps.catalog
        return RuleSentence(draft) { catalog.displayName(for: $0) }
    }

    // MARK: - Commands

    func newRule() {
        selection = session.newDraft()
    }

    func save(_ id: UUID) {
        guard let rule = session.draft(for: id)?.rule else { return }
        // The engine saves the file and reports the new rules; the session then sees the draft is clean.
        app.run(.upsertRule(rule: rule))
    }

    func discardChanges(_ id: UUID) {
        if recording?.ruleID == id { cancelRecording(silently: true) }
        let wasNew = session.savedRule(id) == nil
        session.discardChanges(id)
        if wasNew && selection == id { selection = nil }
    }

    func delete(_ id: UUID) {
        if recording?.ruleID == id { cancelRecording(silently: true) }
        let rows = session.rows.map(\.id)
        if session.savedRule(id) != nil {
            app.run(.deleteRule(id: id))
        }
        session.discardChanges(id)
        if selection == id, let index = rows.firstIndex(of: id) {
            let remaining = rows.filter { $0 != id }
            selection = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)]
        }
    }

    /// Saves a copy, switched off, and selects it. A copy of an incomplete draft stays an unsaved draft.
    func duplicate(_ id: UUID) {
        guard let copy = session.draft(for: id)?.duplicated() else { return }
        if let rule = copy.rule, case .ok = app.run(.upsertRule(rule: rule)) {
            selection = copy.id
        } else {
            selection = session.newDraft(copy)
        }
    }

    /// The switch in the rule list: a saved rule changes at once, a new one only in its draft.
    func setEnabled(_ id: UUID, _ enabled: Bool) {
        if session.savedRule(id) != nil {
            session.noteEnabledChange(id, enabled: enabled)
            app.run(.setRuleEnabled(id: id, enabled: enabled))
        } else {
            update(id) { $0.enabled = enabled }
        }
    }

    // MARK: - Recording (#5)

    func startRecording(_ target: RuleEditorSession.RecordingTarget) {
        // Finish an earlier recording first, so its outcome is never applied to the new target.
        cancelRecording(silently: true)
        notice = nil
        recording = target
        recordingStarted = Date()
        if case .failed(let message) = app.run(.startTriggerRecording) {
            recording = nil
            notice = (target, message)
        }
    }

    /// Cancels the recording in progress, if any. `silently`: the editor closed or moved on, so there is
    /// nobody to tell.
    func cancelRecording(silently: Bool = false) {
        guard recording != nil else { return }
        silentCancel = silently
        app.run(.cancelTriggerRecording)
        silentCancel = false
    }

    func isRecording(_ target: RuleEditorSession.RecordingTarget) -> Bool {
        recording == target
    }

    func notice(for target: RuleEditorSession.RecordingTarget) -> String? {
        notice?.target == target ? notice?.message : nil
    }

    private func recordingFinished(_ outcome: TriggerRecordingOutcome) {
        guard let target = recording else { return }
        recording = nil
        let result = session.apply(outcome, to: target)
        if silentCancel, outcome == .cancelled { return }
        notice = result.map { (target, $0.message) }
    }

    /// The thing being recorded for is gone (rule deleted, action removed): stop recording.
    private func cancelRecordingIfPointless() {
        guard let target = recording else { return }
        guard let draft = session.draft(for: target.ruleID) else { return cancelRecording(silently: true) }
        if case .keys(_, let actionID) = target, !draft.actions.contains(where: { $0.id == actionID }) {
            cancelRecording(silently: true)
        }
    }
}
