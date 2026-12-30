import Foundation

/// A value guarded by a lock. Used for the few things the input thread reads and the main thread writes:
/// the rule index snapshot, the frontmost app, the pause flag (ADR-0006).
public final class Atomic<Value>: @unchecked Sendable {
    private var storage: Value
    private let lock = NSLock()

    public init(_ value: Value) {
        storage = value
    }

    public var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    /// Reads and changes in one hold of the lock.
    public func mutate<Result>(_ change: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return change(&storage)
    }

    public func set(_ newValue: Value) {
        lock.lock()
        storage = newValue
        lock.unlock()
    }
}

/// A number that only grows, raised on any thread.
final class Counter: @unchecked Sendable {
    private var storage = 0
    private let lock = NSLock()

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}

/// The input thread: event taps and touch processing live here, never on the main thread (ADR-0006).
/// The main thread can be busy drawing the settings window; typing must never wait for it.
public final class InputThread: Thread {
    private var loop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    public override init() {
        super.init()
        name = "app.dexterity.input"
        qualityOfService = .userInteractive
    }

    /// Starts the thread and returns once its run loop exists.
    public func startAndWait() {
        start()
        ready.wait()
    }

    public var runLoop: CFRunLoop {
        guard let loop else { fatalError("InputThread used before startAndWait()") }
        return loop
    }

    public override func main() {
        loop = CFRunLoopGetCurrent()
        // A run loop with no sources exits at once; a far-future timer keeps it alive.
        let keepAlive = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1e9, 1e9, 0, 0) { _ in }
        CFRunLoopAddTimer(loop, keepAlive, .defaultMode)
        ready.signal()
        while !isCancelled {
            _ = CFRunLoopRunInMode(.defaultMode, 1.0, false)
        }
    }

    /// Runs `block` on the input thread, asynchronously.
    public func perform(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    /// Runs `block` on the input thread and waits for the result. Never call from the input thread's
    /// own callbacks with a lock held that the block needs.
    public func performSync<T>(_ block: @escaping () -> T) -> T {
        if Thread.current === self { return block() }
        var result: T?
        let done = DispatchSemaphore(value: 0)
        perform {
            result = block()
            done.signal()
        }
        done.wait()
        return result!
    }
}

/// Runs AppKit work on the main thread from any thread.
func onMain(_ block: () -> Void) {
    if Thread.isMainThread {
        block()
    } else {
        DispatchQueue.main.sync(execute: block)
    }
}
