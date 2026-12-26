import SwiftUI
import Combine
import DexterityCore

/// The state of Settings → Keyboard → Quit and close protection (#112, ADR-0060). It only sends commands (ADR-0003):
/// `getQuitProtection` reads, `saveQuitProtection` writes and applies.
final class QuitProtectionModel: ObservableObject {
    @Published private(set) var settings = QuitProtectionSettings()
    @Published private(set) var problems: [QuitProtectionSettings.Problem] = []
    @Published private(set) var moduleRunning = true

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var revisionSeen: Int?

    init(app: AppModel) {
        self.app = app
        app.$status
            .sink { [weak self] status in self?.load(revision: status.keyRemapsRevision) }
            .store(in: &cancellables)
    }

    /// The tab opened: read what is there.
    func open() { load(revision: nil) }

    private func load(revision: Int?) {
        guard case .quitProtection(let state) = app.engine.execute(.getQuitProtection, from: .ui) else { return }
        if revision == nil || revision != revisionSeen {
            revisionSeen = revision
            if state.settings != settings { settings = state.settings }
            if state.problems != problems { problems = state.problems }
        }
        if state.moduleRunning != moduleRunning { moduleRunning = state.moduleRunning }
    }

    func change(_ edit: (inout QuitProtectionSettings) -> Void) {
        var next = settings
        edit(&next)
        next = next.normalized
        guard next != settings else { return }
        settings = next
        _ = app.run(.saveQuitProtection(settings: next))
        load(revision: nil)
    }
}
