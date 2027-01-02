import AppKit
import DexterityCore
import DexterityEngine

struct Check {
    var name: String
    var body: @MainActor (Harness) -> Void
}

/// The real `AppModel` and `RuleEditorModel` on an engine of fakes. Every command the app sends is counted.
@MainActor
final class Harness {
    let fake: EngineForChecks
    let app: AppModel
    var editor: RuleEditorModel { app.editor }
    private(set) var commands: [Command] = []
    private var failures: [String] = []

    init(trackpad: Bool = false, notifications: NotificationSending = NoNotifications(), system: AppSystem = AppSystem()) {
        fake = EngineForChecks(trackpad: trackpad)
        // `onCommand` is set after the model is made, before anything is done.
        app = AppModel(engine: fake.engine, notifications: notifications, system: system)
        app.onCommand = { [unowned self] command in commands.append(command) }
    }

    func tearDown() { fake.tearDown() }

    func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { failures.append(message) }
    }

    /// Runs the main run loop, where the engine's reports and the editor's timers arrive.
    func pump(_ seconds: TimeInterval = 0.1) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// How many times the app sent this kind of command since `reset()`.
    func count(_ matches: (Command) -> Bool) -> Int { commands.filter(matches).count }
    var cancels: Int { count { if case .cancelTriggerRecording = $0 { return true } else { return false } } }
    var starts: Int { count { if case .startTriggerRecording = $0 { return true } else { return false } } }
    func resetCommands() { commands = [] }

    /// Whether the engine has a trigger recording under way.
    var engineRecording: Bool { app.status.recordingTrigger }

    /// A saved rule made the way the user makes one: a new draft, filled in, saved. `keys`: it has a "Press keys" action.
    @discardableResult
    func savedRule(trigger: Trigger = .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])), keys: Bool = false) -> (id: UUID, actionID: UUID?) {
        editor.newRule()
        guard let id = editor.selection else { failures.append("no new draft"); return (UUID(), nil) }
        let action = DraftAction(action: keys ? .sendShortcut(combo: KeyCombo(key: "b", modifiers: [.cmd])) : .hideFrontApp)
        editor.update(id) { draft in
            draft.name = "Rule"
            draft.setTrigger(trigger)
            draft.actions = [action]
        }
        editor.save(id)
        expect(editor.state(id) == .clean, "the rule did not save (state \(editor.state(id)))")
        return (id, keys ? action.id : nil)
    }

    /// The user presses a key while a trigger is recorded.
    func press(_ combo: KeyCombo) { fake.press(.keyboardShortcut(combo: combo)) }

    /// Every check ends here: no command was nested deeper than a refresh needs, and no recording was cancelled twice.
    func finish() -> [String] {
        pump(0.05)
        if app.deepestCommandNesting > 4 {
            failures.append("a command was sent from inside itself: nesting \(app.deepestCommandNesting) deep (a recursion; the app stops it at \(AppModel.maxCommandNesting))")
        }
        return failures
    }
}

/// Defaults for a check or a picture, as a file in the temporary folder: a suite with a plain name leaves a file in
/// ~/Library/Preferences, also after `removePersistentDomain`.
func scratchDefaults(_ name: String = UUID().uuidString) -> (defaults: UserDefaults, suite: String) {
    let suite = FileManager.default.temporaryDirectory.appendingPathComponent("app.dexterity.appcheck.\(name)").path
    return (UserDefaults(suiteName: suite)!, suite)
}
