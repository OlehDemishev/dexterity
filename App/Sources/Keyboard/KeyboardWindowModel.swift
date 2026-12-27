import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import DexterityCore

/// What the Keyboard window remembers of how it looks: the size and the shape of the drawing. Not configuration.
protocol KeyboardViewPreferences: AnyObject {
    var fullSize: Bool { get set }
    var form: KeyboardForm { get set }
}

final class DefaultsKeyboardPreferences: KeyboardViewPreferences {
    private static let fullSizeKey = "keyboardWindowFullSize"
    private static let formKey = "keyboardWindowForm"

    var fullSize: Bool {
        get { UserDefaults.standard.bool(forKey: Self.fullSizeKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.fullSizeKey) }
    }

    /// Until the user chooses: the shape of the keyboard this Mac says it has.
    var form: KeyboardForm {
        get {
            if let text = UserDefaults.standard.string(forKey: Self.formKey), let form = KeyboardForm(rawValue: text) { return form }
            return KBGetLayoutType(Int16(LMGetKbdType())) == PhysicalKeyboardLayoutType(kKeyboardISO) ? .iso : .ansi
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.formKey) }
    }
}

/// A sentence under a key's choices. Only the ones that apply are shown; at most one of the warnings with a coloured sign.
enum KeyNote: Hashable {
    /// Warnings, the most important first.
    case capsDoesNothing, typingKey, oneLayout
    /// Quiet lines.
    case typingKeyChosen, functionKeys, losesOwnFunction, passwordFields, capsIdle
    case unreachableRules(Int)

    var isWarning: Bool {
        switch self {
        case .capsDoesNothing, .typingKey, .oneLayout: return true
        case .typingKeyChosen, .functionKeys, .losesOwnFunction, .passwordFields, .capsIdle, .unreachableRules: return false
        }
    }
}

/// The state of the Keyboard window (#149, ADR-0058). It reads the engine's lists, shows each key's role (`KeyRoles`), and writes
/// with the commands that exist, and only on a click of the user: the three plain roles at once, an action with its Save button.
/// Nothing is stored here but what is not written yet, and that stays, per key, as long as the app runs.
final class KeyboardWindowModel: ObservableObject {
    /// What a key is now: its reading and, for a language or an action, its rule.
    struct KeyState: Equatable {
        var reading: KeyReading
        var rule: Rule?

        /// A rename says nothing about what the key does: the names are not compared.
        static func == (a: KeyState, b: KeyState) -> Bool { a.unnamed.reading == b.unnamed.reading && a.unnamed.rule == b.unnamed.rule }

        private var unnamed: (reading: KeyReading, rule: Rule?) {
            func blank(_ rule: Rule) -> Rule {
                var rule = rule
                rule.name = ""
                return rule
            }
            var reading = reading
            if case .role(.action(let rule)) = reading { reading = .role(.action(blank(rule))) }
            return (reading, rule.map(blank))
        }
    }

    /// The actions of a key being put together or changed, not written until Save.
    struct ActionDraft: Equatable {
        /// The rule draft in `editor` that holds them.
        var id: UUID
        /// The key as it was when the draft was made: a key that reads differently is never saved over.
        var began: KeyState
        var original: [Action]
    }

    enum Choice: Hashable { case asUsual, language, otherKey, action }

    /// A change that waits for the user's yes.
    enum Confirmation: Equatable {
        /// It removes a rule the user would miss.
        case removeRule(usage: UInt32, choice: KeyRoleChoice, rule: Rule, shown: KeyState)
        /// It drops actions that were not saved, and, if `removes` is there, that rule with them: one question for both, since
        /// a second dialog cannot open while the first one closes.
        case discardDraft(usage: UInt32, choice: Choice, removes: Rule?, shown: KeyState)
    }

