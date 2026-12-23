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

/// A note under a key's choices. Only the ones that apply are shown.
enum KeyNote: Hashable {
    case losesOwnFunction, functionKeys, oneLayout, passwordFields
}

/// The state of the Keyboard window (#149, ADR-0058). It reads the engine's lists, shows each key's role (`KeyRoles`), and writes
/// with the commands that exist, all at once on a click. Nothing is stored here but what is not written yet.
final class KeyboardWindowModel: ObservableObject {
    /// A choice that is not written yet: the key or the action it needs is not chosen.
    enum Pending: Equatable {
        case otherKey
        /// The rule draft in `editor` that becomes the rule of the key.
        case action(draft: UUID)
    }

    enum Choice: Hashable { case asUsual, language, otherKey, action }

    /// A change that waits for the user's yes, because it removes what a rule does.
    struct Confirmation: Equatable {
        var usage: UInt32
        var choice: KeyRoleChoice
        var rule: Rule
    }

    @Published private(set) var sources = KeyRoleSources()
    @Published var selection: UInt32? {
        didSet {
            guard selection != oldValue else { return }
            dropPending()
            error = nil
        }
    }
    @Published private(set) var pending: Pending?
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
        // A draft changed (an action chosen, a key recorded): written once it is complete. After the change, not during it.
        editor.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.objectWillChange.send()
            self?.autosave()
        }.store(in: &subscriptions)
        refresh()
    }

    func close() {
        subscriptions = []
        confirmation = nil
        showingRemaps = false
        editor.cancelRecording(silently: true)
    }

    /// Reads the lists as they are now. Through the engine, not `run`: that would publish them again and ask from inside.
    func refresh() {
        guard !writing else { return }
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
        if running != moduleRunning { moduleRunning = running }
        if case .keyboardLayouts(let list) = engine.execute(.listKeyboardLayouts, from: .ui), list.count != layoutCount {
            layoutCount = list.count
        }
        if case .functionKeys(let standard) = engine.execute(.getFunctionKeys, from: .ui), standard != functionKeysStandard {
            functionKeysStandard = standard
        }
        dropPendingIfElsewhere()
    }

    func reading(_ usage: UInt32) -> KeyReading { KeyRoles.reading(of: usage, in: sources) }

    var changedKeys: [(usage: UInt32, reading: KeyReading)] { KeyRoles.changedKeys(in: sources) }

    /// The radio button that is on for the selected key.
    var choice: Choice? {
        guard let usage = selection, case .role(let role) = reading(usage) else { return nil }
        switch pending {
        case .otherKey?: return .otherKey
        case .action?: return .action
        case nil: break
        }
        switch role {
        case .asUsual: return .asUsual
        case .language: return .language
        case .otherKey: return .otherKey
        case .action: return .action
        }
    }

    /// The key the selected one works as, if it does.
    var target: UInt32? {
        guard pending == nil, let usage = selection, case .role(.otherKey(let to)) = reading(usage) else { return nil }
        return to
    }

    /// The draft whose actions are edited in the panel.
    var actionDraft: UUID? {
        if case .action(let draft)? = pending { return draft }
        guard pending == nil, let usage = selection, case .role(.action(let rule)) = reading(usage) else { return nil }
        return rule.id
    }

    var notes: [KeyNote] {
        guard let usage = selection, let choice else { return [] }
        var notes: [KeyNote] = []
        let runsRule = choice == .language || choice == .action
        if KeyNames.isFunctionKey(usage), !functionKeysStandard { notes.append(.functionKeys) }
        if runsRule, KeyNames.modifier(of: usage) == nil { notes.append(.losesOwnFunction) }
        if choice == .language, layoutCount < 2 { notes.append(.oneLayout) }
        if runsRule { notes.append(.passwordFields) }
        return notes
    }

    // MARK: - Choosing

    func choose(_ choice: Choice) {
        guard let usage = selection, case .role(let role) = reading(usage) else { return }
        error = nil
        switch choice {
        case .asUsual:
            dropPending()
            apply(.asUsual, to: usage)
        case .language:
            dropPending()
            apply(.language, to: usage)
        case .otherKey:
            dropPending()
            if case .otherKey = role { return }
            pending = .otherKey
        case .action:
            if case .action? = pending { return }
            dropPending()
            if case .action = role { return }
            guard let trigger = KeyRoles.trigger(for: usage) else { return }
            var draft = RuleDraft()
            draft.trigger = trigger
            pending = .action(draft: editor.newDraft(draft))
        }
    }

    func choose(target: UInt32) {
        guard let usage = selection else { return }
        error = nil
        apply(.otherKey(target), to: usage)
    }

    func confirm() {
        guard let asked = confirmation else { return }
        confirmation = nil
        apply(asked.choice, to: asked.usage, confirmed: asked.rule)
    }

    func cancelConfirmation() {
        confirmation = nil
        dropPending()
    }

    /// Whether the action of the draft has text the user types: it is written with a button, never a half-typed command.
    var needsSaveButton: Bool {
        guard let id = actionDraft, let draft = editor.draft(id) else { return false }
        return draft.actions.contains { item in
            switch item.action.kind.parameter {
            case .url, .text, .shellCommand, .appleScript, .seconds, .variableValue, .variableName: return true
            default: return false
            }
        }
    }

    /// The draft differs from what is written.
    var hasUnsavedAction: Bool {
        guard let id = actionDraft, let draft = editor.draft(id) else { return false }
        if case .action? = pending { return true }
        guard let rule = sources.rules.first(where: { $0.id == id }) else { return false }
        return draft.actions.map(\.action.trimmedForSaving) != rule.actions
    }

    var canSaveAction: Bool { actionDraft.flatMap { editor.draft($0) }?.canSave == true && hasUnsavedAction }

    /// Why the action is not written yet, in the words of the rule editor.
    var actionProblem: String? {
        guard hasUnsavedAction, let id = actionDraft, let draft = editor.draft(id), !draft.actions.isEmpty else { return nil }
        return draft.problems.first?.message
    }

    func saveAction() {
        guard let usage = selection, let id = actionDraft, let draft = editor.draft(id), draft.canSave else { return }
        apply(.action(draft.actions.map(\.action.trimmedForSaving)), to: usage)
    }

    private func autosave() {
        guard !writing, confirmation == nil, let id = actionDraft, editor.recording == nil else { return }
        // The rule was changed in another place while its draft was here: show that, write nothing.
        if pending == nil {
            switch editor.state(id) {
            case .changedElsewhere, .deletedElsewhere:
                editor.discardChanges(id)
                error = Self.changedElsewhere
                return
            default:
                break
            }
        }
        if canSaveAction, !needsSaveButton { saveAction() }
    }

    private func dropPending() {
        if case .action(let draft)? = pending {
            editor.cancelRecording(silently: true)
            editor.discardChanges(draft)
        }
        // Edits of a saved rule's actions that were never written go too.
        if pending == nil, let id = actionDraft, hasUnsavedAction { editor.discardChanges(id) }
        pending = nil
    }

    private func dropPendingIfElsewhere() {
        guard pending != nil, let usage = selection, case .elsewhere = reading(usage) else { return }
        dropPending()
    }

    // MARK: - Writing

    static var changedElsewhere: String {
        String(localized: "This key was changed in another place in the meantime, so nothing was written. It is shown as it is now.",
               comment: "Keyboard window: error when a rule or a remap changed elsewhere just before a click.")
    }

    /// Writes `choice` for the key: every step, or, if one fails, the ones before it taken back (ADR-0058 point 4).
    /// `confirmed`: the rule the user said yes to losing.
    private func apply(_ choice: KeyRoleChoice, to usage: UInt32, confirmed: Rule? = nil) {
        let shown = reading(usage)
        // What the files say now, not what was drawn: an edit from outside is never overwritten.
        writing = true
        _ = app.run(.reloadConfig, quiet: true)
        writing = false
        let draftActions = actionDraft
        refresh()
        guard reading(usage) == shown else {
            if let draftActions, pending == nil { editor.discardChanges(draftActions) }
            error = Self.changedElsewhere
            return
        }
        guard case .role(let role) = shown else { return }
        if KeyRoles.asksFirst(from: role, to: choice), case .action(let rule) = role, confirmed != rule {
            confirmation = Confirmation(usage: usage, choice: choice, rule: rule)
            return
        }
        var draftID = UUID()
        if case .action(let draft)? = pending { draftID = draft }
        switch KeyRoles.plan(for: usage, to: choice, in: sources, newID: draftID) {
        case .failure(let failure):
            error = failure.message
        case .success(let steps):
            editor.cancelRecording(silently: true)
            let edited = actionDraft
            writing = true
            let failure = write(steps)
            writing = false
            if let failure {
                error = failure
                app.message = nil
            } else {
                error = nil
                // Written: the draft has done its work, and the saved rule shows.
                if let edited { editor.discardChanges(edited) }
                pending = nil
            }
            refresh()
        }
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
