import Foundation

/// How a recognizer of a multi-press key trigger sees the keys that wait (ADR-0048).
public enum KeyVerdict: Equatable, Sendable {
    /// Cannot match these keys any more (or never started): the first of them goes on as typed.
    case no
    /// Can still match if more keys come: the first key keeps waiting, for at most `maxWait`.
    case maybe
    case matched(KeyMatch)
}

/// What a recognizer made of the first `consumed` waiting events.
public struct KeyMatch: Equatable, Sendable {
    /// How many of the waiting events (from the first) the recognizer takes. They are never typed.
    public var consumed: Int
    /// Posted now in their place, in order. Downs without an up here are keys Dexterity now holds; the arbiter tracks them.
    public var output: [KeyEvent]
    /// Posted when the first key of the consumed ones that is still down comes up (the keys `output` left down).
    public var release: [KeyEvent]
    /// The modifiers this match holds for the user (Hyper, Super) while its first key is down, whether it put them down itself or
    /// found them down (the user's, or another holder's): every key typed meanwhile reaches the app with their flags
    /// (`KeyDecision.passAfter`), because the system does not know of them. Empty (the default): nothing is held and nothing added.
    /// When the key comes up the arbiter lets go of the modifiers it put down that no other holder still holds and the user does not
    /// hold (`release` is not used for such a match).
    public var carries: KeyFlags
    /// The triggers of rules this match runs (a double press, keys together, #106, ADR-0051). The arbiter hands them out once
    /// (`takeTriggers()`), when it takes the match; the engine runs them. Empty (the default): the match is only keys.
    public var triggers: [Trigger]
    /// A layer this match turns on while its first key is down (#107, ADR-0048, ADR-0050): every key that comes to be decided while
    /// the key is down and has an entry here is replaced by the entry's key (down, repeats and up), whatever happens to the layer
    /// key afterwards. nil (the default): no layer.
    public var layer: [UInt16: LayerKey]?
    /// A layer this match switches on, to stay until it is switched off (#114): no key is held for it.
    public var switchOn: LayerSwitch?

    public init(consumed: Int, output: [KeyEvent], release: [KeyEvent] = [], carries: KeyFlags = [], triggers: [Trigger] = [],
                layer: [UInt16: LayerKey]? = nil, switchOn: LayerSwitch? = nil) {
        self.switchOn = switchOn
        self.consumed = consumed
        self.output = output
        self.release = release
        self.carries = carries
        self.triggers = triggers
        self.layer = layer
    }

    public var carriesHeldModifiers: Bool { !carries.isEmpty }
}

/// A layer switched on by a tap of its key (#114).
public struct LayerSwitch: Equatable, Sendable {
    public var layer: [UInt16: LayerKey]
    /// It goes off by itself after this long without a key of it.
    public var offAfter: TimeInterval

    public init(layer: [UInt16: LayerKey], offAfter: TimeInterval) {
        self.layer = layer
        self.offAfter = offAfter
    }
}

/// What began and what ended of the mouse keys (#114), in order. The arbiter posts no mouse event itself. The flags are the
/// modifiers the events carry: what the user really holds and what Dexterity holds for him.
public enum MouseKeyChange: Equatable, Sendable {
    case began(MouseKeyTarget, flags: KeyFlags)
    case ended(MouseKeyTarget, flags: KeyFlags)
    /// The modifiers changed while a mouse key is on (a drag goes on with them).
    case modifiers(KeyFlags)
}

/// A trigger that is more than one press: tap-hold, a double press, keys together, a sequence (#105, #106). Pure: it
/// looks at the waiting keys and says what they are.
public protocol KeyRecognizer: Sendable {
    /// Names the recognizer in the armed set: two lists with the same ids in the same order are the same set, so an id MUST change
    /// when the recognizer's parameters change. Order is precedence. Never a key name.
    var id: String { get }
    /// The longest a key may wait for this recognizer, from the key's down. Each recognizer has its own time: when it is up the
    /// recognizer is out for that key, the others go on waiting. The arbiter caps it at 1 s.
    var maxWait: TimeInterval { get }
    /// `window`: the waiting events, oldest first; the first is always a key going down. Called for a down with nothing
    /// waiting too (a window of one event): `.no` there means the key is not this recognizer's and never waits for it.
    func evaluate(_ window: [KeyEvent]) -> KeyVerdict
    /// Asked when this recognizer's own time is up while it still says `.maybe` for the window (the arbiter has no clock the
    /// recognizer could read, the time is the arbiter's). A match here is taken as if the recognizer had said it then (a Hyper key
    /// held alone becomes the modifiers); nil (the default): the recognizer is out for that key, as before.
    func timedOut(_ window: [KeyEvent]) -> KeyMatch?
    /// The same two questions, told which modifiers other holders hold for the user right now (`KeyMatch.carries` of the matches
    /// the arbiter has taken and not yet let go). The events' flags are what the keyboard really showed: nobody's held modifiers are
    /// in them. Recognizers that put modifiers down read this; the defaults ignore it.
    func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict
    func timedOut(_ window: [KeyEvent], held: KeyFlags) -> KeyMatch?
    /// The trigger of the rule this recognizer exists for (a double press, keys together), nil for one that is a property of a
    /// key (Hyper, tap-hold). The arbiter leaves a recognizer out for a key while no rule can run that trigger now
    /// (`KeyArbiter.canFire`: another app in front, the rule off): nothing waits and nothing is taken for nothing.
    var trigger: Trigger? { get }
}

public extension KeyRecognizer {
    func timedOut(_ window: [KeyEvent]) -> KeyMatch? { nil }
    func evaluate(_ window: [KeyEvent], held: KeyFlags) -> KeyVerdict { evaluate(window) }
    func timedOut(_ window: [KeyEvent], held: KeyFlags) -> KeyMatch? { timedOut(window) }
    var trigger: Trigger? { nil }
}

/// The one decision for every key event (ADR-0048). Pure and replayed in tests, like `GestureArbiter`.
///
/// - A key waits undecided only while an armed recognizer whose own time is not up can still match it, so at most the longest
///   own time among them (capped at `maxWaitCap`). Keys typed meanwhile wait behind it, in order. `timeUp(now:)` decides what is
///   overdue: it goes on as typed. `deadline` says when to call it (the earliest time one of the recognizers still waiting runs
///   out). A complete match that an earlier recognizer's `.maybe` held back wins when the last of them runs out.
/// - A down's up follows its down: the fate of each key code is kept until its up, whatever the armed set does meanwhile.
///   `endAll()` forgets every fate (see there).
/// - Repeats of a waiting key are swallowed; after the decision they follow it.
/// - Keys the recognizers' output left down are tracked; `endAll()` lets them go and forgets every waiting key.
/// - Anything unexpected fails open: the key goes on.
///
/// Not thread safe: one owner, the input thread.
public struct KeyArbiter {
    public static let maxWaitCap: TimeInterval = 1.0
    /// More keys than this waiting means something is wrong: the oldest goes on as typed.
    static let maxQueued = 32
    /// A time that is up by less than this counts as up (floating point).
    static let slack: TimeInterval = 1e-9

