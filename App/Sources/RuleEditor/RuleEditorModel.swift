import AppKit
import Combine
import SwiftUI
import DexterityCore

/// The rule editor's view model (#6). Thin: the logic lives in `RuleEditorSession` and `RuleDraft`
/// (DexterityCore). Every change to saved rules is a command sent through `AppModel.run` (ADR-0003).
final class RuleEditorModel: ObservableObject {
    @Published private(set) var session: RuleEditorSession {
        // Any change of a draft, also one that came from outside: a recording of a key in a list that is not the list now ends.
        didSet {
            endStaleRecording()
            endStaleMacroRecording()
        }
    }
    /// The selected rule. Selecting one clears the other selections: one thing is selected at a time.
    @Published var selection: UUID? {
        didSet {
            // Another rule chosen, or none: a recording of a macro and its review end (ADR-0061).
            if selection != oldValue { endMacroRecording(unlessFor: selection) }
            if selection != nil {
                unreadableSelection = nil
                if waitingListSelected { waitingListSelected = false }
            }
        }
    }
    /// The list of rules that wait for approval is shown (ADR-0034).
    @Published var waitingListSelected = false {
        didSet {
            if waitingListSelected {
                selection = nil
                unreadableSelection = nil
            }
        }
    }
    /// Rules that wait for approval, in file order, with the fingerprints the window shows.
    @Published private(set) var waitingRules: [WaitingRule] = []
    /// Rules in the file that could not be read (#26), in file order. Listed below the others, read-only.
    @Published private(set) var unreadableRules: [UnreadableRule] = []
    /// The selected rule that could not be read. Follows the rule when the list changes, or clears
    /// (`UnreadableRuleDisplay.follow`); never jumps to another rule.
    @Published var unreadableSelection: UnreadableRuleID? {
        didSet {
            if unreadableSelection != nil {
                selection = nil
                if waitingListSelected { waitingListSelected = false }
            }
        }
    }
    /// What a trigger recording in progress is for. nil when not recording.
    @Published private(set) var recording: RuleEditorSession.RecordingTarget?
    @Published private(set) var recordingStarted = Date()
    /// The last recording's notice (cancelled, timed out, wrong kind), shown next to what it was for.
    @Published private(set) var notice: (target: RuleEditorSession.RecordingTarget, message: String)?
    /// "Pauses" of a macro, by action: what was chosen and what the steps were before (MacroEditing). Published: a choice that
    /// changes no step still shows in the picker.
    @Published var macroPauseBases: [UUID: MacroPauseBase] = [:]
    /// The macro being recorded for this editor, and what was recorded and waits for the user (MacroRecordingModel).
    @Published var macroRecording: MacroRecordingTarget?
    @Published var macroReview: MacroReview?
    /// Counts every discard, so that a start still on its way is dropped with it.
    var macroDiscards = 0
    /// Why a recording did not start, beside its button.
    @Published var macroRecordingRefusal: (actionID: UUID, message: String)?
    /// A command that failed (save, delete, switch, duplicate), shown at the top of the Rules window.
    @Published var failure: String?
    /// The macOS trackpad gestures that are on (#7). Read when the Rules window opens or becomes active,
    /// because that is when the user may come back from Trackpad settings. Never polled.
    @Published private(set) var systemGestures: [SystemGestureUse] = []
    /// The keyboard layouts switched on (#110), for the action's picker and the rule sentence. Read with the system gestures.
    @Published private(set) var layouts: [KeyboardLayoutInfo] = []
    /// The names of the saved window layouts, for the action that puts one back.
    @Published private(set) var windowLayoutNames: [String] = []
    /// The Rules window is in front and the app is active. See `windowActivityChanged`.
    private var windowActive = true

    let apps = InstalledApps()
    /// The Rules window's NSWindow (#31): opening it rescans apps, closing it stops a recording.
    private let windowTracker = SceneWindowTracker()
    /// The JSON shown for each unreadable rule, built once per list.
    private var jsonCache: [UnreadableRuleID: UnreadableRuleDisplay.JSONText] = [:]

