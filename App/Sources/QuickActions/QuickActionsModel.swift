import Combine
import Foundation
import DexterityCore

/// Quick actions (#172, ADR-0062), for the menu, the section System and the question about the Trash. It only sends commands
/// (ADR-0003). What it holds may name disks: shown and forgotten, never logged.
final class QuickActionsModel: ObservableObject {
    @Published private(set) var state = QuickActionsState()

    /// Where the question about the Trash is shown; checks give their own.
    var presenter: TrashQuestionPresenting = TrashQuestionWindow()

    /// How long a message that all went well stays. A failure stays until it is dismissed.
    var doneStays: TimeInterval = 10

    private unowned let app: AppModel
    private var leave: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
        // Something of it changed, or the module was switched elsewhere.
        app.$modules.removeDuplicates().map { _ in () }
            .merge(with: app.$status.map(\.quickActionsRevision).removeDuplicates().map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.load() } }
            .store(in: &cancellables)
        load()
    }

    var settings: QuickActionsSettings { state.settings }

    func load() {
        guard case .quickActions(let next) = app.engine.execute(.getQuickActions, from: .ui) else { return }
        guard next != state else { return }
        if next.notice != state.notice { leaveLater(next.notice) }
        state = next
    }

    private func leaveLater(_ notice: QuickNotice?) {
        leave?.cancel()
        guard let notice, !notice.isFailure else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.notice == notice else { return }
            self.dismissNotice()
        }
        leave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + doneStays, execute: work)
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "quickactions", enabled: enabled))
        load()
    }

    func setShown(_ action: QuickAction, _ shown: Bool) {
        var next = settings
        if shown { next.hidden.remove(action) } else { next.hidden.insert(action) }
        guard next != settings else { return }
        app.run(.saveQuickActions(settings: next))
        load()
    }

    func perform(_ action: QuickAction) {
        guard !state.running.contains(action) else { return }
        app.run(.performQuickAction(action: action))
        load()
    }

    func dismissNotice() {
        app.run(.dismissQuickNotice)
        load()
    }

    /// The engine's `onTrashQuestion`. True: the question is on screen.
    func question(_ state: TrashQuestionState) -> Bool {
        switch state {
        case .ask(let number):
            presenter.show(number: number) { [weak self] empty in
                guard let self else { return }
                self.app.run(empty ? .confirmEmptyTrash(question: number) : .cancelEmptyTrash(question: number))
                self.load()
            }
        case .closed:
            presenter.close()
        }
        return true
    }
}