    private enum Fate {
        case passed
        case swallowed
        case replaced(release: [KeyEvent])
        /// The key was turned into another by a layer (#107): its repeats and its up become that key's.
        case mapped(LayerKey)
        /// The key works the mouse (#114), for the layer of the key `owner`: nothing of it is typed; its up ends what it began.
        case mouse(MouseKeyTarget, owner: UInt16)
    }

    /// A layer switched on by a tap of its key (#114).
    private struct Switched {
        var code: UInt16
        var layer: [UInt16: LayerKey]
        var offAfter: TimeInterval
        /// When a key of the layer was last pressed, repeated or let go.
        var lastKey: TimeInterval
        /// The keys pressed through it that are still down.
        var down: Set<UInt16> = []
    }

    /// A switched-on layer whose key is held down stays at least this long: the up may have been lost, so not for ever.
    public static let heldKeyLimit: TimeInterval = 30

    /// A match that holds something for the user while its key is down: modifiers (Hyper, Super, tap-hold) and/or a layer.
    private struct Hold {
        var code: UInt16
        var flags: KeyFlags
        var layer: [UInt16: LayerKey]
    }

    /// A leader sequence that is on (#107, ADR-0052 part 2): the leader came, the keys typed after it that still lead somewhere, and
    /// when the last of them came (each key has `SequenceSet.timeout` from the one before).
    private struct SequenceMode {
        var leader: SequenceLeader
        var typed: [UInt16]
        var lastTime: TimeInterval
        /// The leader's modifiers the USER held when it came and has not let go of since (seen in the modifier changes and in the
        /// flags of every key). Only these, and the ones Hyper or Super still hold for him, count as "still held from the leader":
        /// a modifier let go and pressed again is a new one, and makes the next key a shortcut. Hyper's own end with its key.
        var userModifiers: ModifierKeys
    }

    private enum Evaluation {
        case matched(KeyMatch, index: Int, late: Bool)
        case waiting(until: TimeInterval)
        case no
    }

    private var recognizers: [any KeyRecognizer] = []
    /// Watchers see every real event and hold nothing back (a double press of a modifier key, #106, ADR-0051).
    private var watchers: [ModifierDoublePressWatcher] = []
    /// Observers of a modifier pressed alone (#110, ADR-0055). Like the watchers: they see real events and hold nothing back.
    private var taps: [ModifierTapWatcher] = []
    /// Asked once, when everything else of a modifier pressed alone matched: whether the mouse was quiet since it went down
    /// (`downAt`) and nothing else forbids it. The engine sets it; the default says no, so nothing fires that nobody checked.
    public var modifierTapMayFire: (_ downAt: TimeInterval) -> Bool = { _ in false }
    /// Whether the keyboard says a key is down (`ModifierTapWatcher.see`). The default says it is, so nothing fires unchecked.
    public var modifierTapKeyIsDown: (_ code: UInt16) -> Bool = { _ in true }
    /// Whether a rule can run this trigger now (the engine: not paused, a rule that applies in the app in front). A recognizer
    /// that exists for a trigger (`KeyRecognizer.trigger`) takes no part while this says no, so a key waits and is taken for a
    /// rule only when the rule would run. Snapshots only; the default says yes (tests).
    public var canFire: (Trigger) -> Bool = { _ in true }
    /// The triggers matches have asked to run since the last `takeTriggers()`.
    private var fired: [Trigger] = []
    private var fates: [UInt16: Fate] = [:]
    /// The keys an end found taken from typing (a mode took them, a layer mapped them, a recognizer swallowed or replaced them) that
    /// may still be held: their auto-REPEATS stay swallowed until the key's up or its next real press, so an end never makes a held
    /// key start typing (ADR-0052). Ups are not kept (an orphan up goes on as typed: a swallowed real up could be a stuck key), and it
    /// cannot go stale: a lost up is cleared by the next non-repeat press of the key.
    public var repeatGuard: Set<UInt16> = []
    // (Public so the module can carry it over a restart of the engine: a settings change stops and starts it, and the key is still held.)
    private var queue: [KeyEvent] = []
    /// Parallel to `queue`: the key is not a candidate for any recognizer when it is the first waiting (`handle(ordinaryDown:)`).
    private var queueOrdinary: [Bool] = []
    /// When the first waiting key's next recognizer runs out of time.
    private var nextExpiry: TimeInterval = 0
    /// Complete matches by recognizer index, kept while the front of the queue they consumed is unchanged (the queue only grows at
    /// its end; anything removed from the front clears them). A later key does not take a complete match away.
    private var remembered: [Int: (match: KeyMatch, late: Bool)] = [:]
    /// Keys the recognizers' output holds down, oldest first, with how they went down.
    private var held: [(code: UInt16, kind: KeyEvent.Kind, carried: Bool)] = []
    /// The matches that hold modifiers for the user, by the code of the key that is held down, with the modifiers they stand for.
    private var holds: [Hold] = []
    /// More downs of a holder's key while it holds (another keyboard sends the same key): swallowed and counted, so the LAST of
    /// their ups lets go. A key code has one hold and one fate whatever the keyboards do.
    private var extraDowns: [UInt16: Int] = [:]
    /// The modifier keys the user holds, from the real modifier changes seen (never from the system's state, which also has what
    /// Dexterity posted). Forgotten by every end: the tap may have been blind.
    private var userDown: Set<UInt16> = []
    /// The layer switched on by a tap, if one is (#114).
    private var switched: Switched?
    /// The mouse targets that are on, in the order they began, and what the engine has not taken yet (#114).
    private var mouseOn: [MouseKeyTarget] = []
    private var mouseChanges: [MouseKeyChange] = []
    private var mouseFlags: KeyFlags = []
    /// The flags of the newest real event without the key's own (Fn, keypad): the modifiers the user holds, also while the event
    /// that says so still waits.
    private var realModifiers: KeyFlags = []
    /// The modifier flags of the last real event seen, so the ups we post do not clear a modifier that is held.
    private var lastFlags: KeyFlags = []
    private var lastTime: TimeInterval = 0
    /// The leader sequences the rules ask for. The mode (`mode`) lives here, in the arbiter, pure and tested without the engine; it is
    /// not a recognizer's wait, so `maxWaitCap` is untouched. The keys it swallows have the fate `.swallowed` like any key the arbiter
    /// stops, so their ups are stopped too, also after the mode ended, and `endAll()` forgets them with every other fate.
    private var sequences = SequenceSet.none
    private var mode: SequenceMode?
    /// What can follow now, worked out while a rule snapshot (`canFire`) is at hand; nil when the mode is off.
    public private(set) var sequenceStep: SequenceStep?
    /// How many times a key ended the mode without matching anything (never which key). The engine shows a short notice for it.
    public private(set) var sequenceMisses = 0
    /// Tests only: told of every key down the mode takes (the leader and the keys after it), so a model can tell a key the mode took
    /// from a key that was lost. Never set in the app.
    var sequenceTookHook: ((KeyEvent) -> Void)?

