import Foundation
import DexterityCore

/// Where the trackpad module sends touch visualizer updates (#54). Input thread; must return fast.
protocol TouchObserving: AnyObject {
    func post(_ update: TouchVisualizerUpdate)
}

/// Carries touch visualizer updates from the input thread to the main thread at the screen's pace (#54,
/// ADR-0037): the newest one wins (`LatestValueMailbox`), at most one delivery is pending, deliveries come
/// at most every `interval`. Exists while the engine does; it only receives anything while the trackpad
/// module holds it, which is while the visualizer is open. Nothing is stored: a value lives until the
/// next one replaces it or the visualizer closes (ADR-0015).
final class TouchVisualizerFeed: TouchObserving {
    /// About one screen refresh.
    static let interval: Double = 1.0 / 60

    private let mailbox = LatestValueMailbox<TouchVisualizerUpdate>()
    private let now: () -> TimeInterval
    /// Main thread. Set by the engine.
    var onUpdate: ((TouchVisualizerUpdate) -> Void)?
    /// Updates posted so far (tests: nothing is posted while the visualizer is closed).
    let posted = Atomic(0)

    init(now: @escaping () -> TimeInterval) {
        self.now = now
    }

    func post(_ update: TouchVisualizerUpdate) {
        posted.set(posted.value + 1)
        guard mailbox.post(update) else { return }
        let delay = mailbox.delay(now: now(), interval: Self.interval)
        if delay <= 0 {
            DispatchQueue.main.async { [weak self] in self?.deliver() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.deliver() }
        }
    }

    /// Drops what waits: the visualizer closed.
    func clear() {
        mailbox.clear()
    }

    private func deliver() {
        guard let update = mailbox.take(now: now()) else { return }
        onUpdate?(update)
    }
}
