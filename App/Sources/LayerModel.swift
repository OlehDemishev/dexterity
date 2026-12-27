import SwiftUI
import Combine
import DexterityCore

/// The state of Settings → Keyboard → Layers (#107). It only sends commands (ADR-0003): `getLayers` reads what the engine has and what
/// is wrong with it, `saveLayers` writes and applies it (the keyboard module starts again).
final class LayerModel: ObservableObject {
    @Published private(set) var settings = LayerSettings()
    @Published private(set) var problems: [LayerProblem] = []
    @Published private(set) var moduleRunning = true

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var revisionSeen: Int?

    init(app: AppModel) {
        self.app = app
        // The engine says when the settings or the remaps changed (a save, the file edited outside).
        app.$status
            .sink { [weak self] status in self?.load(revision: status.keyRemapsRevision) }
            .store(in: &cancellables)
    }

    /// The tab opened: read what is there.
    func open() { load(revision: nil) }

    private func load(revision: Int?) {
        guard case .layers(let state) = app.engine.execute(.getLayers, from: .ui) else { return }
        if revision == nil || revision != revisionSeen {
            revisionSeen = revision
            if state.settings != settings { settings = state.settings }
            if state.problems != problems { problems = state.problems }
        }
        if state.moduleRunning != moduleRunning { moduleRunning = state.moduleRunning }
    }

    /// Changes the settings and saves them. What cannot be saved is said in the message line; the list then shows what the engine has.
    func change(_ edit: (inout LayerSettings) -> Void) {
        var next = settings
        edit(&next)
        next = next.normalized
        guard next != settings else { return }
        settings = next
        _ = app.run(.saveLayers(settings: next))
        load(revision: nil)
    }

    /// A new layer on `key`: empty but for one key, or one of the ready-made mouse layers (#114).
    func add(_ preset: MouseLayerPreset?, on key: String) {
        change { $0.layers.append(preset?.layer(key: key) ?? Layer(key: key, tap: .itself, remaps: [LayerRemap(from: "h", to: "left")])) }
    }

    /// Changes one layer, keeping everything else of it.
    func update(layer key: String, _ edit: (inout Layer) -> Void) {
        change { settings in
            guard let index = settings.layers.firstIndex(where: { $0.key == key }) else { return }
            edit(&settings.layers[index])
        }
    }

    /// A layer on another key, unless another layer holds that key already (compared by code, so an alias counts).
    func move(layer key: String, to name: String) {
        let code = LayerSettings.holderCode(for: name)
        guard !settings.layers.contains(where: { $0.key != key && $0.code == code }) else { return }
        update(layer: key) { layer in
            layer = Layer(key: name, tap: layer.tap, remaps: layer.remaps, toggles: layer.toggles, offAfter: layer.offAfter)
        }
    }

    /// Also switched on and off by a tap (#114). The tap then types nothing; switched off again it types the key.
    func setToggles(_ on: Bool, layer key: String) {
        update(layer: key) { layer in
            layer = Layer(key: layer.key, tap: on ? .nothing : .itself, remaps: layer.remaps, toggles: on, offAfter: layer.offAfter)
        }
    }

    /// What a remapped key becomes: a key, or a mouse action, which takes no modifiers.
    func setTarget(_ name: String, of from: String, in layerKey: String) {
        update(layer: layerKey) { layer in
            guard let index = layer.remaps.firstIndex(where: { $0.from == from }) else { return }
            layer.remaps[index].to = name
            if layer.remaps[index].mouseTarget != nil { layer.remaps[index].modifiers = [] }
        }
    }

    /// What is wrong with a layer (its key), if it is on and cannot work.
    func problems(of layerKey: String) -> [LayerProblem] { problems.filter { $0.layerKey.lowercased() == layerKey.lowercased() } }
}