    @Published private(set) var sources = KeyRoleSources()
    @Published var selection: UInt32? {
        didSet {
            guard selection != oldValue else { return }
            editor.cancelRecording(silently: true)
            editor.discardMacroRecording()
            // A draft with nothing to lose goes; one with something in it stays with its key.
            if let oldValue, !isUnsaved(oldValue) { dropDraft(oldValue) }
            pickingTarget = false
            error = nil
            ensureDraft()
        }
    }
    @Published private(set) var drafts: [UInt32: ActionDraft] = [:]
    /// "Works as another key" is on and no key is picked yet.
    @Published private(set) var pickingTarget = false
    @Published var confirmation: Confirmation?
    @Published var error: String?
    @Published private(set) var layoutCount = 0
    @Published private(set) var functionKeysStandard = false
    @Published private(set) var moduleRunning = true
    @Published var fullSize: Bool { didSet { preferences.fullSize = fullSize } }
    @Published var form: KeyboardForm { didSet { preferences.form = form } }
    /// The Key Remaps sheet (one keyboard only) is open.
    @Published var showingRemaps = false

    /// The rule editor of this window: the drafts of actions and the recording of keys. Its drafts are its own, so nothing
    /// unsaved in the Rules window is touched.
    let editor: RuleEditorModel

    private unowned let app: AppModel
    private let preferences: KeyboardViewPreferences
    private var subscriptions: Set<AnyCancellable> = []
    private let tracker = SceneWindowTracker()
    /// True while this model writes: the reports that come back are its own and are read afterwards.
    private var writing = false

    init(app: AppModel, preferences: KeyboardViewPreferences) {
        self.app = app
        self.preferences = preferences
        fullSize = preferences.fullSize
        form = preferences.form
        editor = RuleEditorModel(app: app, recordsShapes: false)
        tracker.onOpen = { [weak self] in self?.open() }
        tracker.onClose = { [weak self] in self?.close() }
    }

    func attachWindow(_ window: NSWindow) {
        editor.attachWindow(window)
        tracker.attach(window)
    }

    var board: KeyboardBoard { KeyboardBoard.make(form: form, fullSize: fullSize) }

    // MARK: - Reading

    func open() {
        subscriptions = []
        error = nil
        // The engine holds the new state by the time the app's copies are published.
        app.$status.dropFirst().sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        app.$rules.removeDuplicates().dropFirst().sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        // A draft changed: only the view follows. Nothing is ever written without a click.
        editor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        refresh()
    }

    /// Drafts with something in them stay: they are there when the window opens again.
    func close() {
        subscriptions = []
        confirmation = nil
        showingRemaps = false
        editor.cancelRecording(silently: true)
        editor.discardMacroRecording()
    }

    /// Reads the lists as they are now. Through the engine, not `run`: that would publish them again and ask from inside.
    func refresh() {
        guard !writing else { return }
        let before = selection.map(state)
        let engine = app.engine
        var fresh = KeyRoleSources()
        if case .rules(let rules) = engine.execute(.listRules, from: .ui) { fresh.rules = rules }
        if case .waitingRules(let list) = engine.execute(.listWaitingRules, from: .ui) { fresh.waiting = Set(list.map(\.rule.id)) }
        if case .unreadableRules(let list) = engine.execute(.listUnreadableRules, from: .ui) { fresh.unreadable = list }
        var running = moduleRunning
        if case .keyRemaps(let state) = engine.execute(.listKeyRemaps, from: .ui) {
            fresh.remaps = state.remaps
            running = state.moduleRunning
        }
        if case .hyperSuper(let state) = engine.execute(.getHyperSuper, from: .ui) { fresh.hyperSuper = state.settings }
        if case .keyPresses(let state) = engine.execute(.getKeyPresses, from: .ui) { fresh.keyPresses = state.settings }
        if case .layers(let state) = engine.execute(.getLayers, from: .ui) { fresh.layers = state.settings }
        if fresh != sources { sources = fresh }
        // The key changed elsewhere: it is shown as it is now, not as the middle of a choice.
        if pickingTarget, selection.map(state) != before { pickingTarget = false }
        if running != moduleRunning { moduleRunning = running }
        if case .keyboardLayouts(let list) = engine.execute(.listKeyboardLayouts, from: .ui), list.count != layoutCount {
            layoutCount = list.count
        }
        if case .functionKeys(let standard) = engine.execute(.getFunctionKeys, from: .ui), standard != functionKeysStandard {
            functionKeysStandard = standard
        }
        // A draft with nothing of the user's in it follows the key.
        for (usage, draft) in drafts where !isUnsaved(usage) && draft.began != state(usage) { dropDraft(usage) }
        ensureDraft()
    }

