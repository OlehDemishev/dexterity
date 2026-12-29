import DexterityCore
import DexterityEngine

extension KeyRoleSources {
    /// The lists a key's role is read from, as the engine has them now: for the Keyboard section and the Keyboard tile of Overview.
    /// Through the engine, not `AppModel.run`: that would publish them again and ask from inside. `running` is nil when the engine
    /// did not say whether the keyboard module runs.
    static func read(from engine: Engine) -> (sources: KeyRoleSources, running: Bool?) {
        var sources = KeyRoleSources()
        var running: Bool?
        if case .rules(let rules) = engine.execute(.listRules, from: .ui) { sources.rules = rules }
        if case .waitingRules(let list) = engine.execute(.listWaitingRules, from: .ui) { sources.waiting = Set(list.map(\.rule.id)) }
        if case .unreadableRules(let list) = engine.execute(.listUnreadableRules, from: .ui) { sources.unreadable = list }
        if case .keyRemaps(let state) = engine.execute(.listKeyRemaps, from: .ui) {
            sources.remaps = state.remaps
            running = state.moduleRunning
        }
        if case .hyperSuper(let state) = engine.execute(.getHyperSuper, from: .ui) { sources.hyperSuper = state.settings }
        if case .keyPresses(let state) = engine.execute(.getKeyPresses, from: .ui) { sources.keyPresses = state.settings }
        if case .layers(let state) = engine.execute(.getLayers, from: .ui) { sources.layers = state.settings }
        return (sources, running)
    }
}
