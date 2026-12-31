import XCTest
import DexterityCore
@testable import DexterityEngine

/// Made-up key recognizers and fakes for the key engine's tests (ADR-0048). Key codes are test numbers, never real typing.
enum KeyTest {
    static let tapKey: UInt16 = 100
    static let doubleKey: UInt16 = 101
    static let command: UInt16 = 55
    static let escape: UInt16 = 53
    static let commandDown: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]

    /// A key tapped alone gives Escape; held with another key it becomes Command (held until it comes up).
    struct TapOrHold: KeyRecognizer {
        var id: String { "test-tap-or-hold" }
        var maxWait: TimeInterval = 0.1
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == KeyTest.tapKey, first.isDown == true else { return .no }
            for (index, event) in window.enumerated().dropFirst() {
                if event.code == KeyTest.tapKey, event.isDown == false {
                    return .matched(KeyMatch(consumed: index + 1, output: [.down(KeyTest.escape, at: event.time), .up(KeyTest.escape, at: event.time)]))
                }
                if event.isDown == true {
                    return .matched(KeyMatch(
                        consumed: 1,
                        output: [KeyEvent(code: KeyTest.command, kind: .flagsChanged, flags: KeyTest.commandDown, time: event.time)],
                        release: [KeyEvent(code: KeyTest.command, kind: .flagsChanged, flags: [], time: event.time)]))
                }
            }
            return .maybe
        }
    }

    /// Waits for a second press of its key; only there to be another armed set.
    struct DoublePress: KeyRecognizer {
        var id: String { "test-double-press" }
        var maxWait: TimeInterval = 0.1
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == KeyTest.doubleKey, first.isDown == true else { return .no }
            return window.count == 1 ? .maybe : .no
        }
    }

    /// A key that is replaced at once by another and leaves nothing held: only its up still has to be swallowed.
    struct Instant: KeyRecognizer {
        var id: String { "test-instant" }
        var maxWait: TimeInterval = 0.1
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == 104, first.isDown == true else { return .no }
            return .matched(KeyMatch(consumed: 1, output: [.down(6, at: first.time), .up(6, at: first.time)]))
        }
    }

    static func now() -> TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }
}

extension KeyTest {
    /// Says whatever the closure says, with its own time.
    struct Scripted: KeyRecognizer {
        var id: String
        var maxWait: TimeInterval
        var verdict: @Sendable ([KeyEvent]) -> KeyVerdict
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict { verdict(window) }
    }
}

/// Collects what the key engine posts, and on which thread.
/// The system's modifier state as the live one is: the modifiers the user holds AND every modifier change anything posted
/// (`CGEventSource.flagsState(.combinedSessionState)`). A test's environment reads `flags`, so no end can take "it shows as down"
/// for "the user holds it".
final class FakeSystemKeyboard: @unchecked Sendable {
    private let lock = NSLock()
    private var user: KeyFlags = []
    private var posted: Set<UInt16> = []

    var flags: KeyFlags {
        lock.lock(); defer { lock.unlock() }
        var all = user
        for code in posted { all.formUnion(KeyFlags.flags(forModifierCode: code) ?? []) }
        return all
    }
    func userEvent(_ event: KeyEvent) {
        guard event.kind == .flagsChanged else { return }
        lock.lock(); defer { lock.unlock() }
        user = event.flags
    }
    func post(_ events: [KeyEvent]) {
        lock.lock(); defer { lock.unlock() }
        for event in events where event.kind == .flagsChanged {
            if event.isDown == true { posted.insert(event.code) } else if event.isDown == false { posted.remove(event.code) }
        }
    }
}

final class FakeKeyPoster: KeyPosting {
    var keyboard: FakeSystemKeyboard?
    private let lock = NSLock()
    private var storage: [KeyEvent] = []
    private var threads: Set<String> = []

    func post(_ events: [KeyEvent]) {
        guard !events.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        storage += events
        keyboard?.post(events)
        threads.insert(Thread.current.name ?? "unnamed")
    }

    var events: [KeyEvent] { lock.lock(); defer { lock.unlock() }; return storage }
    var threadNames: Set<String> { lock.lock(); defer { lock.unlock() }; return threads }
    /// "55u" for each posted event, in order.
    var codes: [String] { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" } }
}

/// A key tap that installs nothing. It delivers events on the input thread's run loop, as the real callback runs there.
final class ArmedFakeKeyTap: KeyTapping {
    /// What the system's modifier state shows: the user's changes delivered here and what the decisions posted.
    let keyboard = FakeSystemKeyboard()
    var onKey: ((KeyCombo) -> Bool)?
    var swallowsKey: (() -> Bool)?
    /// Like the real tap, arming or disarming a running tap installs it again (`reinstalls`).
    var onKeyEvent: ((KeyEvent) -> KeyDecision)? {
        didSet {
            if isRunning, (oldValue == nil) != (onKeyEvent == nil) { reinstalls += 1 }
        }
    }
    var onDisabled: (() -> Void)?
    var onDelayedKey: (() -> Void)?
    /// What the protection from ⌘Q and ⌘W arrives as (the real tap listens to more then).
    var protection: KeyProtecting?
    var observer: KeyObserving?
    private(set) var isRunning = false
    private(set) var stopCount = 0
    private(set) var reinstalls = 0
    private var loop: CFRunLoop?

    func start(on runLoop: CFRunLoop) -> Bool {
        loop = runLoop
        isRunning = true
        return true
    }

    func stop() {
        stopCount += 1
        isRunning = false
        loop = nil
    }

    var isArmed: Bool { onKeyEvent != nil }

    /// What the tap's callback would answer for `event`; nil if the tap is not armed (it would not even see an up).
    func deliver(_ event: KeyEvent) -> KeyDecision? {
        keyboard.userEvent(event)
        let decision = run { self.onKeyEvent?(event) }
        switch decision {
        case .replace(let events)?: keyboard.post(events)
        case .passAfter(let events, _)?: keyboard.post(events)
        default: break
        }
        return decision
    }

    /// macOS disabled the tap.
    func disable() {
        run {
            self.onDisabled?()
            self.observer?.tapFailed()
        }
    }

    /// The event as the real tap shows it to the one who only looks (#113), before anything is decided.
    func show(_ event: KeyEvent) {
        run { self.observer?.saw(event) }
    }

    private func run<T>(_ block: @escaping () -> T) -> T {
        guard let loop else { return block() }
        var result: T?
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
            result = block()
            done.signal()
        }
        CFRunLoopWakeUp(loop)
        done.wait()
        return result!
    }
}