    func reading(_ usage: UInt32) -> KeyReading { KeyRoles.reading(of: usage, in: sources) }

    private func state(_ usage: UInt32) -> KeyState {
        KeyState(reading: reading(usage), rule: KeyRoles.rule(of: usage, in: sources))
    }

    /// Caps Lock is on F19 with nothing to run: said as it is.
    func doesNothing(_ usage: UInt32) -> Bool {
        // While the keyboard module does not run, Caps Lock is as usual whatever is saved.
        usage == HIDKeyRemap.capsLock && moduleRunning && KeyRoles.capsLockDoesNothing(in: sources)
    }

    func roleText(_ usage: UInt32) -> String {
        doesNothing(usage)
            ? String(localized: "Runs nothing now", comment: "Keyboard window: the role of Caps Lock when it is changed but nothing runs on it.")
            : keyRoleText(reading(usage))
    }

    /// The keys under the drawing: the ones that are not as usual, then those with only unsaved actions.
    var listedKeys: [UInt32] {
        var usages = KeyRoles.changedKeys(in: sources).map(\.usage)
        usages += unsavedKeys.filter { !usages.contains($0) }
        return usages
    }

    var unsavedKeys: [UInt32] { drafts.keys.filter { isUnsaved($0) }.sorted() }

    /// The radio button that is on for the selected key.
    var choice: Choice? {
        guard let usage = selection, case .role(let role) = reading(usage) else { return nil }
        if pickingTarget { return .otherKey }
        if drafts[usage] != nil { return .action }
        guard !doesNothing(usage) else { return nil }
        switch role {
        case .asUsual: return .asUsual
        case .language: return .language
        case .otherKey: return .otherKey
        case .action: return .action
        }
    }

    private func isActionRole(_ usage: UInt32) -> Bool {
        if case .role(.action) = reading(usage) { return true }
        return false
    }

    /// The key the selected one works as, if it does.
    var target: UInt32? {
        guard !pickingTarget, let usage = selection, case .role(.otherKey(let to)) = reading(usage), !doesNothing(usage) else { return nil }
        return to
    }

    /// The draft whose actions are edited in the panel.
    var actionDraft: UUID? { selection.flatMap { drafts[$0]?.id } }

    /// Why a role cannot be chosen for the selected key, or nil. Such a role is not offered.
    func refusal(_ choice: Choice) -> String? {
        guard let usage = selection else { return nil }
        func failure(_ role: KeyRoleChoice) -> KeyPlanError? {
            if case .failure(let error) = KeyRoles.plan(for: usage, to: role, in: sources) { return error }
            return nil
        }
        switch choice {
        case .asUsual: return failure(.asUsual)?.message
        case .language: return failure(.language)?.message
        case .action: return failure(.action([.hideFrontApp]))?.message
        case .otherKey:
            var last: KeyPlanError?
            for to in KeyRemapCatalog.keys where to != usage {
                guard let error = failure(.otherKey(to)) else { return nil }
                last = error
            }
            return last?.message
        }
    }

    // MARK: - Notes

    /// Letters, digits, Return, Escape, Delete, Space: without them nothing can be typed.
    private static func isTypingKey(_ usage: UInt32) -> Bool {
        (0x04...0x2A).contains(usage) || usage == 0x2C
    }