    unowned let app: AppModel
    /// The section of the main window this editor's views are in. Only the one of Rules makes shapes.
    private let home: MainSection
    private var cancellables: Set<AnyCancellable> = []
    /// Set only while this model's own cancel is being sent: the recording it ends and whether nobody is to be told. The engine
    /// reports a cancel (or the outcome it was holding) synchronously, inside the command; that report belongs to this target.
    /// `discarding`: whatever the engine was holding is not put anywhere.
    private var cancelling: (target: RuleEditorSession.RecordingTarget, silently: Bool, discarding: Bool)?

    init(app: AppModel, home: MainSection = .rules) {
        self.app = app
        self.home = home
        session = RuleEditorSession(rules: app.rules)
        app.$rules
            .sink { [weak self] rules in
                guard let self else { return }
                let watched = self.recording
                let actions = watched.flatMap { self.actions(of: $0.ruleID) }
                self.session.update(rules: rules)
                self.endRecording(watched, ifActionsAreNot: actions)
                self.cancelRecordingIfPointless()
                self.apps.resolve(AppCatalog.bundleIDs(in: rules))
            }
            .store(in: &cancellables)
        app.$unreadableRules
            .sink { [weak self] rules in self?.unreadableRulesChanged(rules) }
            .store(in: &cancellables)
        app.$waitingRules
            .sink { [weak self] rules in self?.waitingRules = rules }
            .store(in: &cancellables)
        // The shapes in the pickers follow the known shapes (a save, a delete, an edit of the file outside).
        app.$shapes
            .sink { [weak self] _ in
                self?.searchTexts = [:]
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        // The counts of shapes that cannot be read and of those not used follow the file too.
        app.$shapesUnreadable
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        app.$shapesUnused
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        windowTracker.onOpen = { [weak self] in self?.windowOpened() }
        // The editor no longer needs the recording: stop it so the trackpad and keys work as usual.
        // Drafts stay: they live as long as the app.
        windowTracker.onClose = { [weak self] in self?.endRecordings() }
        apps.objectWillChange
            .sink { [weak self] in self?.searchTexts = [:] }
            .store(in: &cancellables)
    }

    /// Every recording only the Rules screen may run: trigger, macro, shape. The window closing and leaving the section end them
    /// (ADR-0064 point 6).
    func endRecordings() {
        cancelRecording(silently: true)
        discardMacroRecording()
        // A drawing recorded for a new shape ends too (ADR-0046); nothing if none is.
        if home == .rules { app.run(.cancelShapeRecording) }
    }

    // MARK: - The list (#180)

    /// What the search field of the list holds, and the chip that is chosen.
    @Published var search = ""
    @Published var filter = RuleFilter.all
    /// What is searched for each rule, built once per draft: typing makes no new copies.
    private var searchTexts: [UUID: (draft: RuleDraft, isNew: Bool, parts: [String])] = [:]

    /// The rows the search and the chip leave. The waiting list and unreadable rules are never filtered.
    func visibleRows(_ rows: [RuleEditorSession.Row]) -> [RuleEditorSession.Row] {
        let words = RuleSearch.words(search)
        guard filter != .all || !words.isEmpty else { return rows }
        // Rules that are gone are not kept here.
        if searchTexts.count > rows.count {
            let present = Set(rows.map(\.id))
            searchTexts = searchTexts.filter { present.contains($0.key) }
        }
        return rows.filter { row in
            filter.shows(row.draft.trigger) && (words.isEmpty || RuleSearch.matches(words, in: searchParts(row)))
        }
    }

    private func searchParts(_ row: RuleEditorSession.Row) -> [String] {
        let isNew = row.state == .new
        if let cached = searchTexts[row.id], cached.isNew == isNew, cached.draft == row.draft { return cached.parts }
        let parts = [row.draft.displayName(isNew: isNew), sentence(row.draft).text]
        searchTexts[row.id] = (row.draft, isNew, parts)
        return parts
    }

    /// Shows every rule again. A rule just made must be seen.
    func clearFilter() {
        if !search.isEmpty { search = "" }
        if filter != .all { filter = .all }
    }

    // MARK: - Own shapes (ADR-0046)

    /// Every shape Dexterity knows, the ready-made and the user's own.
    var shapes: ShapeLibrary { app.shapes }
    /// Shapes in shapes.json that cannot be read (kept as they are), and shapes kept but not used (over 24).
    var unreadableShapes: Int { app.shapesUnreadable }
    var unusedShapes: Int { app.shapesUnused }

    func makeShapeEditor(editing shape: OwnShape?) -> OwnShapeEditorModel {
        OwnShapeEditorModel(app: app, editing: shape)
    }

    /// The names of the rules that use this shape, for the confirmation before it is deleted.
    func rulesUsing(shape id: String) -> [String] {
        session.rules.filter { $0.trigger.shapeAndWay?.shape == id }.map(\.name)
    }

    func deleteShape(_ id: String) {
        if case .failed(let text) = app.run(.deleteShape(id: id)) {
            app.message = nil
            failure = text
        }
    }

    // MARK: - Window (#31)

    /// The Rules window's NSWindow, once it has one.
    func attachWindow(_ window: NSWindow) {
        windowTracker.attach(window)
    }

    /// The window this editor is shown in.
    var window: NSWindow? { windowTracker.window }

    /// This editor's views are on screen, or about to be: the two editors share one window.
    private var isOnScreen: Bool {
        guard app.mainWindow.section == home else { return false }
        return home != .keyboard || app.keyboardSection.page == .keys
    }

    /// Its section, or page, came on screen while the window was open.
    func screenShown() {
        if windowTracker.isOpen { windowOpened() }
    }

    /// Every time the window opens, however it was opened, with this editor's views on screen.
    private func windowOpened() {
        guard isOnScreen else { return }
        // Apps installed meanwhile show up.
        apps.scan(extraBundleIDs: AppCatalog.bundleIDs(in: session.rules))
        // Trackpad settings may have changed since the window was last open (#7).
        refreshSystemGestures()
        refreshLayouts()
        if case .windowLayouts(let list) = app.engine.execute(.getWindowLayouts, from: .ui) { windowLayoutNames = list.map(\.name) }
    }

    /// Reads the switched-on layouts again through the engine (`listKeyboardLayouts`): the user may have added one.
    func refreshLayouts() {
        if case .keyboardLayouts(let list) = app.engine.execute(.listKeyboardLayouts, from: .ui), list != layouts {
            layouts = list
            searchTexts = [:]
        }
    }

    // MARK: - Rules that could not be read (#26)

    private func unreadableRulesChanged(_ rules: [UnreadableRule]) {
        jsonCache = [:]
        let selected = UnreadableRuleDisplay.follow(unreadableSelection, in: rules)
        unreadableRules = rules
        if selected != unreadableSelection { unreadableSelection = selected }
    }

    func unreadableRule(_ id: UnreadableRuleID) -> UnreadableRule? {
        unreadableRules.first { $0.id == id }
    }

    /// The JSON to show, cut if huge. nil if the file's JSON could not be kept.
    func json(_ rule: UnreadableRule) -> UnreadableRuleDisplay.JSONText? {
        if let cached = jsonCache[rule.id] { return cached }
        let text = UnreadableRuleDisplay.json(rule)
        jsonCache[rule.id] = text
        return text
    }

    /// Selects the first rule that could not be read (the menu's "Show…").
    func selectFirstUnreadable() {
        if let first = unreadableRules.first { unreadableSelection = first.id }
    }

    /// Removes the rule from the rules file (`deleteUnreadableRule`). If the file changed since the list
    /// was read, nothing is deleted and the window says so; the list is then up to date.
    func deleteUnreadable(_ id: UnreadableRuleID) {
        let index = unreadableRules.firstIndex { $0.id == id }
        let wasSelected = unreadableSelection == id
        guard report(app.run(.deleteUnreadableRule(id: id)), doing: .deleteRule) else { return }
        // Select the next one in its place, if any, as deleting a rule does.
        if wasSelected, let index, !unreadableRules.isEmpty {
            unreadableSelection = unreadableRules[min(index, unreadableRules.count - 1)].id
        }
    }

    // MARK: - Rules that wait for approval (ADR-0034)

    func isWaiting(_ id: UUID) -> Bool {
        waitingEntry(id) != nil
    }

    /// The waiting rule with this id (ids are unique once read, `Rule.withUniqueIDs`).
    func waitingEntry(_ id: UUID) -> WaitingRule? {
        waitingRules.first { $0.rule.id == id }
    }

    /// Shows the list of waiting rules (the menu's "Review…", the banner of a waiting rule).
    func selectWaitingList() {
        waitingListSelected = true
    }

    /// Approves exactly the rules shown, by the fingerprints shown. A rule that changed since then keeps
    /// waiting, and the window says so.
    func approve(_ shown: [WaitingRule]) {
        report(app.run(.approveRules(fingerprints: shown.map(\.fingerprint))), doing: .approve)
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
                // Removing a "Press keys" action must not leave its recording running.
                self.cancelRecordingIfPointless()
            }
        )
    }

    func update(_ id: UUID, _ change: (inout RuleDraft) -> Void) {
        session.updateDraft(id, change)
        cancelRecordingIfPointless()
    }

    func warnings(_ id: UUID) -> [RuleWarning] {
        guard let draft = session.draft(for: id) else { return [] }
        return RuleWarnings.check(draft, against: session.rules, systemGestures: systemGestures,
                                  forceClick: app.status.forceClick,
                                  clicksWithoutTheButton: app.status.clicksWithoutTheButton ?? [],
                                  shapes: app.shapes, keyHolders: app.keyPresses.keyHolders)
    }

    /// The system gestures that also fire on this draft's trigger; empty for a switched-off rule.
    func systemGestureConflicts(_ draft: RuleDraft) -> [SystemGesture] {
        guard draft.enabled, let trigger = draft.trigger else { return [] }
        return SystemGestureMap.gestures(using: trigger, in: systemGestures)
    }

    /// Reads the trackpad preferences again through the engine (`listSystemGestures`).
    func refreshSystemGestures() {
        if case .systemGestures(let uses) = app.run(.listSystemGestures), uses != systemGestures {
            systemGestures = uses
        }
    }

    /// Opens System Settings. We never change the settings ourselves.
    func openSystemSettings(_ pane: SystemSettingsPane) {
        guard let url = URL(string: pane.urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    /// The variable names the editor offers for a condition or an action of this draft: every name the saved rules use, and the ones
    /// this draft already uses itself (#108).
    func variableNames(for ruleID: UUID) -> [String] {
        var names = Set(VariableNames.offered(in: session.rules))
        if let draft = session.draft(for: ruleID) {
            for item in draft.conditions where !item.condition.variable.isEmpty { names.insert(item.condition.variable) }
            for item in draft.actions {
                if let name = item.action.variableName, !name.isEmpty { names.insert(name) }
            }
        }
        return names.sorted()
    }

    func sentence(_ draft: RuleDraft) -> RuleSentence {
        let catalog = apps.catalog
        return RuleSentence(draft, shapes: app.shapes, layouts: layouts) { catalog.displayName(for: $0) }
    }

    // MARK: - Commands

    func newRule() {
        clearFilter()
        selection = session.newDraft()
    }

    /// A draft that is not selected anywhere (the Keyboard section's action of a key).
    func newDraft(_ draft: RuleDraft) -> UUID {
        session.newDraft(draft)
    }

    /// Dexterity's ready-made rules that are not in the rules file (#56, ADR-0040): the middle click rules for
    /// users whose file was written before them. The file is never changed behind their back; the user adds
    /// one here.
    var readyMadeRules: [Rule] {
        RuleFile.readyMadeRules(missingFrom: session.rules)
    }

    /// Saves a ready-made rule as it comes (off, like on a first start) and selects it: the user turns it on.
    /// Saved from the Rules window, so it is the user's own and needs no approval (ADR-0034).
    func addReadyMade(_ rule: Rule) {
        if report(app.run(.upsertRule(rule: rule, basedOn: nil)), doing: .save) {
            clearFilter()
            selection = rule.id
        }
    }

    /// Whether the editor says that links of other apps may run this rule: as long as the draft, the rule it was made from
    /// or the saved rule allows it, so a switch turned off can be turned on again until the rule is saved (#153).
    func showsOutsideRun(_ id: UUID) -> Bool {
        session.draft(for: id)?.allowExternalRun == true || session.madeFrom(id)?.allowExternalRun == true
            || session.savedRule(id)?.allowExternalRun == true
    }

    func displayName(_ id: UUID) -> String {
        session.draft(for: id)?.displayName(isNew: state(id) == .new) ?? ""
    }

    func save(_ id: UUID) {
        // What is being recorded would land after the save, unsaved: stop it first.
        if recording?.ruleID == id { cancelRecording(silently: true) }
        // A waiting rule is read-only (ADR-0034): it is approved or deleted in the waiting list.
        guard !isWaiting(id), let rule = session.draft(for: id)?.rule else { return }
        // The engine saves the file and reports the new rules; the session then sees the draft is clean.
        // On failure nothing was saved: the draft keeps its changes. `basedOn` lets the engine approve only
        // what was made from a rule allowed to run that is still in the file.
        let basedOn = session.madeFrom(id)?.fingerprint.value
        let actions = actionIDs(of: id)
        if report(app.run(.upsertRule(rule: rule, basedOn: basedOn)), doing: .save) { forgetMacroPauses(of: actions) }
    }

    private func actionIDs(of rule: UUID) -> [UUID] { session.draft(for: rule)?.actions.map(\.id) ?? [] }

    func discardChanges(_ id: UUID) {
        if recording?.ruleID == id { cancelRecording(silently: true) }
        let wasNew = session.savedRule(id) == nil
        forgetMacroPauses(of: actionIDs(of: id))
        session.discardChanges(id)
        if wasNew && selection == id { selection = nil }
    }

    func delete(_ id: UUID) {
        if recording?.ruleID == id { cancelRecording(silently: true) }
        // The next selection comes from what the list shows, if this rule is in it.
        let all = session.rows
        let shown = visibleRows(all)
        let rows = (shown.contains { $0.id == id } ? shown : all).map(\.id)
        if session.savedRule(id) != nil {
            // A failed delete keeps the rule and its unsaved edits.
            guard report(app.run(.deleteRule(id: id)), doing: .deleteRule) else { return }
        }
        forgetMacroPauses(of: actionIDs(of: id))
        session.discardChanges(id)
        if selection == id, let index = rows.firstIndex(of: id) {
            let remaining = rows.filter { $0 != id }
            selection = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)]
        }
    }

    /// Saves a copy, switched off, and selects it. A copy of an incomplete draft stays an unsaved draft.
    func duplicate(_ id: UUID) {
        // A waiting rule cannot be copied: a copy would be a way around its approval (ADR-0034).
        guard !isWaiting(id), let copy = session.draft(for: id)?.duplicated() else { return }
        let source = session.madeFrom(id)
        if let rule = copy.rule {
            if report(app.run(.upsertRule(rule: rule, basedOn: source?.fingerprint.value)), doing: .duplicate) {
                clearFilter()
                selection = copy.id
            }
        } else {
            clearFilter()
            selection = session.newDraft(copy, madeFrom: source)
        }
    }

    /// The switch in the rule list: a saved rule changes at once, a new one only in its draft.
    func setEnabled(_ id: UUID, _ enabled: Bool) {
        if session.savedRule(id) != nil {
            // Noted before the command: its reload must not look like an outside change. Undone on failure.
            session.noteEnabledChange(id, enabled: enabled)
            if !report(app.run(.setRuleEnabled(id: id, enabled: enabled)),
                       doing: enabled ? .turnOn : .turnOff) {
                session.noteEnabledChange(id, enabled: !enabled)
            }
        } else {
            update(id) { $0.enabled = enabled }
        }
    }

    /// What a command shown in the Rules window was for, to say what failed in a whole sentence (#41).
    enum Doing {
        case save, duplicate, deleteRule, turnOn, turnOff, approve

        /// "Could not save the rule: <why>". `reason` is already translated (it comes from the engine).
        func failure(_ reason: String) -> String {
            switch self {
            case .save: return String(localized: "Could not save the rule: \(reason)", comment: "Error in the Rules window. The value is the reason, a sentence.")
            case .duplicate: return String(localized: "Could not duplicate the rule: \(reason)", comment: "Error in the Rules window. The value is the reason, a sentence.")
            case .deleteRule: return String(localized: "Could not delete the rule: \(reason)", comment: "Error in the Rules window. The value is the reason, a sentence.")
            case .turnOn: return String(localized: "Could not turn the rule on: \(reason)", comment: "Error in the Rules window. The value is the reason, a sentence.")
            case .turnOff: return String(localized: "Could not turn the rule off: \(reason)", comment: "Error in the Rules window. The value is the reason, a sentence.")
            case .approve: return String(localized: "Could not approve: \(reason)", comment: "Error in the Rules window after Approve. The value is the reason, a sentence.")
            }
        }
    }

    /// True if the command succeeded; otherwise shows why in the Rules window.
    @discardableResult
    private func report(_ result: CommandResult, doing what: Doing) -> Bool {
        switch result {
        case .ok:
            failure = nil
            return true
        case .failed(let message), .denied(let message):
            failure = what.failure(message)
        case .needsConfirmation(let summary):
            // Never from the Rules window (`ui` is allowed everything); the summary is English by design.
            failure = what.failure(summary)
        default:
            failure = what.failure(String(localized: "Dexterity gave an unexpected answer.", comment: "Reason in an error of the Rules window, when the engine answered something it should not."))
        }
        return false
    }

    // MARK: - Recording (#5)

    func startRecording(_ target: RuleEditorSession.RecordingTarget) {
        // Finish an earlier recording first, so its outcome is never applied to the new target.
        cancelRecording(silently: true)
        // One recording at a time: another window's ends first, and the outcome comes here.
        if let other = app.recorder, other !== self { other.cancelRecording(silently: true) }
        app.recorder = self
        app.onTriggerRecordingFinished = { [weak self] outcome in
            self?.recordingFinished(outcome)
        }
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
    func cancelRecording(silently: Bool = false, discarding: Bool = false) {
        // `recording` is cleared BEFORE the command goes out: the command refreshes the rules, the `$rules` sink asks whether the
        // recording is pointless and would cancel it again, without end (#134). With nothing recording, nothing reacts. A cancel
        // that comes while another is being sent has nothing to end.
        guard let target = recording, cancelling == nil else { return }
        recording = nil
        cancelling = (target, silently, discarding)
        app.run(.cancelTriggerRecording)
        cancelling = nil
    }

    /// The Rules window became key or stopped being key (app inactive, window minimized, another
    /// window in front). A recording is cancelled if this lasts: it must not take a key meant for
    /// another app. Not at once: a recorded swipe may itself open Mission Control or switch Spaces, and
    /// the recording must get that gesture first.
    func windowActivityChanged(active: Bool) {
        windowActive = active
        // Back from Trackpad settings, perhaps: read the gestures again.
        if active, isOnScreen {
            refreshSystemGestures()
            refreshLayouts()
        }
        guard !active, recording != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.windowActive, self.recording != nil else { return }
            self.cancelRecording()
        }
    }

    func isRecording(_ target: RuleEditorSession.RecordingTarget) -> Bool {
        recording == target
    }

    func notice(for target: RuleEditorSession.RecordingTarget) -> String? {
        guard let notice, notice.target.isForSameAction(as: target) else { return nil }
        return notice.message
    }

    /// A key of a Press several keys action was being recorded for a list that changed (an edit, a reload, a revert): end the recording and
    /// say so, under the action.
    private func endStaleRecording() {
        // Entering again is safe: `cancelRecording` clears `recording` before its command goes out, and the command's refresh of the
        // rules (which sets `session`) finds nothing recording (#134).
        guard let target = recording, target.isStale(in: session.draft(for: target.ruleID)) else { return }
        // The action or the rule is gone: there is no place for a notice, and one put back later must not show it.
        guard session.draft(for: target.ruleID)?.actions.contains(where: { $0.id == target.actionID }) == true else {
            return cancelRecording(silently: true, discarding: true)
        }
        if case .macroKey = target {
            end(target, saying: .stepsChanged)
        } else {
            end(target, saying: .keysChanged)
        }
    }

    private func actions(of ruleID: UUID) -> [Action]? {
        session.draft(for: ruleID)?.actions.map(\.action)
    }

    /// The saved rules changed, and with them the actions of the draft a key is being recorded for. Actions are told apart by
    /// position, so the one at the recorded place may be another now (#136): end the recording, put nothing in.
    private func endRecording(_ target: RuleEditorSession.RecordingTarget?, ifActionsAreNot before: [Action]?) {
        guard let target, recording == target, target.actionID != nil,
              let now = actions(of: target.ruleID), now != before else { return }
        guard session.draft(for: target.ruleID)?.actions.contains(where: { $0.id == target.actionID }) == true else {
            // The action itself is gone: there is no place for a notice, and one added there later must not show it.
            return cancelRecording(silently: true, discarding: true)
        }
        if case .keyInSequence = target {
            end(target, saying: .keysChanged)
        } else if case .macroKey = target {
            end(target, saying: .stepsChanged)
        } else {
            end(target, saying: .cancelled)
        }
    }

    private func end(_ target: RuleEditorSession.RecordingTarget, saying message: RuleEditorSession.RecordingNotice) {
        cancelRecording(silently: true, discarding: true)
        notice = (target, message.message)
    }

    private func recordingFinished(_ outcome: TriggerRecordingOutcome) {
        // The report of our own cancel (or of the outcome the engine was holding when it came): it is for the recording that was
        // cancelled, never for whatever is recorded now.
        if let (target, silently, discarding) = cancelling {
            if discarding { return }
            let result = session.apply(outcome, to: target)
            if silently, outcome == .cancelled { return }
            notice = result.map { (target, $0.message) }
            return
        }
        // Any other report ends the recording in progress; one that comes with nothing recording (late) lands nowhere.
        guard let target = recording else { return }
        recording = nil
        let result = session.apply(outcome, to: target)
        notice = result.map { (target, $0.message) }
    }

    /// The thing being recorded for is gone (rule deleted, action removed): stop recording.
    private func cancelRecordingIfPointless() {
        guard let target = recording else { return }
        guard let draft = session.draft(for: target.ruleID) else { return cancelRecording(silently: true) }
        if let actionID = target.actionID, !draft.actions.contains(where: { $0.id == actionID }) {
            cancelRecording(silently: true)
        }
    }
}
