import Foundation
import DexterityCore

/// From the input thread to main for the leader hint (#107, ADR-0052): the newest state wins, at most one delivery is pending, and
/// every state carries a number that only grows, taken in the order they are posted (the input thread posts them in order), so an
/// old "open" can never be shown after a "close". Posting takes a short lock and never blocks on anything else (ADR-0006).
final class SequenceHintFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var undelivered: SequenceHintState?
    /// Called on main with the newest state. Set before the engine starts.
    var onHint: ((SequenceHintState) -> Void)?

    func post(_ content: SequenceHintContent) {
        lock.lock()
        generation += 1
        let queued = undelivered != nil
        undelivered = SequenceHintState(generation: generation, content: content)
        lock.unlock()
        guard !queued else { return }
        DispatchQueue.main.async { [self] in
            lock.lock()
            let newest = undelivered
            undelivered = nil
            lock.unlock()
            if let newest { onHint?(newest) }
        }
    }
}
