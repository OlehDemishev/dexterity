import XCTest
import DexterityCore
@testable import DexterityEngine

/// A model test of the Command key (#90): real queues, a real watchdog timer and short timings, a backend that is slow,
/// fails and sometimes stalls, and a driver that begins, moves, lifts, ends, types, closes and settles at random. The
/// seed is logged and can be set with `MODEL_SEED`. After every round the recorded events must obey:
/// - Command is up at the end and the last Command event is an up;
/// - no Command down while it is down; no Tab, Shift-Tab or Escape while it is up (a post that was stalled inside the
///   backend while the release went out is the one exception);
/// - the marker is there at every post (no hold without a marker) and gone once everything is idle and released;
/// - `isHolding` is true at every moment Command is down;
/// - a hold that ended as a cancel after a Tab has an Escape before its up; one that ended as a pick (no Escape) ends on
///   the position the fingers had when the pick was asked for;
/// - `onStopped` was called for every hold the model never ended itself;
/// - right after `cancelAndSettle` returned true (no extra waiting) Command is up, the marker is gone and nothing is held;
/// - `clearLeftovers` is part of the rounds (Command and a marker left by an earlier run), and new slides may begin
///   while an earlier one is still being released.
final class AppSwitcherModelTests: XCTestCase {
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

    private static let timing = Slider.Timing(frameTimeout: 0.04, maxDuration: 60, watchdogInterval: 0.004,
                                              keyDelay: 0.002, keyStepSpacing: 0.0005, keyQuitTimeout: 0.5)

    private final class Violations {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ text: String) { lock.lock(); list.append(text); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
    }

    func testRandomisedRoundsKeepEveryInvariant() throws {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        let rounds = environment["MODEL_ROUNDS"].flatMap { Int($0) } ?? 80
        print("AppSwitcherModelTests seed \(seed) rounds \(rounds)")
        timeoutRounds.set(0)
        var failures: [String] = []
        for round in 0..<rounds {
            let roundSeed = seed &+ UInt64(round)
            failures += runRound(seed: roundSeed).map { "seed \(seed) round \(round) (round seed \(roundSeed)): \($0)" }
            if failures.count >= 5 { break }
        }
        XCTAssertEqual(failures, [], "re-run with MODEL_SEED=\(seed)")
        print("AppSwitcherModelTests: \(timeoutRounds.value) of \(rounds) rounds ran out of the wait")
        if rounds >= 40, failures.isEmpty { XCTAssertGreaterThan(timeoutRounds.value, 0, "the model must reach the path where the wait runs out") }
    }

    private let timeoutRounds = Atomic(0)