    var notes: [KeyNote] {
        guard let usage = selection else { return [] }
        var notes: [KeyNote] = []
        let choice = choice
        let runsRule = choice == .language || choice == .action
        let replaced = runsRule || choice == .otherKey
        if doesNothing(usage) { notes.append(.capsDoesNothing) }
        // A warning only for what is saved; for a choice still being made, what it will do.
        if replaced, Self.isTypingKey(usage) { notes.append(reading(usage).isAsUsual ? .typingKeyChosen : .typingKey) }
        if choice == .language, layoutCount < 2 { notes.append(.oneLayout) }
        if runsRule, KeyNames.isFunctionKey(usage), !functionKeysStandard { notes.append(.functionKeys) }
        if runsRule, KeyNames.modifier(of: usage) == nil, !Self.isTypingKey(usage), usage != HIDKeyRemap.capsLock,
           !notes.contains(.functionKeys) {
            notes.append(.losesOwnFunction)
        }
        if runsRule { notes.append(usage == HIDKeyRemap.capsLock ? .capsIdle : .passwordFields) }
        if choice == .otherKey {
            let count = KeyRoles.unreachableRules(of: usage, in: sources)
            if count > 0 { notes.append(.unreachableRules(count)) }
        }
        return notes
    }

    /// What is wrong with the window as a whole, the most important first.
    var problems: [String] {
        var list: [String] = []
        if let error { list.append(error) }
        if !moduleRunning {
            list.append(String(localized: "Changes are saved but do not work yet: the keyboard module is switched off, or “\(AccessibilityPane.current.name)” is not allowed.",
                               comment: "Keyboard window: warning while the keyboard module does not run. The value is the name of the pane in System Settings → Privacy & Security."))
        }
        if let problem = app.status.keyRemapProblem { list.append(problem) }
        if let reason = app.status.approvalStoreProblem { list.append(reason) }
        return list
    }

    /// The one note with a coloured sign, if the window shows no problem already.
    var warnedNote: KeyNote? { problems.isEmpty ? notes.first(where: \.isWarning) : nil }

    // MARK: - Drafts

    /// The actions that would be saved.
    private func actions(_ draft: ActionDraft) -> [Action] {
        editor.draft(draft.id)?.actions.map(\.action.trimmedForSaving) ?? []
    }

    func isUnsaved(_ usage: UInt32) -> Bool {
        guard let draft = drafts[usage] else { return false }
        return actions(draft) != draft.original
    }

    /// The key is no longer what the draft of the selected key was made from.
    var draftIsStale: Bool {
        guard let usage = selection, let draft = drafts[usage] else { return false }
        return draft.began != state(usage)
    }

    /// Unsaved actions of a key that changed elsewhere have one way out, "Start Again": "Discard" is not offered beside it.
    var offersDiscard: Bool { selection.map { isUnsaved($0) } == true && !draftIsStale }

    var canSaveAction: Bool {
        guard let usage = selection, let draft = drafts[usage] else { return false }
        return isUnsaved(usage) && !draftIsStale && refusal(.action) == nil && editor.draft(draft.id)?.canSave == true
    }

    /// Why Save is off.
    var actionProblem: String? {
        guard let usage = selection, isUnsaved(usage), let draft = drafts[usage], let rule = editor.draft(draft.id) else { return nil }
        if rule.actions.isEmpty {
            return String(localized: "Add an action, or choose “As usual” to remove what the key runs.",
                          comment: "Keyboard window: why Save is off after the last action of a key was removed.")
        }
        return rule.problems.first?.message ?? (draftIsStale ? nil : refusal(.action))
    }

    /// What stands beside Save: what went wrong, why Save is off, or that the actions are not saved yet.
    var savingNote: String? {
        guard let usage = selection, isUnsaved(usage) else { return nil }
        return error ?? actionProblem
            ?? String(localized: "Not saved", comment: "Keyboard window: a key has actions that were not saved.")
    }

    func saveAction() {
        guard let usage = selection, let draft = drafts[usage], canSaveAction else { return }
        apply(.action(actions(draft)), to: usage, expected: draft.began)
    }

    func discardDraft() {
        guard let usage = selection else { return }
        editor.cancelRecording(silently: true)
        dropDraft(usage)
        error = nil
        ensureDraft()
    }