    public init(recognizers: [any KeyRecognizer] = [], watchers: [ModifierDoublePressWatcher] = [], sequences: SequenceSet = .none,
                modifierTaps: [ModifierTapWatcher] = []) {
        self.recognizers = recognizers
        self.watchers = watchers
        self.sequences = sequences
        taps = modifierTaps
    }

    /// No modifier press under way counts (#110): keys are being held back and played again, so their times are not the user's.
    /// Nothing else is touched.
    public mutating func spoilModifierTaps() {
        for index in taps.indices { taps[index].spoil() }
    }

    public var isArmed: Bool { !recognizers.isEmpty || !watchers.isEmpty || !taps.isEmpty || !sequences.entries.isEmpty }
    /// Whether a leader sequence is on: the keys that follow are being matched, not typed.
    public var isInSequence: Bool { mode != nil }

    /// The triggers of the rules that matches and watchers asked to run, in order, once: the caller runs them (input thread).
    public mutating func takeTriggers() -> [Trigger] {
        defer { fired = [] }
        return fired
    }
    /// Whether anything is waiting, held down by Dexterity, or carried onto keys for the user (a hold that posted nothing because the
    /// modifier was already down still has to end).
    public var isIdle: Bool { queue.isEmpty && held.isEmpty && holds.isEmpty && mode == nil && switched == nil && mouseOn.isEmpty }
    /// The key of the layer that is switched on (#114), for the sign; nil when none is.
    public var switchedLayerCode: UInt16? { switched?.code }
    /// Whether a mouse key is on or a layer is switched on.
    public var hasMouseWork: Bool { switched != nil || !mouseOn.isEmpty }
    /// What began and ended of the mouse keys since the last call, in order, once.
    public mutating func takeMouseChanges() -> [MouseKeyChange] {
        defer { mouseChanges = [] }
        return mouseChanges
    }
    public var waitingCount: Int { queue.count }
    /// Codes of the keys Dexterity holds down now (never shown anywhere).
    public var heldCodes: [UInt16] { held.map(\.code) }
    /// The modifier flags Dexterity holds for the user (`KeyMatch.carries`, every holder's together): added to every key that goes
    /// on while they are down.
    public var heldModifierFlags: KeyFlags {
        var flags: KeyFlags = []
        for hold in holds { flags.formUnion(hold.flags) }
        return flags
    }

    /// The flags of the modifier keys Dexterity itself has put down and not let go.
    private var pressedFlags: KeyFlags {
        var flags: KeyFlags = []
        for key in held where key.kind == .flagsChanged {
            if let bits = KeyFlags.flags(forModifierCode: key.code) { flags.formUnion(bits) }
        }
        return flags
    }

    /// `event` as it goes on while modifiers are held for the user: a key's down or up with their flags. A modifier change never:
    /// its own flags say whether it is down.
    private func carrying(_ event: KeyEvent) -> KeyEvent {
        guard event.kind != .flagsChanged else { return event }
        var event = event.typed
        let extra = heldModifierFlags
        guard !extra.isEmpty else { return event }
        event.flags.formUnion(extra)
        return event
    }

    private mutating func dropWaiting(_ count: Int = 1) {
        queue.removeFirst(count)
        queueOrdinary.removeFirst(min(count, queueOrdinary.count))
    }

    /// The armed ids, in order (order is precedence).
    /// Whether a real key has a fate other than "goes on": its up is swallowed or replaced when it comes, so a blind interval
    /// (Secure Input, sleep) must be watched for, as for a held key.
    public var hasPendingUps: Bool {
        fates.values.contains { if case .passed = $0 { return false } else { return true } }
    }
    public var recognizerIDs: [String] { recognizers.map(\.id) + watchers.map(\.id) + taps.map(\.id) + sequences.ids }

    /// When `timeUp(now:)` has work: the earliest time a recognizer still waiting runs out of time, or a leader sequence runs out of
    /// time for its next key. nil: nothing waits.
    public var deadline: TimeInterval? {
        var times: [TimeInterval] = []
        if !queue.isEmpty { times.append(nextExpiry) }
        if let mode { times.append(mode.lastTime + sequences.timeout) }
        if let switched { times.append(expiry(of: switched)) }
        return times.min()
    }

    /// Replaces the armed set. Ends everything first (`endAll(flags:)`): what to post is returned.
    public mutating func configure(_ recognizers: [any KeyRecognizer], watchers: [ModifierDoublePressWatcher] = [],
                                   sequences: SequenceSet = .none, modifierTaps: [ModifierTapWatcher] = [],
                                   flags: KeyFlags? = nil) -> [KeyEvent] {
        let posts = endAll(flags: flags)
        self.recognizers = recognizers
        self.watchers = watchers
        taps = modifierTaps
        self.sequences = sequences
        // Nothing armed: the key tap goes back to key-downs only and no longer sees repeats or ups, so a guard could never end by them.
        if !isArmed { repeatGuard = [] }
        return posts
    }

