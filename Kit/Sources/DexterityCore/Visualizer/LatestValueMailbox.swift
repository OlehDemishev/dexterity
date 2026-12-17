import Foundation

/// Hands the newest of many values from one thread to another, dropping the ones in between (#54).
///
/// The input thread posts every touch frame's update (70–100 a second per device); the main thread wants
/// at most one per screen refresh. `post` keeps only the newest and says whether a delivery has to be
/// scheduled (none is pending); `take` hands it out once. So at most one delivery is ever pending, nothing
/// piles up, and the newest value always arrives. Posting takes a short lock and never blocks on anything
/// else (ADR-0006).
public final class LatestValueMailbox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var scheduled = false
    private var lastDelivery: Double?

    public init() {}

    /// Leaves `value` for the next delivery. True: no delivery is pending, schedule one.
    public func post(_ value: Value) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        self.value = value
        if scheduled { return false }
        scheduled = true
        return true
    }

    /// The newest value, once; nil if it was taken already. Ends the pending delivery: the next `post`
    /// schedules a new one. `now` (seconds, any monotonic clock) is remembered for `delay`.
    public func take(now: Double) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        scheduled = false
        lastDelivery = now
        defer { value = nil }
        return value
    }

    /// Drops what is waiting, e.g. when the visualizer closes; a delivery already scheduled finds nothing.
    public func clear() {
        lock.lock()
        value = nil
        lock.unlock()
    }

    /// How long to wait before the delivery `post` asked for, so deliveries come at most every `interval`
    /// seconds (the screen's pace): 0 if the last one was long enough ago.
    public func delay(now: Double, interval: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard let last = lastDelivery else { return 0 }
        return max(0, min(interval, last + interval - now))
    }
}
