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
    /// The modifier downs in `output` are held for the user (Hyper, Super): every key typed while they are down reaches the app with
    /// their flags (`KeyDecision.passAfter`), because the system does not know of them. False (the default): nothing is added.
    public var carriesHeldModifiers: Bool

    public init(consumed: Int, output: [KeyEvent], release: [KeyEvent] = [], carriesHeldModifiers: Bool = false) {
        self.consumed = consumed
        self.output = output
        self.release = release
        self.carriesHeldModifiers = carriesHeldModifiers
    }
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
}

public extension KeyRecognizer {
    func timedOut(_ window: [KeyEvent]) -> KeyMatch? { nil }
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
    }

    private enum Evaluation {
        case matched(KeyMatch)
        case waiting(until: TimeInterval)
        case no
    }

    private var recognizers: [any KeyRecognizer] = []
    private var fates: [UInt16: Fate] = [:]
    private var queue: [KeyEvent] = []
    /// When the first waiting key's next recognizer runs out of time.
    private var nextExpiry: TimeInterval = 0
    /// Complete matches by recognizer index, kept while the front of the queue they consumed is unchanged (the queue only grows at
    /// its end; anything removed from the front clears them). A later key does not take a complete match away.
    private var remembered: [Int: KeyMatch] = [:]
    /// Keys the recognizers' output holds down, oldest first, with how they went down.
    private var held: [(code: UInt16, kind: KeyEvent.Kind, carried: Bool)] = []
    /// The modifier flags of the last real event seen, so the ups we post do not clear a modifier that is held.
    private var lastFlags: KeyFlags = []
    private var lastTime: TimeInterval = 0

    public init(recognizers: [any KeyRecognizer] = []) {
        self.recognizers = recognizers
    }

    public var isArmed: Bool { !recognizers.isEmpty }
    /// Whether anything is waiting or held down by Dexterity.
    public var isIdle: Bool { queue.isEmpty && held.isEmpty }
    public var waitingCount: Int { queue.count }
    /// Codes of the keys Dexterity holds down now (never shown anywhere).
    public var heldCodes: [UInt16] { held.map(\.code) }
    /// The modifier flags of the keys Dexterity holds down for the user (`KeyMatch.carriesHeldModifiers`): added to every key that
    /// goes on while they are down.
    public var heldModifierFlags: KeyFlags {
        var flags: KeyFlags = []
        for key in held where key.carried && key.kind == .flagsChanged {
            if let bits = KeyFlags.flags(forModifierCode: key.code) { flags.formUnion(bits) }
        }
        return flags
    }

    /// `event` as it goes on while modifiers are held for the user: with their flags.
    private func carrying(_ event: KeyEvent) -> KeyEvent {
        let extra = heldModifierFlags
        guard !extra.isEmpty else { return event }
        var event = event
        event.flags.formUnion(extra)
        return event
    }
    /// The armed ids, in order (order is precedence).
    /// Whether a real key has a fate other than "goes on": its up is swallowed or replaced when it comes, so a blind interval
    /// (Secure Input, sleep) must be watched for, as for a held key.
    public var hasPendingUps: Bool {
        fates.values.contains { if case .passed = $0 { return false } else { return true } }
    }
    public var recognizerIDs: [String] { recognizers.map(\.id) }

    /// When `timeUp(now:)` has work: the earliest time a recognizer still waiting runs out of time. nil: nothing waits.
    public var deadline: TimeInterval? { queue.isEmpty ? nil : nextExpiry }

    /// Replaces the armed set. Ends everything first (`endAll(flags:)`): what to post is returned.
    public mutating func configure(_ recognizers: [any KeyRecognizer], flags: KeyFlags? = nil) -> [KeyEvent] {
        let posts = endAll(flags: flags)
        self.recognizers = recognizers
        return posts
    }

    /// The one decision for `event`. `canWait` false (paused, asleep, Dexterity in front, …): nothing waits; what waited goes on
    /// as typed and this key too (fail open), but ups still follow their downs.
    public mutating func handle(_ incoming: KeyEvent, canWait: Bool = true) -> KeyDecision {
        // The modifiers Dexterity holds for the user are down for this event too, whatever the system's flags say: a recognizer
        // that looks at the flags (a Super key pressed while Hyper is held) must not put them down a second time.
        let event = carrying(incoming)
        lastFlags = event.flags
        lastTime = event.time
        var out = drain(now: event.time, canWait: canWait)
        if event.isRepeat, event.kind == .down {
            let waiting = queue.contains { $0.code == event.code && $0.isDown == true }
            let swallow: Bool
            if waiting {
                swallow = true
            } else {
                switch fates[event.code] {
                case nil, .passed?: swallow = false
                case .swallowed?, .replaced?: swallow = true
                }
            }
            return decision(out, current: event, passes: !swallow)
        }
        queue.append(event)
        out += drain(now: event.time, canWait: canWait)
        // What is left in the queue ends with this event: it waits.
        if !queue.isEmpty { return decision(out, current: event, passes: false) }
        return decisionAfterDrain(out, current: event)
    }

    /// Decides every waiting key whose time is up (as typed, or a match that was complete). What to post, in order.
    public mutating func timeUp(now: TimeInterval) -> [KeyEvent] {
        lastTime = max(lastTime, now)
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
        remembered = [:]
        var flags = (current ?? lastFlags).union(heldModifierFlags)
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
                flags = flags.releasing(modifierCode: key.code)
                out.append(KeyEvent(code: key.code, kind: .flagsChanged, flags: flags, time: lastTime))
            } else {
                out.append(KeyEvent(code: key.code, kind: .up, flags: flags, time: lastTime))
            }
        }
        held = []
        fates = [:]
        nextExpiry = 0
        return out
    }

    // MARK: - Deciding

    /// What the tap answers for `current`, given everything to post (which includes `current` when it went on as typed).
    private func decisionAfterDrain(_ out: [KeyEvent], current: KeyEvent) -> KeyDecision {
        if out.isEmpty { return .swallow }
        let extra = heldModifierFlags
        // Modifiers held for the user: the event itself goes on (the rules still see it), with their flags.
        if !extra.isEmpty, let last = out.last, last == carrying(current) { return .passAfter(Array(out.dropLast()), flags: extra) }
        if out.count == 1, out[0] == current { return .pass }
        return .replace(out)
    }

    private func decision(_ out: [KeyEvent], current: KeyEvent, passes: Bool) -> KeyDecision {
        let extra = heldModifierFlags
        if passes, !extra.isEmpty { return .passAfter(out, flags: extra) }
        if out.isEmpty { return passes ? .pass : .swallow }
        return .replace(passes ? out + [current] : out)
    }

    /// What the waiting window is. A recognizer whose own time is up is out (its `.maybe` and a new match count for nothing), the
    /// others go on. A match by recognizer `j` is held back only by a recognizer with a smaller index that is still within its
    /// time and says `.maybe`; of all matches (new ones and remembered ones) the smallest index wins.
    private mutating func evaluate(now: TimeInterval, canWait: Bool) -> Evaluation {
        guard canWait, let head = queue.first, head.isDown == true else { return .no }
        var maybes: [(index: Int, expiry: TimeInterval)] = []
        for (index, recognizer) in recognizers.enumerated() {
            let expiry = head.time + min(max(recognizer.maxWait, 0), Self.maxWaitCap)
            let alive = now < expiry - Self.slack
            switch recognizer.evaluate(queue) {
            case .no: break
            case .maybe:
                if alive {
                    maybes.append((index, expiry))
                } else if let late = recognizer.timedOut(queue) {
                    remembered[index] = late
                }
            case .matched(let match):
                // A recognizer that never waits (time 0) may match on the down itself.
                // A recognizer that never waits matches on the down itself, also when that down waited behind another key, but
                // only for that one key (`consumed == 1`): it never takes keys that came later.
                let instant = recognizer.maxWait <= 0 && (now <= head.time + Self.slack || match.consumed == 1)
                if alive || instant { remembered[index] = match }
            }
        }
        if let winner = remembered.keys.min(), let match = remembered[winner] {
            if !maybes.contains(where: { $0.index < winner }) {
                remembered = [:]
                return .matched(match)
            }
        }
        if let soonest = maybes.map(\.expiry).min() { return .waiting(until: soonest) }
        return .no
    }

    private mutating func drain(now: TimeInterval, canWait: Bool) -> [KeyEvent] {
        var out: [KeyEvent] = []
        while let head = queue.first {
            guard head.isDown == true else {
                // An up (or a modifier change we do not know) never waits: it follows its down.
                queue.removeFirst()
                remembered = [:]
                if head.isDown == false { out += decideUp(head) } else { out.append(carrying(head)) }
                continue
            }
            if queue.count > Self.maxQueued {
                typed(head, out: &out)
                continue
            }
            switch evaluate(now: now, canWait: canWait) {
            case .matched(let match):
                if apply(match, out: &out) { continue }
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

    private mutating func typed(_ head: KeyEvent, out: inout [KeyEvent]) {
        queue.removeFirst()
        remembered = [:]
        fates[head.code] = .passed
        out.append(carrying(head))
    }

    /// An up goes the way its down went; an up with no known down (the key was down before the engine looked) goes on.
    private mutating func decideUp(_ event: KeyEvent, flags current: KeyFlags? = nil) -> [KeyEvent] {
        let fate = fates.removeValue(forKey: event.code)
        switch fate {
        case nil, .passed?:
            return [carrying(event)]
        case .swallowed?:
            return []
        case .replaced(let release)?:
            // The release as it is now: this up's time, and its modifiers minus the one let go (a Shift pressed meanwhile stays).
            var flags = (current ?? event.flags).union(heldModifierFlags)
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

    /// Takes a match. False (nothing changed) if it makes no sense: fail open.
    private mutating func apply(_ match: KeyMatch, out: inout [KeyEvent]) -> Bool {
        guard match.consumed >= 1, match.consumed <= queue.count else { return false }
        let consumed = Array(queue.prefix(match.consumed))
        queue.removeFirst(match.consumed)
        remembered = [:]
        // The keys of the consumed events that are still down: their ups are swallowed, the first also posts `release`.
        // An up of a key whose down was NOT consumed follows that down, whatever the recognizer says: it must not be lost.
        var open: [UInt16] = []
        var before: [KeyEvent] = []
        for event in consumed {
            switch event.isDown {
            case true?: if !open.contains(event.code) { open.append(event.code) }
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
        for (index, code) in open.enumerated() {
            fates[code] = index == 0 && !match.release.isEmpty ? .replaced(release: match.release) : .swallowed
        }
        out += before
        out += match.output
        noteHeld(match.output, carried: match.carriesHeldModifiers)
        return true
    }

    /// Keeps `held` as the downs the engine posted without an up.
    private mutating func noteHeld(_ events: [KeyEvent], carried: Bool = false) {
        for event in events {
            switch event.isDown {
            case true?: if !held.contains(where: { $0.code == event.code }) { held.append((event.code, event.kind, carried)) }
            case false?: held.removeAll { $0.code == event.code }
            case nil: break
            }
        }
    }
}