    /// The one decision for `event`. `canWait` false (paused, asleep, Dexterity in front, …): nothing waits; what waited goes on
    /// as typed and this key too (fail open), but ups still follow their downs.
    /// `ordinaryDown`: this key down is not a candidate for the recognizers when it comes to be the first of the waiting keys (Super's
    /// key in an app where it stays an ordinary key). Only this key: keys waiting before it keep their fate and may still match it as
    /// the key that follows them (Hyper held, then that key).
    public mutating func handle(_ event: KeyEvent, canWait: Bool = true, ordinaryDown: Bool = false) -> KeyDecision {
        // The flags of events are what the keyboard really showed: the modifiers Dexterity holds for the user are added to a key
        // only at the moment it goes on (`carrying`), after everything that waited before it was decided.
        lastTime = event.time
        defer { lastFlags = event.flags }
        realModifiers = event.kind == .flagsChanged ? event.flags : event.flags.subtracting(KeyFlags.keyOwnFlags(of: event.code))
        // The guard ends with the key's up or its next real press; only a repeat of a guarded key is held back.
        if !repeatGuard.isEmpty, event.kind != .flagsChanged, !(event.kind == .down && event.isRepeat) { repeatGuard.remove(event.code) }
        // The keyboard says what is up: a modifier whose bit is missing from a real event's flags is not held (a blind interval may
        // have hidden its up), whatever was recorded before.
        for code in userDown where !Self.showsDown(code, in: event.flags) { userDown.remove(code) }
        if event.kind == .flagsChanged, KeyFlags.deviceBit(forModifierCode: event.code) != nil, let down = event.isDown {
            if down { userDown.insert(event.code) } else { userDown.remove(event.code) }
        }
        // Watchers see what the keyboard really did, never what was decided; and only while keys may wait (not paused, not asleep…).
        // A watcher whose rule cannot run now (another app in front, the rule off) sees nothing and starts over: a press made where
        // the rule does not work never counts towards a double press where it does.
        for index in watchers.indices {
            if canWait, canFire(watchers[index].trigger) {
                fired += watchers[index].see(event)
            } else {
                watchers[index].reset()
            }
        }
        // A leader sequence whose time is up, or that no rule can finish any more, or that may not go on, is over before this event is
        // looked at: the event is then decided as if it had never been on.
        validateSequence(at: event.time, canWait: canWait)
        validateSwitched(at: event.time, canWait: canWait)
        // A modifier pressed alone: seen in the same way. Whatever Dexterity holds for the user (Hyper, Super, tap-hold, a layer,
        // a leader sequence, a mouse key) means the key is not alone. The mouse is asked about last, and only when all else matched.
        let dexterityHolds = !holds.isEmpty || !held.isEmpty || mode != nil || !mouseOn.isEmpty
        for index in taps.indices {
            if canWait, canFire(taps[index].trigger) {
                if let downAt = taps[index].see(event, dexterityHolds: dexterityHolds, isStillDown: modifierTapKeyIsDown),
                   modifierTapMayFire(downAt) {
                    fired.append(taps[index].trigger)
                }
            } else {
                taps[index].reset()
            }
        }
        var out = drain(now: event.time, canWait: canWait)
        // A drag goes on with the modifiers as they are now.
        defer { noteModifiers() }
        if event.isRepeat, event.kind == .down {
            let waiting = queue.contains { $0.code == event.code && $0.isDown == true }
            let swallow: Bool
            if waiting {
                swallow = true
            } else {
                switch fates[event.code] {
                case nil: swallow = repeatGuard.contains(event.code)
                case .passed?: swallow = false
                case .swallowed?, .replaced?: swallow = true
                case .mouse?:
                    // A mouse key does nothing more when it repeats; it keeps a switched-on layer on.
                    noteSwitchedKey(event)
                    swallow = true
                case .mapped(let key)?:
                    noteSwitchedKey(event)
                    // The layer's key repeats as the key it was turned into (arrows keep going while the key is held).
                    // A repeat can put the target down again after it came up early (another key let go of it): so it is a key we hold.
                    let repeated = mappedEvents(key, source: event.code, kind: .down, isRepeat: true, time: event.time, real: event.flags)
                    noteHeld(repeated)
                    out += repeated
                    return decision(out, current: event, passes: false)
                }
            }
            return decision(out, current: event, passes: !swallow)
        }
        queue.append(event)
        queueOrdinary.append(ordinaryDown && event.kind == .down)
        out += drain(now: event.time, canWait: canWait)
        // What is left in the queue ends with this event: it waits.
        if !queue.isEmpty { return decision(out, current: event, passes: false) }
        return decisionAfterDrain(out, current: event)
    }

    /// Decides every waiting key whose time is up (as typed, or a match that was complete). What to post, in order.
    public mutating func timeUp(now: TimeInterval) -> [KeyEvent] {
        lastTime = max(lastTime, now)
        validateSequence(at: now, canWait: true)
        validateSwitched(at: now, canWait: true)
        // A modifier that waited, or one Dexterity holds from now on, goes with a drag too.
        defer { noteModifiers() }
        return drain(now: now, canWait: true)
    }

    /// Lets every key Dexterity holds go (an up for each, once, keeping the modifiers still held), forgets every waiting key
    /// (none is typed later) and **forgets every fate**: after an end the keys that come up later go on as typed. The ups of
    /// keys typed before the wait are posted here first, so none stays down. An orphan up is harmless; a swallowed real up
    /// would be a stuck key, because the tap may have been blind meanwhile (Secure Input, sleep, disarmed). `current`: the
    /// modifiers that are really down now (the caller reads them; after a blind interval what the last event showed may be
    /// stale); without it the last event's flags are used. Never fails.
    public mutating func endAll(flags current: KeyFlags? = nil) -> [KeyEvent] {
        var out: [KeyEvent] = []
        let waiting = queue
        queue = []
        queueOrdinary = []
        remembered = [:]
        userDown = []
        for index in watchers.indices { watchers[index].reset() }
        for index in taps.indices { taps[index].reset() }
        let real = current ?? lastFlags
        realModifiers = real
        var flags = real.union(pressedFlags)
        for event in waiting {
            switch event.isDown {
            case true?: fates[event.code] = .swallowed
            case false?:
                // Each release keeps the modifiers still down and drops the ones let go just before it in this end.
                let posts = decideUp(event, flags: flags)
                for post in posts where post.kind == .flagsChanged && post.isDown == false {
                    flags = flags.releasing(modifierCode: post.code)
                }
                out += posts
            case nil: out.append(event)
            }
        }
        // The last one put down is the first let go, as a keyboard's modifiers are.
        for key in held.reversed() {
            if key.kind == .flagsChanged {
                // Every end lets go of all Dexterity put down, even a modifier the user seemed to hold (the tap may have been blind).
                flags = flags.releasing(modifierCode: key.code)
                out.append(KeyEvent(code: key.code, kind: .flagsChanged, flags: flags, time: lastTime))
            } else {
                out.append(KeyEvent(code: key.code, kind: .up, flags: flags, time: lastTime))
            }
        }
        held = []
        holds = []
        mode = nil
        sequenceStep = nil
        switched = nil
        // Which keys were taken from typing: a repeat of one must not start typing now that nothing remembers it.
        for (code, fate) in fates {
            if case .passed = fate { continue }
            repeatGuard.insert(code)
        }
        fates = [:]
        // No key holds anything any more: every mouse key that was on ends.
        syncMouse()
        // The waiting ups above are decided with the counts still there; only now are they forgotten.
        extraDowns = [:]
        nextExpiry = 0
        return out
    }

    private static func showsDown(_ code: UInt16, in flags: KeyFlags) -> Bool {
        guard let bit = KeyFlags.deviceBit(forModifierCode: code) else { return false }
        return flags.rawValue & bit != 0
    }

    // MARK: - Deciding

    /// What the tap answers for `current`, given everything to post (which includes `current` when it went on as typed).
    private func decisionAfterDrain(_ out: [KeyEvent], current: KeyEvent) -> KeyDecision {
        if out.isEmpty { return .swallow }
        let extra = heldModifierFlags
        // Modifiers held for the user: the event itself goes on (the rules still see it), with their flags.
        if current.kind != .flagsChanged, !extra.isEmpty, let last = out.last, last == carrying(current) { return .passAfter(Array(out.dropLast()), flags: extra) }
        if out.count == 1, out[0] == current { return .pass }
        return .replace(out)
    }

