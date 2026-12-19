import Foundation
import DexterityCore

/// Carries the drawing a person is making in the New Shape sheet from the input thread to main (ADR-0046): the newest
/// one wins (`LatestValueMailbox`), at most 60 a second, at most one delivery pending, as the touch visualizer's feed does.
/// It exists while the engine does but is posted to only while a recording runs. Nothing is kept: a value lives until the
/// next one replaces it, and `clear` drops it when the recording ends (ADR-0015).
final class ShapeLiveFeed {
    struct Value {
        /// nil: the drawing that counted is over (lifted, or no longer counts).
        var live: ShapeLive?
        /// The recording it belongs to.
        var number: Int
    }

    static let interval: Double = 1.0 / 60

    private let mailbox = LatestValueMailbox<Value>()
    private let now: () -> TimeInterval
    /// Main thread. Set by the engine.
    var onUpdate: ((Value) -> Void)?

    init(now: @escaping () -> TimeInterval) {
        self.now = now
    }

    func post(_ live: ShapeLive?, number: Int) {
        guard mailbox.post(Value(live: live, number: number)) else { return }
        let delay = mailbox.delay(now: now(), interval: Self.interval)
        if delay <= 0 {
            DispatchQueue.main.async { [weak self] in self?.deliver() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.deliver() }
        }
    }

    func clear() {
        mailbox.clear()
    }

    private func deliver() {
        guard let value = mailbox.take(now: now()) else { return }
        onUpdate?(value)
    }
}
