import XCTest
@testable import DexterityCore

/// A model test of conditions at the key arbiter (#108, ADR-0053): random streams of keys while the variables that rules test flip at
/// random between events (another thread, another rule), against a real `RuleIndex` with chords, a double press and leader sequences,
/// each with conditions. The seed is logged and can be set with `MODEL_SEED`. It must hold:
/// - a rule is asked to run only if its conditions held in the context the event was decided in;
/// - with every condition false for the whole stream, every key is typed as it came: nothing is swallowed, replaced or waits (point 3);
/// - whatever the flips, every key that reached the world went down and up once, and nothing is held or waiting at the end.
final class ConditionModelTests: XCTestCase {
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

    nonisolated(unsafe) static var rulesRun = 0
    private static let keys: [UInt16] = [0, 38, 40, 105, 37, 13, 53, 9]
    private let nav = RuleCondition(variable: "nav")
    private let notInsert = RuleCondition(variable: "mode", isNegated: true, value: "insert")

    private func rules() -> [Rule] {
        let leader = KeyCombo(key: "f13", modifiers: [])
        return [
            Rule(name: "chord", trigger: .chord("j", "k"), actions: [.toggleVariable(name: "nav")], conditions: [nav]),
            Rule(name: "double", trigger: .doublePress("a"), actions: [.setVariable(name: "mode", value: "insert")], conditions: [nav, notInsert]),
            Rule(name: "seq1", trigger: .sequence(leader: leader, keys: ["l"]), actions: [.setVariable(name: "nav", value: "on")], conditions: [nav]),
            Rule(name: "seq2", trigger: .sequence(leader: leader, keys: ["w", "l"]), actions: [.setVariable(name: "mode", value: "off")], conditions: [notInsert, nav])
        ]
    }

    private func arbiter(for index: RuleIndex) -> KeyArbiter {
        let settings = KeyPressSettings()
        let triggers = index.activeTriggers
        return KeyArbiter(recognizers: settings.recognizers(triggers: triggers), watchers: settings.watchers(triggers: triggers),
                          sequences: settings.sequenceSet(triggers: triggers))
    }

    /// One stream. `flips`: whether variables change at random between events; `neverHolds`: no condition may ever hold.
    private func run(seed: UInt64, flips: Bool, neverHolds: Bool) -> [String] {
        var random = Generator(state: seed)
        var failures: [String] = []
        let index = RuleIndex(rules: rules(), excludedApps: [])
        var arbiter = arbiter(for: index)
        let store = VariableStore()
        if neverHolds { store.apply([.setVariable(name: "nav", value: "off"), .setVariable(name: "mode", value: "insert")]) }
        var world: [UInt16: Int] = [:]
        func reach(_ events: [KeyEvent]) {
            for event in events {
                switch event.kind {
                case .down:
                    if world[event.code, default: 0] != (event.isRepeat ? 1 : 0) { failures.append("a down of key \(event.code) on a count of \(world[event.code, default: 0])") }
                    if !event.isRepeat { world[event.code, default: 0] += 1 }
                case .up:
                    if world[event.code, default: 0] != 1 { failures.append("an up of key \(event.code) on a count of \(world[event.code, default: 0])") }
                    world[event.code, default: 0] -= 1
                case .flagsChanged: break
                }
            }
        }
        var down: Set<UInt16> = []
        var time: TimeInterval = 0
        var context = RuleContext(frontBundleID: "app", variables: store.snapshot())
        func decide(_ step: String, _ body: () -> Void) {
            // One snapshot for the whole call, as the engine takes it for one event or one timer tick.
            context = RuleContext(frontBundleID: "app", variables: store.snapshot())
            arbiter.canFire = { [context] trigger in index.match(trigger, in: context) != nil }
            body()
            for trigger in arbiter.takeTriggers() {
                guard let rule = index.match(trigger, in: context) else {
                    failures.append("\(step): a rule was asked to run whose conditions did not hold: \(trigger.canonical)")
                    continue
                }
                store.apply(rule.actions)
                Self.rulesRun += 1
            }
            arbiter.canFire = { _ in false }
        }
        for step in 0..<80 {
            if flips, random.chance(30) {
                store.apply([.setVariable(name: "nav", value: random.chance(50) ? "on" : "off"),
                             .setVariable(name: "mode", value: random.chance(50) ? "insert" : "off")])
            }
            time += Double(random.int(40)) / 100
            let code = Self.keys[random.int(Self.keys.count)]
            let event: KeyEvent = down.contains(code) ? .up(code, at: time) : .down(code, at: time)
            if event.kind == .down { down.insert(code) } else { down.remove(code) }
            decide("step \(step)") {
                let decision = arbiter.handle(event, canWait: true)
                switch decision {
                case .pass: reach([event])
                case .swallow: break
                case .replace(let events): reach(events)
                case .passAfter(let events, _): reach(events + [event])
                }
                if neverHolds, decision != .pass { failures.append("step \(step): \(decision) for \(event.code) with no rule able to run") }
            }
            if neverHolds, arbiter.waitingCount != 0 || !arbiter.isIdle {
                failures.append("step \(step): something waits or is held with no rule able to run")
            }
            if random.chance(25), let deadline = arbiter.deadline {
                time = max(time, deadline)
                decide("timer after \(step)") { reach(arbiter.timeUp(now: time)) }
            }
        }
        // The user lets go of everything, then everything ends.
        for code in down.sorted() {
            time += 0.01
            decide("release \(code)") {
                let event = KeyEvent.up(code, at: time)
                switch arbiter.handle(event, canWait: true) {
                case .pass: reach([event])
                case .swallow: break
                case .replace(let events): reach(events)
                case .passAfter(let events, _): reach(events + [event])
                }
            }
        }
        reach(arbiter.endAll())
        if !arbiter.isIdle { failures.append("not idle at the end") }
        for (code, balance) in world where balance != 0 { failures.append("key \(code) reached the world with balance \(balance)") }
        return failures
    }

    func testRandomStreamsWithFlippingConditions() {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        let rounds = environment["MODEL_ROUNDS"].flatMap { Int($0) } ?? 800
        print("ConditionModelTests seed \(seed) rounds \(rounds)")
        var failures: [String] = []
        for round in 0..<rounds {
            failures += run(seed: seed &+ UInt64(round), flips: true, neverHolds: false).map { "seed \(seed) round \(round): \($0)" }
            failures += run(seed: seed &+ UInt64(round), flips: false, neverHolds: true).map { "seed \(seed) round \(round) (never holds): \($0)" }
            if failures.count >= 5 { break }
        }
        print("rules asked to run: \(Self.rulesRun)")
        XCTAssertGreaterThan(Self.rulesRun, 50, "the model reaches rules, so the checks mean something")
        if !failures.isEmpty { print(failures.joined(separator: "\n")) }
        XCTAssertEqual(failures, [], "re-run with MODEL_SEED=\(seed)")
    }
}
