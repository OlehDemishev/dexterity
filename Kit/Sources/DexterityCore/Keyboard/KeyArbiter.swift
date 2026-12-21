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

    public init(consumed: Int, output: [KeyEvent], release: [KeyEvent] = []) {
        self.consumed = consumed
        self.output = output
        self.release = release
    }
}

/// A trigger that is more than one press: tap-hold, a double press, keys together, a sequence (#105, #106). Pure: it
/// looks at the waiting keys and says what they are.
public protocol KeyRecognizer {
    /// Names the recognizer in the armed set: two sets with the same ids are the same set. Never a key name.
    var id: String { get }
    /// The longest a key may wait for this recognizer. The arbiter caps it at 1 s.
    var maxWait: TimeInterval { get }
    /// `window`: the waiting events, oldest first; the first is always a key going down. Called for a down with nothing
    /// waiting too (a window of one event): `.no` there means the key is not this recognizer's and never waits for it.
    func evaluate(_ window: [KeyEvent]) -> KeyVerdict
}

/// The one decision for every key event (ADR-0048). Pure and replayed in tests, like `GestureArbiter`.
///
/// - A key waits undecided only while an armed recognizer can still match it, and at most that recognizer's time (capped
///   at `maxWaitCap`). Keys typed meanwhile wait behind it, in order. `timeUp(now:)` decides what is overdue: it goes on
///   as typed. `deadline` says when to call it.
/// - A down's up follows its down: the fate of each key code is kept until its up, whatever the armed set does meanwhile.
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

    private var recognizers: [any KeyRecognizer] = []
    private var fates: [UInt16: Fate] = [:]
    private var queue: [KeyEvent] = []
    private var limit: TimeInterval = 0
    /// Codes of keys the recognizers' output holds down, oldest first.
    private var held: [UInt16] = []

    public init(recognizers: [any KeyRecognizer] = []) {
        self.recognizers = recognizers
    }

    public var isArmed: Bool { !recognizers.isEmpty }
    /// Whether anything is waiting or held down by Dexterity.
    public var isIdle: Bool { queue.isEmpty && held.isEmpty }
    public var waitingCount: Int { queue.count }
    /// Codes of the keys Dexterity holds down now (never shown anywhere).
    public var heldCodes: [UInt16] { held }
    public var recognizerIDs: [String] { recognizers.map(\.id).sorted() }

    /// When `timeUp(now:)` has work: the first waiting key's time. nil: nothing waits.
    public var deadline: TimeInterval? { queue.first.map { $0.time + limit } }

    /// Replaces the armed set. Ends everything first (`endAll`): what to post is returned. Fates of keys that are down
    /// stay, so their ups still follow them.
    public mutating func configure(_ recognizers: [any KeyRecognizer]) -> [KeyEvent] {
        let posts = endAll()
        self.recognizers = recognizers
        return posts
    }

    /// The one decision for `event`. `canWait` false (paused, asleep, Dexterity in front, …): nothing waits; what waited goes on
    /// as typed and this key too (fail open), but ups still follow their downs.
    public mutating func handle(_ event: KeyEvent, canWait: Bool = true) -> KeyDecision {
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
            return Self.decision(out, current: event, passes: !swallow)
        }
        queue.append(event)
        out += drain(now: event.time, canWait: canWait)
        // What is left in the queue ends with this event: it waits.
        if !queue.isEmpty { return Self.decision(out, current: event, passes: false) }
        return Self.decisionAfterDrain(out, current: event)
    }

    /// Decides every waiting key whose time is up (as typed, or a match that was complete). What to post, in order.
    public mutating func timeUp(now: TimeInterval) -> [KeyEvent] {
        drain(now: now, canWait: true)
    }

    /// Lets every key Dexterity holds go (an up for each, once), and forgets every waiting key: none is typed later. The ups
    /// of keys that were typed meanwhile are still decided by their downs. Never fails.
    public mutating func endAll() -> [KeyEvent] {
        var out: [KeyEvent] = []
        let waiting = queue
        queue = []
        for event in waiting {
            switch event.isDown {
            case true?: fates[event.code] = .swallowed
            case false?: out += decideUp(event)
            case nil: break
            }
        }
        let time = waiting.last?.time ?? 0
        for code in held { out.append(.up(code, at: time)) }
        held = []
        for (code, fate) in fates {
            if case .replaced = fate { fates[code] = .swallowed }
        }
        return out
    }

    // MARK: - Deciding

    /// What the tap answers for `current`, given everything to post (which includes `current` when it went on as typed).
    private static func decisionAfterDrain(_ out: [KeyEvent], current: KeyEvent) -> KeyDecision {
        if out.isEmpty { return .swallow }
        if out.count == 1, out[0] == current { return .pass }
        return .replace(out)
    }

    private static func decision(_ out: [KeyEvent], current: KeyEvent, passes: Bool) -> KeyDecision {
        if out.isEmpty { return passes ? .pass : .swallow }
        return .replace(passes ? out + [current] : out)
    }

    private func evaluate(expired: Bool, canWait: Bool) -> (verdict: KeyVerdict, limit: TimeInterval) {
        guard canWait, queue.first?.isDown == true else { return (.no, 0) }
        var wait: TimeInterval?
        var firstMatch: KeyMatch?
        for recognizer in recognizers {
            switch recognizer.evaluate(queue) {
            case .no:
                break
            case .maybe:
                let own = min(max(recognizer.maxWait, 0), Self.maxWaitCap)
                wait = min(wait ?? own, own)
            case .matched(let match):
                // An earlier recognizer that can still match holds a match back, unless time is up.
                if firstMatch == nil, wait == nil || expired { firstMatch = match }
            }
        }
        if let firstMatch { return (.matched(firstMatch), 0) }
        if let wait { return (.maybe, wait) }
        return (.no, 0)
    }

    private mutating func drain(now: TimeInterval, canWait: Bool) -> [KeyEvent] {
        var out: [KeyEvent] = []
        while let head = queue.first {
            guard head.isDown == true else {
                // An up (or a modifier change we do not know) never waits: it follows its down.
                queue.removeFirst()
                if head.isDown == false { out += decideUp(head) } else { out.append(head) }
                continue
            }
            // Evaluated again every time: the window may have grown since the last one.
            let result = evaluate(expired: false, canWait: canWait)
            switch result.verdict {
            case .matched(let match):
                if apply(match, out: &out) { continue }
                typed(head, out: &out)
            case .maybe:
                limit = result.limit
                if now - head.time >= limit - Self.slack || queue.count > Self.maxQueued {
                    let final = evaluate(expired: true, canWait: canWait)
                    if case .matched(let match) = final.verdict, apply(match, out: &out) { continue }
                    typed(head, out: &out)
                } else {
                    return out
                }
            case .no:
                typed(head, out: &out)
            }
        }
        limit = 0
        return out
    }

    private mutating func typed(_ head: KeyEvent, out: inout [KeyEvent]) {
        queue.removeFirst()
        fates[head.code] = .passed
        out.append(head)
    }

    /// An up goes the way its down went; an up with no known down (the key was down before the engine looked) goes on.
    private mutating func decideUp(_ event: KeyEvent) -> [KeyEvent] {
        let fate = fates.removeValue(forKey: event.code)
        switch fate {
        case nil, .passed?:
            return [event]
        case .swallowed?:
            return []
        case .replaced(let release)?:
            noteHeld(release)
            return release
        }
    }

    /// Takes a match. False (nothing changed) if it makes no sense: fail open.
    private mutating func apply(_ match: KeyMatch, out: inout [KeyEvent]) -> Bool {
        guard match.consumed >= 1, match.consumed <= queue.count else { return false }
        let consumed = Array(queue.prefix(match.consumed))
        queue.removeFirst(match.consumed)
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
            case nil: break
            }
        }
        for (index, code) in open.enumerated() {
            fates[code] = index == 0 && !match.release.isEmpty ? .replaced(release: match.release) : .swallowed
        }
        out += before
        out += match.output
        noteHeld(match.output)
        return true
    }

    /// Keeps `held` as the downs the engine posted without an up.
    private mutating func noteHeld(_ events: [KeyEvent]) {
        for event in events {
            switch event.isDown {
            case true?: if !held.contains(event.code) { held.append(event.code) }
            case false?: held.removeAll { $0 == event.code }
            case nil: break
            }
        }
    }
}