    private func decision(_ out: [KeyEvent], current: KeyEvent, passes: Bool) -> KeyDecision {
        let extra = heldModifierFlags
        if passes, !extra.isEmpty, current.kind != .flagsChanged { return .passAfter(out, flags: extra) }
        if out.isEmpty { return passes ? .pass : .swallow }
        return .replace(passes ? out + [current.typed] : out)
    }

    /// What the waiting window is. A recognizer whose own time is up is out (its `.maybe` and a new match count for nothing), the
    /// others go on. A match by recognizer `j` is held back only by a recognizer with a smaller index that is still within its
    /// time and says `.maybe`; of all matches (new ones and remembered ones) the smallest index wins.
    private mutating func evaluate(now: TimeInterval, canWait: Bool) -> Evaluation {
        guard canWait, let head = queue.first, head.isDown == true, queueOrdinary.first != true else { return .no }
        let heldNow = heldModifierFlags
        var maybes: [(index: Int, expiry: TimeInterval)] = []
        for (index, recognizer) in recognizers.enumerated() {
            // A recognizer for a rule's trigger is out while no rule would run it (another app in front, the rule off).
            if let trigger = recognizer.trigger, !canFire(trigger) { continue }
            let expiry = head.time + min(max(recognizer.maxWait, 0), Self.maxWaitCap)
            let alive = now < expiry - Self.slack
            switch recognizer.evaluate(queue, held: heldNow) {
            case .no: break
            case .maybe:
                if alive {
                    maybes.append((index, expiry))
                } else if let late = recognizer.timedOut(queue, held: heldNow) {
                    remembered[index] = (late, true)
                }
            case .matched(let match):
                // A recognizer that never waits (time 0) may match on the down itself.
                // A recognizer that never waits matches on the down itself, also when that down waited behind another key, but
                // only for that one key (`consumed == 1`): it never takes keys that came later.
                let instant = recognizer.maxWait <= 0 && (now <= head.time + Self.slack || match.consumed == 1)
                if alive || instant { remembered[index] = (match, false) }
            }
        }
        // A match remembered while a smaller recognizer still waited is committed in a later call: it runs a rule only if the rule can
        // run now, in this call (the engine runs it from this call's snapshot), else it is forgotten and the keys go on as typed.
        for (index, kept) in remembered where kept.match.triggers.contains(where: { !canFire($0) }) { remembered[index] = nil }
        if let winner = remembered.keys.min(), let kept = remembered[winner] {
            if !maybes.contains(where: { $0.index < winner }) {
                remembered = [:]
                return .matched(kept.match, index: winner, late: kept.late)
            }
        }
        if let soonest = maybes.map(\.expiry).min() { return .waiting(until: soonest) }
        return .no
    }

    private mutating func drain(now: TimeInterval, canWait: Bool) -> [KeyEvent] {
        var out: [KeyEvent] = []
        while let head = queue.first {
            // A sequence that ran out of time (or cannot go on) before this key came is over: the key is decided outside it.
            validateSequence(at: head.time, canWait: canWait)
            validateSwitched(at: head.time, canWait: canWait)
            // The leader's modifiers the user still holds are the ones the real flags still show: any event's, a key's up too (the
            // modifier's own up may have been missed).
            if mode != nil { mode?.userModifiers.formIntersection(head.flags.modifierKeys) }
            // A modifier change is never part of a sequence: it goes on and never ends it.
            if mode != nil, head.kind == .flagsChanged, head.isDown == true {
                // Never an open fate overwritten (a holder's hold would be orphaned): a key that holds modifiers is counted as
                // everywhere, any other open press is closed first.
                if holds.contains(where: { $0.code == head.code && !$0.flags.isEmpty }) {
                    dropWaiting()
                    remembered = [:]
                    extraDowns[head.code, default: 0] += 1
                    continue
                }
                out += closeOpenPress(head)
                typed(head, out: &out)
                continue
            }
            guard head.isDown == true else {
                // An up (or a modifier change we do not know) never waits: it follows its down.
                dropWaiting()
                remembered = [:]
                if head.isDown == false { out += decideUp(head) } else { out.append(head) }
                continue
            }
            // A key that holds modifiers (Hyper, Super, a tap-hold key) pressed again on another keyboard: counted, the LAST up lets go
            // (ADR-0050 point 7). A layer key is not counted (ADR-0052 point 3): an up that never came would leave its layer on, and
            // the keys it maps useless, whatever the user pressed.
            if head.kind == .down, !head.isRepeat, holds.contains(where: { $0.code == head.code && !$0.flags.isEmpty }) {
                dropWaiting()
                remembered = [:]
                extraDowns[head.code, default: 0] += 1
                continue
            }
            // **A new press closes the old one first.** A code that still has a fate that its up was to settle (turned into another key,
            // swallowed, replaced) when it is pressed again: the old press is let go with exactly what its up would have posted, and
            // this one is decided like any fresh press. Nothing is counted, so an up that never came heals at the next press, and the
            // other keyboard's up that comes later finds no fate and goes on as typed (an orphan up is harmless).
            if head.kind == .down, !head.isRepeat { out += closeOpenPress(head) }
            // A leader sequence is on: this key is matched, never typed (its up is stopped too). Or this key is a leader and starts one.
            if head.kind == .down, !head.isRepeat {
                if mode != nil {
                    sequenceKey(head, out: &out)
                    continue
                }
                // While a layer is held and maps this physical key, the layer wins: no sequence starts (as for chords and double
                // presses, ADR-0052 part 1 point 5). Inside a mode that is already on, keys are matched by the physical key.
                if canWait, queueOrdinary.first != true, layerKey(for: head.code) == nil,
                   startSequence(with: head, now: now, out: &out) { continue }
            }
            // A switched-on layer goes off by its own key or Escape, and that key is swallowed with its up (#114).
            if canWait, head.kind == .down, !head.isRepeat, leavesSwitchedLayer(head) {
                dropWaiting()
                remembered = [:]
                out += closeTypedPress(head)
                fates[head.code] = .swallowed
                endSwitched()
                continue
            }
            // A layer is on (its key is down, or it was switched on): the key it maps is turned into the other key, at once, in its
            // place in the queue. What else the key had (a stale "typed" record) changes nothing but where its old up goes.
            if canWait, head.kind == .down, !head.isRepeat, let entry = layerEntry(for: head.code) {
                let (key, owner) = entry
                dropWaiting()
                remembered = [:]
                out += closeTypedPress(head)
                noteSwitchedKey(head, pressedThrough: owner)
                if let target = key.mouse {
                    fates[head.code] = .mouse(target, owner: owner)
                    if !mouseOn.contains(target) {
                        mouseOn.append(target)
                        var flags = head.flags
                        var own = KeyFlags.keyOwnFlags(of: head.code)
                        if userDown.contains(63) { own.subtract(.function) }
                        flags.subtract(own)
                        mouseFlags = Self.mouseFlags(of: flags.union(pressedFlags).union(heldModifierFlags))
                        mouseChanges.append(.began(target, flags: mouseFlags))
                    }
                    continue
                }
                fates[head.code] = .mapped(key)
                // The target is put down by every key that turns into it, and let go by every one: it may come up early while another
                // key still maps to it (harmless), a repeat puts it down again, and whatever is down is in `held`.
                let posts = mappedEvents(key, source: head.code, kind: .down, isRepeat: false, time: head.time, real: head.flags)
                noteHeld(posts.filter { $0.kind != .flagsChanged })
                out += posts
                continue
            }
            if queue.count > Self.maxQueued {
                typed(head, out: &out)
                continue
            }
            switch evaluate(now: now, canWait: canWait) {
            case .matched(let match, let index, let late):
                if apply(match, from: index, late: late, out: &out) { continue }
                typed(head, out: &out)
            case .waiting(let until):
                nextExpiry = until
                return out
            case .no:
                typed(head, out: &out)
            }
        }
        nextExpiry = 0
        return out
    }

