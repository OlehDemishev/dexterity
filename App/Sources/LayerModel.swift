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

    /// What is wrong with a layer (its key), if it is on and cannot work.
    func problems(of layerKey: String) -> [LayerProblem] { problems.filter { $0.layerKey.lowercased() == layerKey.lowercased() } }
}
