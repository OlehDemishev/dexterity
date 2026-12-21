import Foundation
import Carbon.HIToolbox
import DexterityCore

/// Where the key engine's posts go (ADR-0048): keys decided later than the tap's callback (a timer, an end) and the ups of
/// held keys. **Input thread only**; nobody else posts the keys the engine holds (rule 5 of the ADR). The default
/// (`NoKeyPosting`) posts nothing, so a test or a probe never posts a real key; only `SystemKeyPosting` is real.
protocol KeyPosting: AnyObject {
    func post(_ events: [KeyEvent])
}

final class NoKeyPosting: KeyPosting {
    func post(_ events: [KeyEvent]) {}
}

/// Posts through `KeySender`, marked as Dexterity's own (rule 8).
final class SystemKeyPosting: KeyPosting {
    func post(_ events: [KeyEvent]) {
        for event in events { KeySender.post(event) }
    }
}

/// The key engine on the input thread (ADR-0048): a `KeyArbiter`, its timer and its ends. Everything here runs on the input
/// thread, the one that owns the key tap's run loop; the module reaches it with `performSync`.
///
/// The timer decides a waiting key when its time is up (it goes on as typed) and, while Dexterity holds a key down, looks every
/// `watchInterval` at Secure Input: macOS then hides keys from the tap, and a held key would never see its up.
final class KeyEngine {
    static let defaultWatchInterval: TimeInterval = 0.25

    struct Environment {
        /// Whether keys may wait: not paused, not asleep, no trigger being recorded, Dexterity not in front, the app
        /// switcher not holding Command. Snapshots only; returns fast.
        var mayWait: () -> Bool
        var secureInputIsOn: () -> Bool
        /// Seconds, monotonic: the clock of the events' times.
        var now: () -> TimeInterval
        /// How often a held key is checked against Secure Input.
        var watchInterval: TimeInterval = KeyEngine.defaultWatchInterval
    }

    private var arbiter = KeyArbiter()
    private let poster: KeyPosting
    private let environment: Environment
    private var timer: CFRunLoopTimer?
    private var timerLoop: CFRunLoop?
    /// When the held keys are next looked at (Secure Input, may keys wait). Set when a key becomes held and not moved by events,
    /// so typing cannot push it out; cleared when it ran or nothing is held.
    private var nextWatch: TimeInterval?
    /// How many times an end found anything to let go of or to forget (tests read it; never shown).
    private(set) var endsWithWork = 0

    init(poster: KeyPosting, environment: Environment) {
        self.poster = poster
        self.environment = environment
    }

    var isArmed: Bool { arbiter.isArmed }
    var isIdle: Bool { arbiter.isIdle }
    var heldCount: Int { arbiter.heldCodes.count }
    var waitingCount: Int { arbiter.waitingCount }
    var recognizerIDs: [String] { arbiter.recognizerIDs }

    /// Arms exactly these recognizers. A different list ends everything first (a reload that changes the armed set); the ids
    /// are compared in order, because order is precedence, so a recognizer's id must change when its parameters change. True if
    /// the set changed.
    @discardableResult
    func configure(_ recognizers: [any KeyRecognizer]) -> Bool {
        guard recognizers.map(\.id) != arbiter.recognizerIDs else { return false }
        let posts = arbiter.configure(recognizers)
        if !posts.isEmpty { endsWithWork += 1 }
        poster.post(posts)
        reschedule()
        return true
    }

    /// The one decision for an event of the key tap (callback). Replacements are posted by the tap through its proxy.
    func handle(_ event: KeyEvent) -> KeyDecision {
        let decision = arbiter.handle(event, canWait: environment.mayWait())
        reschedule()
        return decision
    }

    /// The timer. Secure Input on, or nothing may wait any more: an end. Otherwise what is due goes on as typed.
    func timerFired() {
        timer = nil
        if arbiter.isIdle {
            nextWatch = nil
            return
        }
        let now = environment.now()
        if let watch = nextWatch, now >= watch { nextWatch = nil }
        if environment.secureInputIsOn() || !environment.mayWait() {
            endAll()
            return
        }
        poster.post(arbiter.timeUp(now: now))
        reschedule()
    }

    /// Every way out ends here: lets every held key go (one up each, once) and forgets every waiting key. Safe to call at any
    /// time and any number of times.
    func endAll() {
        let posts = arbiter.endAll()
        if !posts.isEmpty { endsWithWork += 1 }
        poster.post(posts)
        reschedule()
    }

    /// Nothing is scheduled any more. The tap has stopped; call `endAll` first.
    func close() {
        cancelTimer()
    }

    // MARK: - Timer

    private func reschedule() {
        var next: TimeInterval?
        if let deadline = arbiter.deadline { next = deadline }
        if arbiter.heldCodes.isEmpty {
            nextWatch = nil
        } else {
            if nextWatch == nil { nextWatch = environment.now() + environment.watchInterval }
            if let watch = nextWatch { next = min(next ?? watch, watch) }
        }
        guard let next else {
            cancelTimer()
            return
        }
        cancelTimer()
        let delay = max(0, next - environment.now())
        let loop = CFRunLoopGetCurrent()
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { [weak self] _ in
            self?.timerFired()
        }
        CFRunLoopAddTimer(loop, timer, .defaultMode)
        self.timer = timer
        timerLoop = loop
    }

    private func cancelTimer() {
        if let timer {
            CFRunLoopTimerInvalidate(timer)
        }
        timer = nil
        timerLoop = nil
    }
}

/// Secure Input (password fields, "Secure Keyboard Entry"): macOS hides every key from every tap while it is on (ADR-0048).
enum SecureInput {
    static var isOn: Bool { IsSecureEventInputEnabled() }
}
