import Foundation

/// A one-shot timer of the input thread (#181). macOS fires a `CFRunLoopTimer` of an app in the background late to save energy (about
/// 0.1 s for one of 20 ms), and Dexterity is nearly always in the background: a tap-hold key, a hold or a waiting tap would be decided
/// late. A strict dispatch timer is on time; it only wakes the thread's run loop, where the action then runs like any other event.
///
/// Made, fired and cancelled on the same thread. After `cancel` the action never runs, also when the time was already up.
final class InputTimer {
    private static let queue = DispatchQueue(label: "app.dexterity.input-timer", qos: .userInteractive)

    private let source: DispatchSourceTimer
    private var action: (() -> Void)?

    /// Runs `action` once, on the current thread's run loop, `delay` seconds from now.
    init(after delay: TimeInterval, _ action: @escaping () -> Void) {
        self.action = action
        source = DispatchSource.makeTimerSource(flags: .strict, queue: Self.queue)
        source.schedule(deadline: .now() + max(0, delay), leeway: .nanoseconds(0))
        let loop: CFRunLoop = CFRunLoopGetCurrent()
        source.setEventHandler { [weak self] in
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { self?.fire() }
            CFRunLoopWakeUp(loop)
        }
        source.resume()
    }

    deinit { source.cancel() }

    func cancel() {
        source.cancel()
        action = nil
    }

    private func fire() {
        // Taken first: the action may set the next timer or cancel this one.
        let action = self.action
        cancel()
        action?()
    }
}
