import Foundation
import DexterityCore

/// From the input thread to main for the sign of a switched-on layer (#114): the newest state wins, at most one delivery is
/// pending, and every state carries a number that only grows (as `SequenceHintFeed`).
final class LayerSignFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var undelivered: LayerSignState?
    /// Called on main with the newest state. Set before the engine starts.
    var onSign: ((LayerSignState) -> Void)?

    func post(_ key: String?) {
        lock.lock()
        generation += 1
        let queued = undelivered != nil
        undelivered = LayerSignState(generation: generation, key: key)
        lock.unlock()
        guard !queued else { return }
        DispatchQueue.main.async { [self] in
            lock.lock()
            let newest = undelivered
            undelivered = nil
            lock.unlock()
            if let newest { onSign?(newest) }
        }
    }
}