    // MARK: - Leader sequences (#107, ADR-0052 part 2)

    /// The sequences that can still run: the ones that begin with the leader and the keys typed so far and whose rule would run now.
    private func sequenceCandidates(_ mode: SequenceMode) -> [SequenceEntry] {
        sequences.entries.filter { entry in
            entry.leader == mode.leader && entry.keys.count > mode.typed.count && entry.keys.starts(with: mode.typed) && canFire(entry.trigger)
        }
    }

    /// What can follow the keys typed so far. A key that completes a sequence says so (the shorter sequence runs at once, so a longer
    /// one that begins with it can never run); a key that leads on counts the rules below it.
    private func step(for mode: SequenceMode) -> SequenceStep {
        let next = mode.typed.count
        var complete: [UInt16: Trigger] = [:]
        var below: [UInt16: Set<Trigger>] = [:]
        for entry in sequenceCandidates(mode) {
            let code = entry.keys[next]
            if entry.keys.count == next + 1 { complete[code] = complete[code] ?? entry.trigger } else { below[code, default: []].insert(entry.trigger) }
        }
        var options = complete.map { SequenceStep.Option(code: $0.key, trigger: $0.value, below: 0) }
        for (code, triggers) in below where complete[code] == nil { options.append(.init(code: code, trigger: nil, below: triggers.count)) }
        options.sort { $0.code < $1.code }
        return SequenceStep(leader: mode.leader, typed: mode.typed, options: options)
    }

    private mutating func endSequence() {
        mode = nil
        sequenceStep = nil
    }

    /// Ends the mode when its time is up (each key has `SequenceSet.timeout` from the one before), when no rule that can run now
    /// has the keys typed so far (another app came to the front, a rule was turned off), or when keys may not wait (paused, asleep,
    /// Dexterity in front, ...). Nothing is typed: the keys it took stay taken. Otherwise it only refreshes what can follow.
    private mutating func validateSequence(at time: TimeInterval, canWait: Bool) {
        guard let current = mode else { return }
        if !canWait || time >= current.lastTime + sequences.timeout - Self.slack || sequenceCandidates(current).isEmpty {
            endSequence()
        } else {
            sequenceStep = step(for: current)
        }
    }

    /// A key down while a sequence is on. Escape leaves it; a key that leads on goes one step further; a key that completes a sequence
    /// runs its rule and leaves; any other key leaves with a notice. The key is never typed: its fate is `.swallowed` (up and repeats too).
    /// Letters ignore the modifiers still held from the leader (Hyper held through the whole sequence) and Shift; Control, Option or
    /// Command newly held make a key a shortcut, which matches nothing.
    private mutating func sequenceKey(_ head: KeyEvent, out: inout [KeyEvent]) {
        dropWaiting()
        remembered = [:]
        out += closeTypedPress(head)
        fates[head.code] = .swallowed
        sequenceTookHook?(head)
        guard var current = mode else { return }
        if head.code == KeyCodes.escapeCode {
            endSequence()
            return
        }
        // "Still held from the leader": what the user holds of it (flags of this very key too) and what Hyper or Super hold for him
        // now. A leader modifier let go and pressed anew is not among them: Hyper + W, let go of everything, then ⌘Q is a shortcut.
        current.userModifiers.formIntersection(head.flags.modifierKeys)
        mode = current
        let fromLeader = current.userModifiers.union(heldModifierFlags.modifierKeys.intersection(current.leader.modifiers))
        let extra = head.flags.union(heldModifierFlags).modifierKeys.subtracting(fromLeader)
        let candidates = sequenceCandidates(current)
        let next = extra.isDisjoint(with: [.ctrl, .opt, .cmd])
            ? candidates.filter { $0.keys[current.typed.count] == head.code } : []
        if let done = next.first(where: { $0.keys.count == current.typed.count + 1 }) {
            fired.append(done.trigger)
            endSequence()
        } else if !next.isEmpty {
            current.typed.append(head.code)
            current.lastTime = max(current.lastTime, head.time)
            mode = current
            sequenceStep = step(for: current)
        } else {
            endSequence()
            sequenceMisses += 1
        }
    }

    /// `head` is a leader of a sequence that a rule can run now: the key is swallowed (its up too) and the mode starts.
    /// A leader that waited behind another key and is decided late (`now`) starts its time when it is decided, not when it was pressed:
    /// the other choice (typing it late) would type a key the user meant as a leader, and a mode already over would swallow it for
    /// nothing. Its hint opens only now, so the first key has its full time.
    private mutating func startSequence(with head: KeyEvent, now: TimeInterval, out: inout [KeyEvent]) -> Bool {
        guard !sequences.entries.isEmpty else { return false }
        let modifiers = head.flags.union(heldModifierFlags).modifierKeys
        let leader = SequenceLeader(code: head.code, modifiers: modifiers)
        let started = SequenceMode(leader: leader, typed: [], lastTime: max(head.time, now),
                                   userModifiers: head.flags.modifierKeys.intersection(leader.modifiers))
        guard !sequenceCandidates(started).isEmpty else { return false }
        // ADR-0052 part 2 point 1: a combination a rule already uses as a shortcut is not taken for a leader. `canFire` is the session's
        // one snapshot (enabled, approved, in the front app, not paused): where that shortcut cannot run, the leader starts.
        let shortcut = Trigger.keyboardShortcut(combo: KeyCombo(key: KeyCodes.name(for: head.code), modifiers: modifiers.modifiers)).canonical
        if canFire(shortcut) { return false }
        dropWaiting()
        remembered = [:]
        out += closeTypedPress(head)
        fates[head.code] = .swallowed
        sequenceTookHook?(head)
        mode = started
        sequenceStep = step(for: started)
        return true
    }

