import Foundation
import DexterityCore

/// Protection from ⌘Q and ⌘W on the input thread (ADR-0060): the `QuitProtection` machine, its one timer and its hint. The key
/// tap asks it last, after the key engine and the rules. Nothing it sees is stored, logged or reported (ADR-0015).
///
/// The timer runs only while something waits. It sends the held shortcut when its time is up, and looks meanwhile at Secure
/// Input (the tap is then blind) and at whether keys may still be kept back.
final class KeyProtection: KeyProtecting {
    static let watchInterval: TimeInterval = 0.25

    struct Environment {
        /// The app in front, nil when nothing may be protected (unknown, Dexterity itself, paused, asleep, recording).
        /// Snapshots only.
        var app: () -> String? = { nil }
        /// The keys that type q and w with ⌘ now.
        var keys: () -> ProtectedKeys = { .ansi }
        var secureInputIsOn: () -> Bool = { false }
        /// Seconds, monotonic: the clock of the events' times.
        var now: () -> TimeInterval
        /// The modifiers really down now; nil: not known.
        var modifierFlags: () -> KeyFlags? = { nil }
        /// What the hint panel shows (nil: nothing). Never blocks.
        var hint: (QuitHint?) -> Void = { _ in }
    }

    private var machine: QuitProtection
    private let environment: Environment
    private let poster: KeyPosting
    private var timer: CFRunLoopTimer?
    private var shown: QuitHint?

    init(settings: QuitProtectionSettings, poster: KeyPosting, environment: Environment) {
        machine = QuitProtection(settings: settings)
        self.poster = poster
        self.environment = environment
    }

    /// Kept over a restart of the module, as the key engine's is: the key may still be held.
    var repeatGuard: Set<UInt16> {
        get { machine.repeatGuard }
        set { machine.repeatGuard = newValue }
    }

    var isWaiting: Bool { machine.deadline != nil }

    func saw(_ event: KeyEvent) {
        switch event.kind {
        case .down:
            guard !event.isRepeat else { break }
            machine.keys = environment.keys()
            machine.sawPress(event.code, at: event.time)
        case .up: machine.sawRelease(event.code)
        case .flagsChanged: machine.sawModifiers(event.flags, at: event.time)
        }
        update()
    }

    func keepsBack(_ event: KeyEvent) -> Bool {
        machine.keys = environment.keys()
        let kept = machine.keepsBack(event, app: environment.app())
        update()
        return kept
    }

    /// Another app came to the front.
    func appChanged() {
        machine.appChanged(to: environment.app())
        update()
    }

    /// Every end (module stop, Pause, sleep, a disabled tap, trigger recording, Quit): nothing is sent. Safe to call twice.
    func end() {
        machine.end()
        update()
    }

    /// The timer. Secure Input on, or nothing may be kept back any more: an end.
    func timerFired() {
        timer = nil
        guard isWaiting else { return update() }
        let app = environment.app()
        if environment.secureInputIsOn() || app == nil {
            machine.end()
        } else {
            let send = machine.timeUp(now: environment.now(), app: app, flags: environment.modifierFlags())
            if !send.isEmpty { poster.post(send) }
        }
        update()
    }

    /// The timer and the hint follow the machine.
    private func update() {
        let hint = machine.hint
        if hint != shown {
            shown = hint
            environment.hint(hint)
        }
        guard let deadline = machine.deadline else {
            cancelTimer()
            return
        }
        cancelTimer()
        let delay = max(0, min(deadline - environment.now(), Self.watchInterval))
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { [weak self] _ in
            self?.timerFired()
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
        self.timer = timer
    }

    private func cancelTimer() {
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
    }
}

/// The key engine's late keys (ADR-0048) meet the protection before they are posted, as the tap's own do.
final class ProtectedKeyPosting: KeyPosting {
    private let base: KeyPosting
    private let protection: KeyProtecting

    init(_ base: KeyPosting, protection: KeyProtecting) {
        self.base = base
        self.protection = protection
    }

    func post(_ events: [KeyEvent]) {
        let rest = events.filter { event in
            if event.kind == .flagsChanged { protection.saw(event) }
            return !(event.isTyped && protection.keepsBack(event))
        }
        if !rest.isEmpty { base.post(rest) }
    }
}

/// From the input thread to main for the hint: the newest state wins, every state carries a number that only grows, as
/// `SequenceHintFeed`.
final class QuitHintFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var undelivered: QuitHintState?
    /// Called on main with the newest state. Set before the engine starts.
    var onHint: ((QuitHintState) -> Void)?

    func post(_ hint: QuitHint?) {
        lock.lock()
        generation += 1
        let queued = undelivered != nil
        undelivered = QuitHintState(generation: generation, hint: hint)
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

public struct QuitHintState: Equatable, Sendable {
    public var generation: UInt64
    public var hint: QuitHint?

    public init(generation: UInt64, hint: QuitHint?) {
        self.generation = generation
        self.hint = hint
    }
}
