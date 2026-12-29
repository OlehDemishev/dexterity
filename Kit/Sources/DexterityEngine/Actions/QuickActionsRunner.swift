import DexterityCore
import Foundation

/// Does the quick actions Dexterity performs itself (#172, ADR-0062): Dark Mode, ejecting and the Trash, one run of each at a
/// time, and the question before the Trash is emptied. Main thread; only the ejecting runs on its own queue. Names of volumes
/// are private: they leave this object in a `QuickNotice` only, never for a log or the status (ADR-0015).
final class QuickActionsRunner {
    /// Something `running` or `message` says changed.
    var changed: () -> Void = {}
    /// A notice for an action that a rule asked for: said on screen, where no card shows it.
    var announce: (QuickNotice) -> Void = { _ in }
    /// Shows or closes the question about the Trash; true: it is shown. Without it the Trash is never emptied.
    var question: ((TrashQuestionState) -> Bool)?

    private(set) var running: Set<QuickAction> = []
    private(set) var message: QuickNotice?

    private let system: QuickActionSystem
    /// Paths whose disks are never ejected: the running app and the config folder.
    private let protected: [String]
    private let ejecting = DispatchQueue(label: "app.dexterity.eject", qos: .userInitiated)
    /// Set by Quit: nothing more is ejected or said.
    private let closed = Atomic(false)
    private var questions = 0
    private var asked: (number: Int, fromRule: Bool)?

    init(system: QuickActionSystem, protected: [String]) {
        self.system = system
        self.protected = protected
    }

    /// Dark Mode, ejecting or the question about the Trash; the others are not this object's.
    func perform(_ action: QuickAction, fromRule: Bool) {
        guard !closed.value, !running.contains(action) else { return }
        switch action {
        case .darkMode: run(.toggleDarkMode, fromRule: fromRule)
        case .ejectDisks: eject(fromRule: fromRule)
        case .emptyTrash: ask(fromRule: fromRule)
        case .lockScreen, .displayOff: break
        }
    }

    func dismissMessage() {
        guard message != nil else { return }
        message = nil
        changed()
    }

    /// The yes of question `number`: valid once, and only while that question is open. False: nothing was emptied.
    func confirm(_ number: Int) -> Bool {
        guard !closed.value, let open = asked, open.number == number else { return false }
        closeQuestion()
        run(.emptyTrash, fromRule: open.fromRule)
        return true
    }

    func cancel(_ number: Int) {
        if asked?.number == number { closeQuestion() }
    }

    /// Pause, sleep and Quit answer the question with no.
    func closeQuestion() {
        guard asked != nil else { return }
        asked = nil
        _ = question?(.closed)
    }

    func close() {
        closeQuestion()
        closed.set(true)
    }

    private func ask(fromRule: Bool) {
        // One question at a time: asked again, the open one comes to the front.
        if let open = asked {
            asked = (open.number, open.fromRule || fromRule)
            if question?(.ask(open.number)) != true { asked = nil }
            return
        }
        questions += 1
        asked = (questions, fromRule)
        if question?(.ask(questions)) != true { asked = nil }
    }

    private func begin(_ action: QuickAction) {
        running.insert(action)
        message = nil
        changed()
    }

    private func end(_ action: QuickAction, _ notice: QuickNotice?, fromRule: Bool) {
        guard !closed.value, running.remove(action) != nil else { return }
        // `begin` cleared what was old: a run that ended well does not take away what another one had to say meanwhile.
        if let notice { message = notice }
        changed()
        if fromRule, let notice { announce(notice) }
    }

    private func run(_ script: QuickScript, fromRule: Bool) {
        begin(script.action)
        system.run(script) { [weak self] result in
            DispatchQueue.main.async {
                let notice: QuickNotice?
                switch QuickScriptFailure.read(result) {
                case nil: notice = nil
                case .notAllowed: notice = .notAllowed(script)
                case .timedOut: notice = .timedOut(script)
                case .failed: notice = .failed(script)
                }
                self?.end(script.action, notice, fromRule: fromRule)
            }
        }
    }

    private func eject(fromRule: Bool) {
        begin(.ejectDisks)
        let system = self.system, protected = self.protected, closed = self.closed
        ejecting.async { [weak self] in
            let chosen = EjectChoice.choose(system.volumes(), protected: protected)
            func mounted() -> Set<String> { Set(system.volumes().map(\.path)) }
            var refused: [MountedVolume] = []
            for volume in chosen {
                if closed.value { return }
                // Gone with another volume of its device: ejected.
                if !mounted().contains(volume.path) || system.eject(path: volume.path) { continue }
                refused.append(volume)
            }
            // A later volume of the same device may have taken an earlier one with it.
            let left = refused.isEmpty ? [] : refused.filter { mounted().contains($0.path) }
            let notice: QuickNotice = !left.isEmpty ? .notEjected(names: left.map(\.name))
                : chosen.isEmpty ? .nothingToEject : .ejected(count: chosen.count)
            DispatchQueue.main.async { self?.end(.ejectDisks, notice, fromRule: fromRule) }
        }
    }
}