    private mutating func typed(_ head: KeyEvent, out: inout [KeyEvent]) {
        dropWaiting()
        remembered = [:]
        fates[head.code] = .passed
        out.append(carrying(head))
    }

    /// An up goes the way its down went; an up with no known down (the key was down before the engine looked) goes on.
    private mutating func decideUp(_ event: KeyEvent, flags current: KeyFlags? = nil) -> [KeyEvent] {
        noteSwitchedKey(event)
        // The up of another keyboard's press of a key that holds: only the last one lets go.
        if event.kind == .up, let extra = extraDowns[event.code], extra > 0, holds.contains(where: { $0.code == event.code }) {
            extraDowns[event.code] = extra == 1 ? nil : extra - 1
            return []
        }
        let fate = fates.removeValue(forKey: event.code)
        switch fate {
        case nil, .passed?:
            return [carrying(event)]
        case .swallowed?:
            return []
        case .mouse?:
            syncMouse()
            return []
        case .mapped(let key)?:
            let posts = mappedEvents(key, source: event.code, kind: .up, isRepeat: false, time: event.time, real: current ?? event.flags)
            noteHeld(posts.filter { $0.kind != .flagsChanged })
            return posts
        case .replaced(let release)?:
            if let index = holds.firstIndex(where: { $0.code == event.code }) {
                return releaseHold(at: index, by: event, flags: current, userHolds: userDown)
            }
            // The release as it is now: this up's time, and its modifiers minus the one let go (a Shift pressed meanwhile stays).
            var flags = (current ?? event.flags).union(pressedFlags)
            let posts: [KeyEvent] = release.map { planned in
                guard planned.isDown == false else { return planned }
                var post = planned
                post.time = event.time
                if planned.kind == .flagsChanged { flags = flags.releasing(modifierCode: planned.code) }
                post.flags = flags
                return post
            }
            noteHeld(posts)
            return posts
        }
    }

    /// What the up of a press that is still open would post, when the same key is pressed again before it came: nothing for a key
    /// that was typed (its up went on as typed, or never came), the mapped key's up, the release of a replaced key. The fate is gone
    /// afterwards.
    private mutating func closeOpenPress(_ down: KeyEvent) -> [KeyEvent] {
        guard let fate = fates[down.code] else { return [] }
        if case .passed = fate { return [] }
        extraDowns[down.code] = nil
        return decideUp(KeyEvent(code: down.code, kind: .up, flags: down.flags, time: down.time))
    }

    /// The one place for a key that is about to be TAKEN from typing (a layer maps it, a leader or a sequence key swallows it, a
    /// recognizer consumes it): the press of it that went on as typed and whose up never came is let go with an up first, or the
    /// app would hold the key down for good. (`closeOpenPress` settles every other kind of open press.) The fate is cleared.
    private mutating func closeTypedPress(_ down: KeyEvent) -> [KeyEvent] {
        // Only a key: a modifier typed and never let go is not made up with an up of the wrong kind.
        guard down.kind == .down, case .passed? = fates[down.code] else { return [] }
        fates[down.code] = nil
        return [carrying(KeyEvent(code: down.code, kind: .up, flags: down.flags, time: down.time))]
    }

    /// What a layer that is on turns `code` into: the first hold whose layer has an entry for it, else the switched-on layer.
    private func layerKey(for code: UInt16) -> LayerKey? { layerEntry(for: code)?.key }

    private func layerEntry(for code: UInt16) -> (key: LayerKey, owner: UInt16)? {
        for hold in holds { if let key = hold.layer[code] { return (key, hold.code) } }
        if let switched, let key = switched.layer[code] { return (key, switched.code) }
        return nil
    }

    // MARK: - A switched-on layer and the mouse keys (#114)

    /// The layer's own key (not as a shortcut with the user's Command, Control or Option; Caps Lock always), or Escape without
    /// those, unless a held layer maps it.
    private func leavesSwitchedLayer(_ head: KeyEvent) -> Bool {
        guard let switched else { return false }
        let isShortcut = KeyPressGuard.isShortcut(head.flags.subtracting(heldModifierFlags))
        if head.code == switched.code { return head.code == HyperKeyChoice.capsLock.eventCode || !isShortcut }
        return head.code == KeyCodes.escapeCode && !isShortcut && !holds.contains { $0.layer[head.code] != nil }
    }

    private func expiry(of switched: Switched) -> TimeInterval {
        switched.lastKey + (switched.down.isEmpty ? switched.offAfter : max(switched.offAfter, Self.heldKeyLimit))
    }

    /// Goes off when its time without a key is up, and when keys may not wait.
    private mutating func validateSwitched(at time: TimeInterval, canWait: Bool) {
        guard let switched else { return }
        if !canWait || time >= expiry(of: switched) - Self.slack { endSwitched() }
    }

    /// A key of the switched-on layer was pressed (`pressedThrough` its owner), repeated or let go.
    private mutating func noteSwitchedKey(_ event: KeyEvent, pressedThrough owner: UInt16? = nil) {
        guard var current = switched else { return }
        if event.kind == .down, !event.isRepeat {
            guard owner == current.code else { return }
            current.down.insert(event.code)
        } else if event.kind == .up {
            guard current.down.remove(event.code) != nil else { return }
        } else if !current.down.contains(event.code) {
            return
        }
        current.lastKey = max(current.lastKey, event.time)
        switched = current
    }

    /// The switched-on layer goes off: its mouse keys end at once (their keys, still down, stay swallowed). A key it turned into
    /// another key stays until its own up, as for a held layer.
    private mutating func endSwitched() {
        guard let ending = switched else { return }
        switched = nil
        endMouseKeys(of: ending.code)
    }

    private mutating func endMouseKeys(of owner: UInt16) {
        for (code, fate) in fates {
            if case .mouse(_, owner) = fate { fates[code] = .swallowed }
        }
        syncMouse()
    }

    /// Ends every mouse target no key asks for any more (the same target from two keys stays on until the last is up).
    private mutating func syncMouse() {
        guard !mouseOn.isEmpty else { return }
        var wanted: Set<MouseKeyTarget> = []
        for fate in fates.values { if case .mouse(let target, _) = fate { wanted.insert(target) } }
        // A button goes up with the modifiers as they are now, not as they were at the last event.
        if mouseOn.contains(where: { !wanted.contains($0) }) { mouseFlags = currentMouseFlags }
        for target in mouseOn.reversed() where !wanted.contains(target) {
            mouseChanges.append(.ended(target, flags: mouseFlags))
        }
        mouseOn.removeAll { !wanted.contains($0) }
    }

