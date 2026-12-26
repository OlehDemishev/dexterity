import SwiftUI
import Combine
import DexterityCore

/// The state of Settings → Keyboard → Cleaning (#112, ADR-0060). It only sends commands (ADR-0003).
final class CleaningModel: ObservableObject {
    @Published private(set) var settings = CleaningLockSettings()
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
        guard case .cleaningLock(let state) = app.engine.execute(.getCleaningLock, from: .ui) else { return }
        if revision == nil || revision != revisionSeen {
            revisionSeen = revision
            if state.settings != settings { settings = state.settings }
        }
        if state.moduleRunning != moduleRunning { moduleRunning = state.moduleRunning }
    }

    func change(_ edit: (inout CleaningLockSettings) -> Void) {
        var next = settings
        edit(&next)
        next = next.normalized
        guard next != settings else { return }
        settings = next
        _ = app.run(.saveCleaningLock(settings: next))
        load(revision: nil)
    }

    func start() {
        _ = app.run(.startCleaningLock, quiet: true)
    }
}
