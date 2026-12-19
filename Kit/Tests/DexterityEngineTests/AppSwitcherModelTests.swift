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
/// - `isHolding` is true at every moment Command is down.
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
                                              keyDelay: 0.002, keyStepSpacing: 0.0005, keyQuitTimeout: 0.5, keyGateWait: 0.01)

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
        var failures: [String] = []
        for round in 0..<rounds {
            let roundSeed = seed &+ UInt64(round)
            failures += runRound(seed: roundSeed).map { "seed \(seed) round \(round) (round seed \(roundSeed)): \($0)" }
            if failures.count >= 5 { break }
        }
        XCTAssertEqual(failures, [], "re-run with MODEL_SEED=\(seed)")
    }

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
        fake.behavior = { event in
            behaviorLock.lock()
            defer { behaviorLock.unlock() }
            let roll = behaviorRandom.int(100)
            let delay: TimeInterval = roll < 2 ? 0.02 : (roll < 25 ? Double(behaviorRandom.int(15)) / 10_000 : 0)
            let fails = failing.value && behaviorRandom.chance(3)
            return (delay, fails)
        }
        let owner = AppSwitcherKeys(backend: fake, markerURL: markerURL, isAccessibilityTrusted: { true }, timing: Self.timing)
        fake.probe = { [weak owner] event, down in
            guard let owner else { return }
            if down && !owner.isHolding { violations.add("Command is down but isHolding is false (after \(event))") }
            if !FileManager.default.fileExists(atPath: markerURL.path) { violations.add("no marker at \(event)") }
        }
        let modelLock = NSLock()
        var current: UInt64?
        owner.onStopped = { token in modelLock.lock(); if current == token { current = nil }; modelLock.unlock() }
        owner.onRefused = { token, _ in modelLock.lock(); if current == token { current = nil }; modelLock.unlock() }
        var token: UInt64 = 0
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
                if let live = currentToken() { owner.frame(token: live, position: random.int(6)) }
            case 52..<62:
                if let live = take() { owner.finish(token: live, pick: true) }
            case 62..<68:
                if let live = take() { owner.finish(token: live, pick: false) }
            case 68..<74:
                // endAll: the same, whatever the way out.
                if let live = take() { owner.finish(token: live, pick: false) }
            case 74..<82:
                // A key typed: swallowed and cancels, if the key is held.
                if owner.isHolding, let live = take() { owner.finish(token: live, pick: false) }
            case 82..<90:
                Thread.sleep(forTimeInterval: Double(random.int(60)) / 1000)
            case 90..<94:
                fake.secureInput = random.chance(50)
            case 94..<97:
                _ = owner.waitUntilIdle(timeout: 2)
            default:
                fake.modifierHeld = random.chance(30)
            }
            Thread.sleep(forTimeInterval: Double(random.int(15)) / 10_000)
        }
        fake.secureInput = false
        fake.modifierHeld = false
        failing.set(false)
        if let live = take() { owner.finish(token: live, pick: random.chance(50)) }
        // Quit.
        owner.close()
        _ = owner.settleForQuit(timeout: 0.5)
        if fake.isDown && fake.inFlightStalls == 0 && owner.isHolding {
            violations.add("Quit returned with Command still down and held")
        }
        // Let a stalled poster come back, and the watchdog retry a failed release.
        let deadline = Date().addingTimeInterval(3)
        while (fake.isDown || owner.isHolding || fake.inFlightStalls > 0), Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        _ = owner.waitUntilIdle(timeout: 2)
        Thread.sleep(forTimeInterval: 0.03)

        fake.probe = nil
        var problems = violations.all
        let log = fake.log
        var down = false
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
        if fake.isDown { problems.append("Command is down at the end") }
        if let last = log.last(where: { $0.event == .commandDown || $0.event == .commandUp }), last.event != .commandUp {
            problems.append("the last Command event is not an up")
        }
        if owner.markerExists { problems.append("the marker is left when idle and released") }
        if owner.isHolding { problems.append("isHolding is still true at the end") }
        return problems.isEmpty ? [] : [problems.prefix(3).joined(separator: "; ") + " | state: \(owner.debugDescription) | events: \(log.map { "\($0.event)" }.joined(separator: " "))"]
    }
}