    /// Only the modifier keys: not Fn or the keypad flag, which the key itself carried.
    private static func mouseFlags(of flags: KeyFlags) -> KeyFlags { flags.subtracting([.function, .numericPad]) }

    private var currentMouseFlags: KeyFlags { Self.mouseFlags(of: realModifiers.union(pressedFlags).union(heldModifierFlags)) }

    private mutating func noteModifiers() {
        guard !mouseOn.isEmpty else { return }
        let flags = currentMouseFlags
        guard flags != mouseFlags else { return }
        mouseFlags = flags
        mouseChanges.append(.modifiers(flags))
    }

    /// The key a layer turns a key into, as it goes out. The DOWN has the output's modifiers go down just before it and up just after
    /// it, **in the same post**, so nothing about the modifiers is ever left down (a held modifier would be one more thing an end
    /// must let go). The UP and the repeats are the key alone: an up with no modifier is what a real keyboard does all the time, and
    /// a second ⌘ tap on every up could set off "double ⌘" hot keys of other apps; a repeat carries the modifiers in its flags.
    /// `real`: the modifiers the keyboard shows; what Dexterity holds for the user is added. What the source key itself carried (Fn,
    /// the keypad flag of an arrow) is taken off: the output's own flags are added where the event is made.
    private func mappedEvents(_ key: LayerKey, source: UInt16, kind: KeyEvent.Kind, isRepeat: Bool, time: TimeInterval, real: KeyFlags) -> [KeyEvent] {
        var own = KeyFlags.keyOwnFlags(of: source)
        if userDown.contains(63) { own.subtract(.function) }
        let base = real.subtracting(own).union(pressedFlags).union(heldModifierFlags)
        let wrap = HeldModifiersRecognizer.modifierEvents(key.modifiers, base: base, time: time)
        let flags = wrap.downs.last?.flags ?? base
        if kind == .up { return [KeyEvent(code: key.code, kind: .up, flags: base, time: time)] }
        if isRepeat { return [KeyEvent(code: key.code, kind: .down, isRepeat: true, flags: flags, time: time)] }
        return wrap.downs + [KeyEvent(code: key.code, kind: kind, flags: flags, time: time)] + wrap.ups
    }

    /// The key of a holder comes up: its modifiers go, except the ones another holder still holds and the ones the user holds himself
    /// (he put them down, he lets them go). The last one put down goes first.
    private mutating func releaseHold(at index: Int, by event: KeyEvent, flags current: KeyFlags?, userHolds: Set<UInt16>) -> [KeyEvent] {
        let real = current ?? event.flags
        var flags = real.union(pressedFlags)
        let layerOwner = holds.remove(at: index).code
        endMouseKeys(of: layerOwner)
        let stillHeld = heldModifierFlags
        var posts: [KeyEvent] = []
        for key in held.reversed() where key.carried && key.kind == .flagsChanged {
            guard let wanted = KeyFlags.flags(forModifierCode: key.code), !stillHeld.contains(wanted) else { continue }
            held.removeAll { $0.code == key.code }
            // Kept down only if the user is known to hold it AND this up's own flags show it; unsure means let go.
            if userHolds.contains(key.code), Self.showsDown(key.code, in: real) { continue }
            flags = flags.releasing(modifierCode: key.code)
            posts.append(KeyEvent(code: key.code, kind: .flagsChanged, flags: flags, time: event.time))
        }
        return posts
    }

    /// Takes a match. False (nothing changed) if it makes no sense: fail open. The consumed events that are ups (or modifier changes
    /// the engine does not know) are decided first, in the order they came; then the recognizer is asked again with the keyboard as
    /// it is after them (the modifiers a holder let go with them are no longer held), and what it answers is what goes out.
    private mutating func apply(_ first: KeyMatch, from index: Int, late: Bool, out: inout [KeyEvent]) -> Bool {
        guard first.consumed >= 1, first.consumed <= queue.count else { return false }
        let window = queue
        let consumed = Array(queue.prefix(first.consumed))
        dropWaiting(first.consumed)
        remembered = [:]
        // The keys of the consumed events that are still down: their ups are swallowed, the first also posts `release`.
        // An up of a key whose down was NOT consumed follows that down, whatever the recognizer says: it must not be lost.
        var open: [UInt16] = []
        var before: [KeyEvent] = []
        for event in consumed {
            switch event.isDown {
            case true?:
                // A consumed press of a key that is still open (another keyboard, an up that never came): the old press closes first,
                // a hold is released properly, never overwritten.
                if !event.isRepeat { before += closeOpenPress(event) + closeTypedPress(event) }
                if !open.contains(event.code) { open.append(event.code) }
            case false?:
                if open.contains(event.code) {
                    open.removeAll { $0 == event.code }
                    fates.removeValue(forKey: event.code)
                } else {
                    before += decideUp(event)
                }
            case nil: before.append(event)  // an unknown modifier change is never dropped
            }
        }
        var match = first
        let settled: KeyMatch?
        if late {
            settled = recognizers[index].timedOut(window, held: heldModifierFlags)
        } else if case .matched(let again) = recognizers[index].evaluate(window, held: heldModifierFlags) {
            settled = again
        } else {
            settled = nil
        }
        if let settled, settled.consumed == first.consumed { match = settled }
        // A consumed down the recognizer posts again as it is (the user's own modifier that decided a Hyper) goes on as typed.
        let reposted = consumed.filter { $0.isDown == true && match.output.contains($0) }
        for event in reposted {
            open.removeAll { $0 == event.code }
            fates[event.code] = .passed
        }
        for (position, code) in open.enumerated() {
            let replaces = position == 0 && (!match.release.isEmpty || match.carriesHeldModifiers || match.layer != nil)
            fates[code] = replaces ? .replaced(release: match.release) : .swallowed
        }
        if match.carriesHeldModifiers || match.layer != nil, let holder = open.first {
            holds.append(Hold(code: holder, flags: match.carries, layer: match.layer ?? [:]))
        }
        fired += match.triggers
        out += before
        if let on = match.switchOn, let key = consumed.first {
            endSwitched()
            switched = Switched(code: key.code, layer: on.layer, offAfter: on.offAfter, lastKey: consumed.last?.time ?? key.time)
        }
        out += match.output
        noteHeld(match.output.filter { !reposted.contains($0) }, carried: match.carriesHeldModifiers)
        return true
    }

    /// Keeps `held` as the downs the engine posted without an up.
    private mutating func noteHeld(_ events: [KeyEvent], carried: Bool = false) {
        for event in events {
            switch event.isDown {
            case true?:
                if !held.contains(where: { $0.code == event.code }) { held.append((event.code, event.kind, carried)) }
                // It was put down because it was not down: any record of the user holding it is stale.
                if carried { userDown.remove(event.code) }
            case false?: held.removeAll { $0.code == event.code }
            case nil: break
            }
        }
    }
}