    private func runRound(seed: UInt64) -> [String] {
        var random = Generator(state: seed)
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let markerURL = root.appendingPathComponent("marker.json")
        let fake = FakeSwitcherKeys()
        fake.markerURL = markerURL
        let violations = Violations()
        var behaviorRandom = Generator(state: seed ^ 0xABCD)
        let behaviorLock = NSLock()
        let failing = Atomic(true)
        let slowEnd = Atomic(false)
        fake.behavior = { event in
            behaviorLock.lock()
            defer { behaviorLock.unlock() }
            let roll = behaviorRandom.int(100)
            var delay: TimeInterval = roll < 2 ? 0.02 : (roll < 25 ? Double(behaviorRandom.int(15)) / 10_000 : 0)
            if slowEnd.value { delay = 0.04 }
            // An Escape that fails is not retried and not recorded, so it would look like a missing one.
            let fails = failing.value && event != .escape && behaviorRandom.chance(3)
            return (delay, fails)
        }
        let modelLock = NSLock()
        var current: UInt64?
        var stoppedTokens: Set<UInt64> = []
        var finishedTokens: Set<UInt64> = []
        var pickedAt: [UInt64: Int] = [:]
        var desiredOf: [UInt64: Int] = [:]
        var segmentTokens: [UInt64] = []
        var leftover = false
        let owner = AppSwitcherKeys(backend: fake, markerURL: markerURL, isAccessibilityTrusted: { true }, timing: Self.timing)
        fake.probe = { [weak owner] event, down in
            guard let owner else { return }
            if event == .commandDown, let token = owner.activeToken { modelLock.lock(); segmentTokens.append(token); modelLock.unlock() }
            if down && !owner.isHolding { violations.add("Command is down but isHolding is false (after \(event))") }
            // The caller's one Command up after a wait that ran out may land after the worker's own: the only post the
            // marker need not cover.
            let exception = event == .commandUp && slowEnd.value
            if !exception, !FileManager.default.fileExists(atPath: markerURL.path) { violations.add("no marker at \(event)") }
        }
        owner.onStopped = { token in modelLock.lock(); stoppedTokens.insert(token); if current == token { current = nil }; modelLock.unlock() }
        owner.onRefused = { token, _ in modelLock.lock(); if current == token { current = nil }; modelLock.unlock() }
        var token: UInt64 = 0
        // Left by an earlier run: Command down and a marker; the worker's first job is to let go of it.
        if random.chance(40) {
            leftover = true
            fake.commandDownAtStart = true
            try? Data("{}".utf8).write(to: markerURL)
            owner.clearLeftovers()
        }
        func currentToken() -> UInt64? { modelLock.lock(); defer { modelLock.unlock() }; return current }
        func take() -> UInt64? { modelLock.lock(); defer { modelLock.unlock() }; let value = current; current = nil; return value }

        for _ in 0..<(30 + random.int(30)) {
            switch random.int(100) {
            case 0..<22:
                if currentToken() == nil {
                    token += 1
                    modelLock.lock(); current = token; modelLock.unlock()
                    _ = owner.begin(token: token)
                }
            case 22..<52:
                if let live = currentToken() {
                    let position = random.int(6)
                    modelLock.lock(); desiredOf[live] = position; modelLock.unlock()
                    owner.frame(token: live, position: position)
                }
            case 52..<62:
                if let live = take() {
                    modelLock.lock(); finishedTokens.insert(live); pickedAt[live] = desiredOf[live] ?? 0; modelLock.unlock()
                    owner.finish(token: live, pick: true)
                }
            case 62..<68:
                if let live = take() {
                    modelLock.lock(); finishedTokens.insert(live); modelLock.unlock()
                    owner.finish(token: live, pick: false)
                }
            case 68..<74:
                // endAll: the same, whatever the way out.
                if let live = take() {
                    modelLock.lock(); finishedTokens.insert(live); modelLock.unlock()
                    owner.finish(token: live, pick: false)
                }
            case 74..<82:
                // A key typed: swallowed and cancels, if the key is held.
                if owner.isHolding, let live = take() {
                    modelLock.lock(); finishedTokens.insert(live); modelLock.unlock()
                    owner.finish(token: live, pick: false)
                }
            case 82..<90:
                Thread.sleep(forTimeInterval: Double(random.int(60)) / 1000)
            case 90..<94:
                fake.secureInput = random.chance(50)
            case 94..<97:
                _ = owner.waitUntilQuiet(timeout: 2)
            default:
                fake.modifierHeld = random.chance(30)
            }
            Thread.sleep(forTimeInterval: Double(random.int(15)) / 10_000)
        }
        fake.secureInput = false
        fake.modifierHeld = false
        failing.set(false)
        if let live = take() {
            let pick = random.chance(50)
            modelLock.lock(); finishedTokens.insert(live); if pick { pickedAt[live] = desiredOf[live] ?? 0 }; modelLock.unlock()
            owner.finish(token: live, pick: pick)
        }
        // Quit: close, then wait. In half of the rounds the backend is slow and the wait is shorter than a post: the wait runs
        // out, the caller posts one Command up and the worker still ends with its own.
        owner.close()
        let slow = random.chance(50)
        slowEnd.set(slow)
        let settled = owner.cancelAndSettle(timeout: slow ? 0.01 : 3)
        if !settled { timeoutRounds.set(timeoutRounds.value + 1) }
        if !settled { _ = owner.waitUntilIdle(timeout: 5) }
        slowEnd.set(false)
        var problems: [String] = []
        if !settled, !slow { problems.append("Quit did not settle: \(owner.debugDescription)") }
        if fake.isDown { problems.append("Command is down right after Quit") }
        if owner.markerExists { problems.append("the marker is left right after Quit") }
        if owner.isHolding { problems.append("isHolding right after Quit") }
        Thread.sleep(forTimeInterval: 0.03)

        problems += violations.all
        let log = fake.log
        var down = leftover
        for (index, entry) in log.enumerated() {
            switch entry.event {
            case .commandDown:
                if down { problems.append("Command went down while it was down (event \(index))") }
                down = true
            case .commandUp:
                down = false
            case .tab, .shiftTab, .escape:
                if !down && !entry.stalled { problems.append("\(entry.event) while Command was up (event \(index))") }
            }
        }
        // Per hold: a cancel after a Tab has an Escape before its up; a pick ends on where the fingers were.
        var segments: [[SwitcherKeyEvent]] = []
        var openSegment: [SwitcherKeyEvent]?
        for entry in log {
            switch entry.event {
            case .commandDown: openSegment = []
            case .commandUp:
                if let done = openSegment { segments.append(done) }
                openSegment = nil
            default: openSegment?.append(entry.event)
            }
        }
        modelLock.lock()
        let tokens = segmentTokens
        let picks = pickedAt
        let finished = finishedTokens
        let stopped = stoppedTokens
        modelLock.unlock()
        for (index, segment) in segments.enumerated() {
            let steps = segment.filter { $0 == .tab || $0 == .shiftTab }
            // A hold that Quit gave up on is a cancel without an Escape: nothing more may be pressed after the give-up.
            if !steps.isEmpty, !segment.contains(.escape), index < tokens.count, settled || index < segments.count - 1 {
                let net = steps.reduce(0) { $0 + ($1 == .tab ? 1 : -1) }
                if let wanted = picks[tokens[index]], net != wanted {
                    problems.append("a pick ended on \(net), the fingers were on \(wanted) (hold \(tokens[index]))")
                }
                if picks[tokens[index]] == nil {
                    problems.append("hold \(tokens[index]) was cancelled after a Tab without an Escape before its up")
                }
            }
            if let escape = segment.firstIndex(of: .escape), let tab = segment.firstIndex(of: .tab), escape < tab {
                problems.append("an Escape before the first Tab in a hold")
            }
        }
        for token in tokens where !finished.contains(token) && !stopped.contains(token) {
            problems.append("hold \(token) was never ended by the model and the worker did not say it stopped it")
        }
        if fake.isDown { problems.append("Command is down at the end") }
        if let last = log.last(where: { $0.event == .commandDown || $0.event == .commandUp }), last.event != .commandUp {
            problems.append("the last Command event is not an up")
        }
        if owner.markerExists { problems.append("the marker is left when idle and released") }
        if owner.isHolding { problems.append("isHolding is still true at the end") }
        return problems.isEmpty ? [] : [problems.prefix(3).joined(separator: "; ") + " | state: \(owner.debugDescription) | events: \(log.map { "\($0.event)" }.joined(separator: " "))"]
    }
}
