import AppKit
import Combine
import DexterityCore
import DexterityEngine

/// Bridges the engine to SwiftUI. Everything goes through commands with transport `.ui` (ADR-0003):
/// the UI never reaches into engine internals, so the engine can move behind XPC later (ADR-0001).
final class AppModel: ObservableObject {
    @Published private(set) var status = EngineStatus()
    @Published private(set) var rules: [Rule] = []
    @Published private(set) var modules: [ModuleInfo] = []
    @Published private(set) var gestures = GestureSettings()
    @Published var message: String?

    let engine = Engine()

    init() {
        engine.onStatusChange = { [weak self] status in
            self?.status = status
            self?.refreshLists()
        }
        engine.onRuleFired = { rule in
            HUD.show(rule.name)
        }
        engine.onShowHUD = { text in
            HUD.show(text)
        }
        engine.start()
        refreshLists()
    }

    @discardableResult
    func run(_ command: Command) -> CommandResult {
        let result = engine.execute(command, from: .ui)
        switch result {
        case .failed(let text), .denied(let text):
            message = text
        case .recordingSaved(let path):
            message = "Recording saved: \(path)"
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        default:
            break
        }
        refreshLists()
        return result
    }

    func refreshLists() {
        if case .rules(let list) = engine.execute(.listRules, from: .ui) { rules = list }
        if case .modules(let list) = engine.execute(.listModules, from: .ui) { modules = list }
        gestures = engine.settings.gestures
    }

    func setPaused(_ paused: Bool) {
        run(.setPaused(paused: paused))
    }

    func toggleRecording() {
        run(status.recordingTouches ? .stopTouchRecording : .startTouchRecording(label: nil))
    }

    func openConfigFolder() {
        NSWorkspace.shared.open(engine.store.root)
    }

    func openRulesFile() {
        NSWorkspace.shared.open(engine.store.ruleFileURL(engine.settings.activeProfile))
    }
}
