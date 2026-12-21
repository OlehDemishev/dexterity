import XCTest
@testable import DexterityCore

/// A model test of the key arbiter (ADR-0048, as `AppSwitcherModelTests` is for #90): random streams of downs, ups, repeats,
/// modifier changes, time steps, timer calls, changes of the armed set and ends, against the test recognizers. The seed is
/// logged and can be set with `MODEL_SEED`. After every stream (the user lets go of everything at the end) it must hold:
/// - every down that reached the world has its up; no key is down in it, none Dexterity holds either;
/// - no key waited longer than the longest own time of the armed recognizers (the 1 s cap included), and what reaches the world
///   was typed in the order it was typed;
/// - no key waited longer than its recognizer allows (the cap included) while the timer was called at the deadline;
/// - every event was decided once: a typed event reached the world at most once, and none is waiting at the end;
/// - after `endAll` nothing is held and nothing that waited is typed later.
final class KeyModelTests: XCTestCase {
    private struct Generator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func chance(_ percent: Int) -> Bool { int(100) < percent }
    }

    // The right Shift (60) is a modifier: it only changes through `flagsChanged`, in its own branch below. The left ones (59, 58, 56, 55)
    // are the ones Hyper and Super put down, so the user's differs from them.
    private static let keys: [UInt16] = [KeyTest.tapKey, KeyTest.doubleKey, 102, 4, 5, 6, 7, 8, KeyTest.hyperKey, KeyTest.superKey]

    func testRandomStreamsKeepEveryInvariant() {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        let rounds = environment["MODEL_ROUNDS"].flatMap { Int($0) } ?? 600
        print("KeyModelTests seed \(seed) rounds \(rounds)")
        var failures: [String] = []
        for round in 0..<rounds {
            failures += run(seed: seed &+ UInt64(round)).map { "seed \(seed) round \(round): \($0)" }
            if failures.count >= 5 { break }
        }
        XCTAssertEqual(failures, [], "re-run with MODEL_SEED=\(seed)")
    }

    private func armedSets() -> [[any KeyRecognizer]] {
        [[KeyTest.TapOrHold(), KeyTest.DoublePress()], [KeyTest.TapOrHold()], [KeyTest.DoublePress(), KeyTest.Patient()],
         // Two recognizers on one key, with their own times (the short one must not cut the long one short).
         [KeyTest.ShortChord(), KeyTest.TapOrHold(), KeyTest.DoublePress()], [KeyTest.TapOrHold(), KeyTest.ShortChord()], [],
         // Hyper and Super (#105): modifiers held for the user, a wait that ends by itself.
         [KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: []))), KeyTest.superKey(tap: .nothing)],
         [KeyTest.hyper(tap: .itself), KeyTest.TapOrHold(), KeyTest.superKey(tap: .key(KeyCombo(key: "space", modifiers: [.opt])), holdTime: 0.1)]]
    }

    private func run(seed: UInt64) -> [String] {
        var random = Generator(state: seed)
        var failures: [String] = []
        let firstSet = armedSets()[0]
        var arbiter = KeyArbiter(recognizers: firstSet)
        var world = KeyWorld()
        /// Where the generator is; `now` is when the world sees what is decided (the timer at a deadline, or an event).
        var cursor: TimeInterval = 0
        var now: TimeInterval = 0
        /// Keys the user holds: code → whether the arbiter has been told of its down.
        var physical: Set<UInt16> = []
        var arrival: Set<String> = []  // the events given (time, key, kind), to see a typed event only once
        var typedEvents: Set<String> = []
        var worstWait: TimeInterval = 0
        var armedLimit = Self.longestTime(firstSet)
        /// How many of the armed recognizers put modifiers down for the user (Hyper, Super).
        var holders = firstSet.filter { $0 is HeldModifiersRecognizer }.count
        var limitOf: [String: TimeInterval] = [:]
        var lastTypedTime: TimeInterval = -1
        let cap = KeyArbiter.maxWaitCap

        func receive(_ posted: [KeyEvent], isTimer: Bool) {
            trace.append("  post \(posted.map { "\($0.code)\($0.isDown == true ? "d" : "u")@\($0.time)" }) now=\(now)")
            for event in posted where event.isRepeat == false {
                // A typed event (one that was given to the arbiter) reaches the world once.
                let id = Self.identity(event)
                if arrival.contains(id), event.isDown != nil {
                    if !typedEvents.insert(id).inserted { failures.append("an event of the user reached the world twice") }
                    if event.kind == .down {
                        worstWait = max(worstWait, now - event.time)
                        let allowed = limitOf[id] ?? KeyArbiter.maxWaitCap
                        if now - event.time > allowed + 1e-6 { failures.append("a key waited \(now - event.time) s, its recognizers allow \(allowed) s") }
                    }
                    // What reaches the world was typed in the order it was typed.
                    if event.time < lastTypedTime { failures.append("typed events reached the world out of order") }
                    lastTypedTime = max(lastTypedTime, event.time)
                }
            }
            // A key that reaches the world while Hyper's or Super's modifiers are down in it carries them (the left Control, Option and
            // Shift; Command is also the test recognizer's, which adds nothing to the keys; the user's own Shift is the right one).
            // Only the user's own keys, and only while one recognizer holds modifiers: two that hold some at once (Super under Hyper)
            // share them, and the one let go first takes them from the other until it too is let go (never stuck, shown in the docs).
            for event in posted where event.kind != .flagsChanged && arrival.contains(Self.identity(event)) && holders <= 1 {
                for code: UInt16 in [59, 58, 56] where world.down.contains(code) {
                    if !event.flags.contains(KeyFlags.flags(forModifierCode: code)!) {
                        failures.append("key \(event.code) went on without the modifier \(code) that was down")
                    }
                }
            }
            world.receive(posted)
        }
        var trace: [String] = []
        /// The engine's timer: asked at every deadline that passed before `time`.
        func fireDueTimers(upTo time: TimeInterval) {
            while let deadline = arbiter.deadline, deadline <= time {
                now = max(now, deadline)
                receive(arbiter.timeUp(now: now), isTimer: true)
            }
        }
        func give(_ event: KeyEvent) {
            trace.append("give \(event.code) \(event.kind) \(event.isDown as Any) rep=\(event.isRepeat) t=\(event.time)")
            arrival.insert(Self.identity(event))
            limitOf[Self.identity(event)] = armedLimit
            fireDueTimers(upTo: event.time)
            now = event.time
            let decision = arbiter.handle(event, canWait: !random.chance(5))
            switch decision {
            case .pass: receive([event], isTimer: false)
            case .swallow: break
            case .replace(let events): receive(events, isTimer: false)
            case .passAfter(let events, let flags):
                var carried = event
                carried.flags.formUnion(flags)
                receive(events + [carried], isTimer: false)
            }
        }

        for _ in 0..<(20 + random.int(60)) {
            cursor += Double(random.int(40)) / 100
            fireDueTimers(upTo: cursor)
            let key = Self.keys[random.int(Self.keys.count)]
            switch random.int(100) {
            case 0..<35:
                if !physical.contains(key) {
                    physical.insert(key)
                    give(.down(key, at: nextTime(&cursor)))
                }
            case 35..<65:
                if physical.contains(key) {
                    physical.remove(key)
                    give(.up(key, at: nextTime(&cursor)))
                }
            case 65..<75:
                if physical.contains(key) { give(.down(key, at: nextTime(&cursor), isRepeat: true)) }
            case 75..<80:
                // A modifier change of a key: down or up by the bit (the user's Shift goes down, then up).
                let down = !physical.contains(60)
                give(KeyEvent(code: 60, kind: .flagsChanged, flags: down ? [.shift, KeyFlags(rawValue: 0x4)] : [], time: nextTime(&cursor)))
                if down { physical.insert(60) } else { physical.remove(60) }
            case 80..<88:
                // The timer at the deadline.
                if let deadline = arbiter.deadline {
                    now = max(now, deadline)
                    receive(arbiter.timeUp(now: now), isTimer: true)
                }
            case 88..<93:
                let before = world.down
                let waitingBefore = arbiter.waitingCount
                receive(arbiter.endAll(), isTimer: false)
                if !arbiter.heldCodes.isEmpty { failures.append("held after endAll") }
                if arbiter.waitingCount != 0 { failures.append("waiting after endAll (was \(waitingBefore), world \(before.count))") }
                receive(arbiter.timeUp(now: cursor + 10), isTimer: true)
            default:
                let sets = armedSets()
                let chosen = sets[random.int(sets.count)]
                armedLimit = Self.longestTime(chosen)
                holders = chosen.filter { $0 is HeldModifiersRecognizer }.count
                let posts = arbiter.configure(chosen)
                receive(posts, isTimer: false)
            }
        }
        // The user lets go of everything, with the timer called as it would be.
        for key in physical.sorted() {
            cursor += 0.01
            let event: KeyEvent = key == 60 ? KeyEvent(code: 60, kind: .flagsChanged, flags: [], time: nextTime(&cursor)) : .up(key, at: nextTime(&cursor))
            give(event)
        }
        while let deadline = arbiter.deadline {
            now = max(now, deadline)
            receive(arbiter.timeUp(now: now), isTimer: true)
        }
        if arbiter.waitingCount != 0 { failures.append("a key still waits after everything was let go and time passed") }
        if !arbiter.heldCodes.isEmpty { failures.append("a synthetic key is held at the end: \(arbiter.heldCodes)") }
        if !arbiter.heldModifierFlags.isEmpty { failures.append("modifiers are still added to keys at the end") }
        if !world.kindViolations.isEmpty { failures.append("a modifier came out as a key or the other way: \(world.kindViolations)") }
        if !world.down.isEmpty { failures.append("keys left down in the world: \(world.down.sorted())") }
        if worstWait > cap + 1e-6 { failures.append("a key waited \(worstWait) s, over the \(cap) s cap") }
        if !failures.isEmpty { failures.append(trace.joined(separator: "\n")) }
        return failures
    }

    /// The longest own time of a set, capped: how long a key may wait while it is armed. With none armed nothing waits.
    private static func longestTime(_ set: [any KeyRecognizer]) -> TimeInterval {
        min(set.map(\.maxWait).max() ?? 0, KeyArbiter.maxWaitCap)
    }

    private static func identity(_ event: KeyEvent) -> String { "\(event.time)/\(event.code)/\(event.kind)" }

    /// Events carry distinct times, so the model can tell one from another.
    private func nextTime(_ now: inout TimeInterval) -> TimeInterval {
        now += 0.0001
        return now
    }
}