    private func newDraft(for usage: UInt32) {
        guard let trigger = KeyRoles.trigger(for: usage) else { return }
        let state = state(usage)
        var original: [Action] = []
        if case .role(.action(let rule)) = state.reading { original = rule.actions }
        var draft = RuleDraft()
        draft.trigger = trigger
        draft.actions = original.map { DraftAction(action: $0) }
        drafts[usage] = ActionDraft(id: editor.newDraft(draft), began: state, original: original.map(\.trimmedForSaving))
    }

    /// The selected key runs an action: its actions are there to edit.
    private func ensureDraft() {
        guard let usage = selection, drafts[usage] == nil, !pickingTarget, isActionRole(usage) else { return }
        newDraft(for: usage)
    }

    private func dropDraft(_ usage: UInt32) {
        guard let draft = drafts.removeValue(forKey: usage) else { return }
        editor.discardChanges(draft.id)
    }

    // MARK: - Choosing

    func choose(_ choice: Choice) {
        guard let usage = selection, case .role = reading(usage), refusal(choice) == nil else { return }
        error = nil
        if choice == .action {
            pickingTarget = false
            if drafts[usage] == nil { newDraft(for: usage) }
            return
        }
        if isUnsaved(usage) {
            var removes: Rule?
            if let role: KeyRoleChoice = choice == .asUsual ? .asUsual : choice == .language ? .language : nil,
               KeyRoles.asksFirst(for: usage, to: role, in: sources) {
                removes = KeyRoles.rule(of: usage, in: sources)
            }
            confirmation = .discardDraft(usage: usage, choice: choice, removes: removes, shown: state(usage))
            return
        }
        proceed(choice, usage)
    }

    /// Goes on with a role other than an action. An unsaved draft is dropped only when the role is written, so a write that fails
    /// keeps it. `shown`: the key as the question showed it, after a yes.
    private func proceed(_ choice: Choice, _ usage: UInt32, shown: KeyState? = nil) {
        editor.cancelRecording(silently: true)
        switch choice {
        case .asUsual, .language:
            pickingTarget = false
            apply(choice == .asUsual ? .asUsual : .language, to: usage, expected: shown, confirmed: shown != nil)
        case .otherKey:
            if case .role(.otherKey) = reading(usage), !doesNothing(usage) {
                pickingTarget = false
                dropDraft(usage)
                return
            }
            pickingTarget = true
            // Unsaved actions come here only after a yes to discard them.
            dropDraft(usage)
        case .action:
            break
        }
    }

    func choose(target: UInt32) {
        guard let usage = selection else { return }
        error = nil
        apply(.otherKey(target), to: usage)
    }

    /// Caps Lock that does nothing back to usual, whatever its rule: the rule stays, and so do actions not saved yet.
    func releaseCapsLock() {
        guard let usage = selection, usage == HIDKeyRemap.capsLock else { return }
        error = nil
        let shown = state(usage)
        guard reloaded(usage, shown) else { return }
        let keeping = isUnsaved(usage)
        finish(KeyRoles.releaseCapsLock(in: sources), usage: usage, keeping: keeping)
        // The change is the window's own: the kept actions start from the key as it is now.
        if keeping, error == nil { drafts[usage]?.began = state(usage) }
    }

    /// `presented`: the question as the button showed it. The dialog may close, and so cancel, before the button's action runs.
    func confirm(_ presented: Confirmation? = nil) {
        guard let asked = presented ?? confirmation else { return }
        confirmation = nil
        switch asked {
        case .removeRule(let usage, let choice, _, let shown):
            apply(choice, to: usage, expected: shown, confirmed: true)
        case .discardDraft(let usage, let choice, _, let shown):
            guard selection == usage else { return }
            guard state(usage) == shown else {
                error = Self.changedElsewhere
                return
            }
            proceed(choice, usage, shown: shown)
        }
        ensureDraft()
    }

    func cancelConfirmation() {
        confirmation = nil
        pickingTarget = false
        ensureDraft()
    }

    // MARK: - Writing

