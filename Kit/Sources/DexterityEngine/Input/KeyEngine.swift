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
        /// The modifiers really down now (an end lets go with these, after a blind interval the last event is stale). nil: not
        /// known. The default reads nothing, so a test never reads the real keyboard; `live` reads the session's state.
        var modifierFlags: () -> KeyFlags? = { nil }
        /// A key that stays an ordinary key for this event (Super's key in an app where it is not used, #105): nothing waits for it,
        /// and what waits goes on as typed. Called for key-downs only, on the input thread; snapshots only. The default says no.
        var staysOrdinary: (KeyEvent) -> Bool = { _ in false }
        /// Whether a rule can run this trigger now (a double press, keys together; #106): not paused, a rule that applies in the
        /// app in front. A recognizer for a trigger no rule can run takes no part. Snapshots only. The default says no, so a
        /// test or a probe never takes a key for a rule that is not there.
        /// One snapshot of everything that decides whether a rule can run (paused, asleep, recording, the rules, the app in front,
        /// the approvals), taken once for each event or timer tick: the question "can a rule run this?" and the running of it
        /// both use it, so a key is never taken for a rule that then does not run (ADR-0051). Input thread.
        var triggerSession: () -> KeyTriggerSession = { KeyTriggerSession() }
        /// What the leader hint panel shows (#107, ADR-0052): called on the input thread whenever it changes (opened, a step further,
        /// closed, a key that matched nothing). Newest only on the way to main, with a number that only grows (`SequenceHintFeed`). The
        /// default shows nothing.
        var sequenceHint: (SequenceHintContent) -> Void = { _ in }
        /// How long ago the mouse was last used (#110, ADR-0055), asked once when a modifier pressed alone otherwise counts. The
        /// default knows nothing, so nothing fires.
        var pointerActivity: PointerActivityReading = NoPointerActivity()
        /// What began and ended of the mouse keys (#114), handed on at once; the receiver never blocks. The default does nothing.
        var mouse: ([MouseKeyChange]) -> Void = { _ in }
        /// Every end: nothing of the mouse stays on, whatever the arbiter still knew.
        var mouseEnd: () -> Void = {}
        /// The key of the layer switched on by a tap, when it changes (nil: none). Input thread.
        var layerSign: (UInt16?) -> Void = { _ in }
    }

    /// What a rule's trigger can do for one event of the key tap (#106). `canFire`: a rule would run it now. `fire`: runs that same
    /// rule (its actions are queued, never run here). Both read the same snapshot. The default: nothing can run.
    struct KeyTriggerSession {
        var canFire: (Trigger) -> Bool = { _ in false }
        var fire: (Trigger) -> Void = { _ in }
        /// The name of the rule that would run this trigger, for the leader hint (rule names only are ever shown there).
        var ruleName: (Trigger) -> String? = { _ in nil }
    }

    private var arbiter = KeyArbiter()
    private let poster: KeyPosting
    private let environment: Environment
    private var timer: CFRunLoopTimer?
    /// When the held keys are next looked at (Secure Input, may keys wait). Set when a key becomes held and not moved by events,
    /// so typing cannot push it out; cleared when it ran or nothing is held.
    private var nextWatch: TimeInterval?
    /// How many times an end found anything to let go of or to forget (tests read it; never shown).
    private(set) var endsWithWork = 0
    /// What the hint panel was last told (so only a change is published), and how many misses it has seen.
    private var shown: SequenceHintContent = .closed
    private var shownMisses = 0
    private var shownLayer: UInt16?
    /// Seconds before the modifier went down that still count as "with it": the tap's callback comes a moment after the key.
    static let pointerMargin: TimeInterval = 0.05

    /// How many times the timer ran (tests cap it: a timer that re-arms at the same time forever is a busy loop, not a wait).
    private(set) var timerFires = 0

    init(poster: KeyPosting, environment: Environment) {
        self.poster = poster
        self.environment = environment
        arbiter.canFire = Self.noRuleCanRun
        arbiter.modifierTapMayFire = { environment.mayTapModifier(downAt: $0) }
        arbiter.modifierTapKeyIsDown = { environment.pointerActivity.isKeyDown($0) }
    }

    /// Keys are held back or played again (a snippet being inserted): no modifier press under way counts (#110).
    func spoilModifierTaps() { arbiter.spoilModifierTaps() }

    var isArmed: Bool { arbiter.isArmed }
    var isIdle: Bool { arbiter.isIdle }
    var hasMouseWork: Bool { arbiter.hasMouseWork }
    var heldCount: Int { arbiter.heldCodes.count }
    /// The keys an end found taken from typing whose repeats stay swallowed (see `KeyArbiter.repeatGuard`); the module hands them to
    /// the next engine when it restarts, because the key may still be held.
    var repeatGuard: Set<UInt16> {
        get { arbiter.repeatGuard }
        set { arbiter.repeatGuard = newValue }
    }
    var waitingCount: Int { arbiter.waitingCount }
    var recognizerIDs: [String] { arbiter.recognizerIDs }

    /// Arms exactly these recognizers. A different list ends everything first (a reload that changes the armed set); the ids
    /// are compared in order, because order is precedence, so a recognizer's id must change when its parameters change. True if
    /// the set changed.
    @discardableResult
    func configure(_ recognizers: [any KeyRecognizer], watchers: [ModifierDoublePressWatcher] = [], sequences: SequenceSet = .none,
                   modifierTaps: [ModifierTapWatcher] = []) -> Bool {
        guard recognizers.map(\.id) + watchers.map(\.id) + modifierTaps.map(\.id) + sequences.ids != arbiter.recognizerIDs else { return false }
        let wasInSequence = arbiter.isInSequence
        let hadMouse = arbiter.hasMouseWork
        let posts = arbiter.configure(recognizers, watchers: watchers, sequences: sequences, modifierTaps: modifierTaps,
                                      flags: environment.modifierFlags())
        if !posts.isEmpty || wasInSequence || hadMouse { endsWithWork += 1 }
        publishMouse()
        if hadMouse, !arbiter.hasMouseWork { environment.mouseEnd() }
        poster.post(posts)
        publishSequence(nil)
        reschedule()
        onEnd?()
        return true
    }

    /// The one decision for an event of the key tap (callback). Replacements are posted by the tap through its proxy.
    func handle(_ event: KeyEvent) -> KeyDecision {
        let mayWait = environment.mayWait()
        // Keys may not wait any more: what waits is forgotten, never typed (it could be a Command-Q into the app switcher), and
        // what is held is let go, as the timer does. The ups are NOT posted here: they would go out at the HID tap, ahead of
        // this event's own way through the session tap. They are returned with the decision, so the tap proxy posts them and
        // the event in strict order. (A key-down re-posted this way no longer reaches the shortcut rules; acceptable, as keys
        // may not wait only while paused, asleep, recording a trigger, Dexterity in front or the app switcher holds Command.)
        var ended: [KeyEvent] = []
        var hadMouse = false
        if !mayWait, !arbiter.isIdle {
            let wasInSequence = arbiter.isInSequence
            hadMouse = arbiter.hasMouseWork
            ended = arbiter.endAll(flags: environment.modifierFlags())
            if !ended.isEmpty || wasInSequence || hadMouse { endsWithWork += 1 }
        }
        // A key that stays ordinary here is not a candidate for the recognizers; what waits before it keeps its own fate.
        let ordinary = mayWait && event.kind == .down && !event.isRepeat && environment.staysOrdinary(event)
        let session = environment.triggerSession()
        arbiter.canFire = session.canFire
        // No session is kept past its call: the snapshot it holds is let go as soon as the event is decided.
        defer { arbiter.canFire = Self.noRuleCanRun }
        let decision = arbiter.handle(event, canWait: mayWait, ordinaryDown: ordinary)
        publishMouse()
        if hadMouse { environment.mouseEnd() }
        runTriggers(session)
        publishSequence(session, closing: !mayWait)
        reschedule()
        guard !ended.isEmpty else { return decision }
        // The event no longer carries the modifiers the ends just let go.
        let released = ended.filter { $0.kind == .flagsChanged && $0.isDown == false }.map(\.code)
        func stripped(_ event: KeyEvent) -> KeyEvent {
            var event = event
            for code in released {
                // The user pressing that very modifier again: it goes down with its own bits.
                if event.kind == .flagsChanged, event.code == code, event.isDown == true { continue }
                event.flags = event.flags.releasing(modifierCode: code)
            }
            return event
        }
        switch decision {
        case .pass: return .replace(ended + [stripped(event).typed])
        case .swallow: return .replace(ended)
        case .replace(let events): return .replace(ended + events.map(stripped))
        case .passAfter(let events, let flags): return .passAfter(ended + events.map(stripped), flags: flags)
        }
    }

    /// The timer. Secure Input on, or nothing may wait any more: an end. Otherwise what is due goes on as typed.
    func timerFired() {
        timer = nil
        timerFires += 1
        if !needsWatch {
            nextWatch = nil
            return
        }
        let now = environment.now()
        if let watch = nextWatch, now >= watch { nextWatch = nil }
        if environment.secureInputIsOn() || !environment.mayWait() {
            endAll()
            return
        }
        let session = environment.triggerSession()
        arbiter.canFire = session.canFire
        defer { arbiter.canFire = Self.noRuleCanRun }
        poster.post(arbiter.timeUp(now: now))
        publishMouse()
        runTriggers(session)
        publishSequence(session)
        reschedule()
    }

    /// Told of every end (ADR-0054 point 2: what was typed before it counts no more).
    var onEnd: (() -> Void)?

    /// Every way out ends here: lets every held key go (one up each, once) and forgets every waiting key. Safe to call at any
    /// time and any number of times.
    func endAll() {
        arbiter.canFire = Self.noRuleCanRun
        let wasInSequence = arbiter.isInSequence
        let hadMouse = arbiter.hasMouseWork
        let posts = arbiter.endAll(flags: environment.modifierFlags())
        if !posts.isEmpty || wasInSequence || hadMouse { endsWithWork += 1 }
        publishMouse()
        environment.mouseEnd()
        poster.post(posts)
        publishSequence(nil)
        reschedule()
        onEnd?()
    }

    /// Nothing is scheduled any more. The tap has stopped; call `endAll` first.
    func close() {
        arbiter.canFire = Self.noRuleCanRun
        cancelTimer()
    }

    /// Hands on what began and ended of the mouse keys, and the sign's layer when it changed (#114).
    private func publishMouse() {
        let changes = arbiter.takeMouseChanges()
        if !changes.isEmpty { environment.mouse(changes) }
        if arbiter.switchedLayerCode != shownLayer {
            shownLayer = arbiter.switchedLayerCode
            environment.layerSign(shownLayer)
        }
    }

    /// Tells the hint panel what the leader sequence looks like now, only when it changed: opened or a step further (the keys that can
    /// follow, with the names of their rules from `session`), closed by any end, or a short notice for a key that matched nothing.
    private func publishSequence(_ session: KeyTriggerSession?, closing: Bool = false) {
        let step = arbiter.sequenceStep
        let misses = arbiter.sequenceMisses
        defer { shownMisses = misses }
        let content: SequenceHintContent
        if misses != shownMisses, step == nil {
            content = .noMatch
        } else if let step {
            // What is compared is what the panel shows (the rule names too), not only the step: another rule can take the same keys
            // when the front app changes, or a rule can be renamed.
            content = .make(step: step, name: session?.ruleName ?? { _ in nil })
        } else if shown == .noMatch, session != nil, !closing {
            // The notice closes itself in the panel; only an end (no session, or keys that may not wait) closes it sooner.
            return
        } else {
            content = .closed
        }
        guard content != shown || (content == .noMatch && misses != shownMisses) else { return }
        shown = content
        environment.sequenceHint(content)
    }

    /// What the arbiter's `canFire` is between calls: no rule can run, and nothing of a session is kept.
    private static let noRuleCanRun: (Trigger) -> Bool = { _ in false }

    /// The rules the matches and watchers asked to run (#106): once each, in order, on this thread.
    private func runTriggers(_ session: KeyTriggerSession) {
        for trigger in arbiter.takeTriggers() { session.fire(trigger) }
    }

    // MARK: - Timer

    /// Something is waiting, held, or will be swallowed or replaced at its up: Secure Input and `mayWait` are looked at.
    private var needsWatch: Bool { !arbiter.isIdle || arbiter.hasPendingUps }

    private func reschedule() {
        var next: TimeInterval?
        if let deadline = arbiter.deadline { next = deadline }
        if !needsWatch {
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
    }

    private func cancelTimer() {
        if let timer {
            CFRunLoopTimerInvalidate(timer)
        }
        timer = nil
    }
}

extension KeyEngine.Environment {
    /// Whether a modifier that went down at `downAt` may still count as pressed alone, as far as this thread can know: no click,
    /// other button, drag or scroll since (nor a button still down), and no Secure Input (macOS then hides the letters typed
    /// with it, so ⌘V would look like ⌘ alone). Unknown means no.
    func mayTapModifier(downAt: TimeInterval) -> Bool {
        guard !secureInputIsOn() else { return false }
        let elapsed = max(0, now() - downAt)
        guard let quiet = pointerActivity.secondsSinceActivity(), quiet.isFinite else { return false }
        return quiet > elapsed + KeyEngine.pointerMargin
    }
}

/// Secure Input (password fields, "Secure Keyboard Entry"): macOS hides every key from every tap while it is on (ADR-0048).
enum SecureInput {
    static var isOn: Bool { IsSecureEventInputEnabled() }
}

/// The modifiers down now, as the session's keyboard state says (live; tests pass a fake).
enum SessionModifierFlags {
    static func read() -> KeyFlags? {
        KeyFlags(rawValue: CGEventSource.flagsState(.combinedSessionState).rawValue)
    }
}