    static var changedElsewhere: String {
        String(localized: "This key was changed in another place in the meantime, so nothing was written. It is shown as it is now.",
               comment: "Keyboard window: error when a rule or a remap changed elsewhere just before a click.")
    }

    /// Reads what the files say now, not what was drawn: an edit from outside is never overwritten. False if the key is no longer
    /// as `expected`, and then nothing may be written.
    private func reloaded(_ usage: UInt32, _ expected: KeyState) -> Bool {
        writing = true
        _ = app.run(.reloadConfig, quiet: true)
        writing = false
        refresh()
        guard state(usage) == expected else {
            error = Self.changedElsewhere
            return false
        }
        return true
    }

    /// Writes `choice` for the key: every step, or, if one fails, the ones before it taken back (ADR-0058 point 4).
    /// `confirmed`: the user said yes to losing the rule that `expected` holds.
    private func apply(_ choice: KeyRoleChoice, to usage: UInt32, expected: KeyState? = nil, confirmed: Bool = false) {
        guard reloaded(usage, expected ?? state(usage)) else { return }
        if !confirmed, KeyRoles.asksFirst(for: usage, to: choice, in: sources), let rule = KeyRoles.rule(of: usage, in: sources) {
            confirmation = .removeRule(usage: usage, choice: choice, rule: rule, shown: state(usage))
            return
        }
        switch KeyRoles.plan(for: usage, to: choice, in: sources) {
        case .failure(let failure):
            error = failure.message
        case .success(let steps):
            finish(steps, usage: usage)
        }
    }

    /// Makes the writes once. A failure is said and nothing is tried again by itself; the draft stays as it is.
    private func finish(_ steps: [KeyWriteStep], usage: UInt32, keeping: Bool = false) {
        editor.cancelRecording(silently: true)
        writing = true
        let failure = write(steps)
        writing = false
        if let failure {
            error = failure
            app.message = nil
        } else {
            error = nil
            // Written: the draft has done its work, and the saved rule shows.
            if !keeping { dropDraft(usage) }
            pickingTarget = false
        }
        refresh()
    }

    /// Makes the writes in order. nil: all done. Otherwise what happened, after taking the done ones back.
    private func write(_ steps: [KeyWriteStep]) -> String? {
        var done: [KeyWriteStep] = []
        for step in steps {
            if let reason = send(step.write) {
                var left = false
                for earlier in done.reversed() where send(earlier.undo) != nil { left = true }
                if left {
                    return String(localized: "\(reason) Part of the change could not be taken back: check the key, the Rules window and Key Remaps.",
                                  comment: "Keyboard window: error when the second of two writes failed and the first could not be undone. The value is the reason, a sentence.")
                }
                return String(localized: "\(reason) Nothing was changed.",
                              comment: "Keyboard window: error when a change could not be written. The value is the reason, a sentence.")
            }
            done.append(step)
        }
        return nil
    }

    private func send(_ write: KeyWrite) -> String? {
        let command: Command
        switch write {
        case .upsertRule(let rule, let basedOn): command = .upsertRule(rule: rule, basedOn: basedOn)
        case .deleteRule(let id): command = .deleteRule(id: id)
        case .saveRemaps(let remaps): command = .saveKeyRemaps(remaps: remaps)
        }
        switch app.run(command, quiet: true) {
        case .ok: return nil
        case .failed(let text), .denied(let text): return text
        default: return String(localized: "Dexterity gave an unexpected answer.", comment: "Reason in an error of the Rules window, when the engine answered something it should not.")
        }
    }

    // MARK: - Other places

    /// Selects in the Rules window what a key that is set up elsewhere points at. The view opens the window.
    func showInRules(_ reading: KeyReading) {
        guard case .elsewhere(let why, let rule, let unreadable) = reading else { return }
        switch why.place {
        case .waiting: app.editor.selectWaitingList()
        case .unreadable: app.editor.unreadableSelection = unreadable
        case .rules: app.editor.selection = rule
        case .keyRemaps, .settings: break
        }
    }

    func showKeyboardSettings() {
        app.settingsTab = .keyboard
    }
}
