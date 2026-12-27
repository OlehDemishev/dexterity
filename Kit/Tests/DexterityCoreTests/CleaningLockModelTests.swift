import XCTest
@testable import DexterityCore

/// A model test of the cleaning lock (ADR-0060), as `QuitProtectionModelTests`: a made-up keyboard and mouse, an app that gets
/// what the lock lets through, random presses, both ⌘ keys, clicks, every end, blind gaps and time passing. The seed is logged
/// and can be set with `MODEL_SEED`. Always true:
/// - past the deadline, and after any end, no new press is swallowed;
/// - a release whose press reached the app goes on, so with every key let go the app holds nothing that it did not lose in a gap;
/// - a release is swallowed only of a press the app never got;
/// - no event that reaches the app carries the flag of a modifier whose press was kept from it;
/// - it ends on the ⌘ keys only after both, and nothing else, were held for three seconds.
final class CleaningLockModelTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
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

    private static let letters: [UInt16] = [0, 7, 12]
    private static let modifiers: [UInt16] = [55, 54, 56]

    func testRandomStreams() {
        let seed = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        print("CleaningLockModelTests MODEL_SEED=\(seed)")
        var random = Generator(state: seed)
        var total = (swallowed: 0, commands: 0, times: 0)
        for round in 0..<10000 {
            var failed: String?
            run(&random, total: &total) { failed = failed ?? $0 }
            if let failed { return XCTFail("MODEL_SEED=\(seed) round \(round): \(failed)") }
        }
        XCTAssertGreaterThan(total.swallowed, 10000)
        XCTAssertGreaterThan(total.commands, 100)
        XCTAssertGreaterThan(total.times, 1000)
    }

    private struct World {
        var lock = CleaningLock()
        var now: TimeInterval = 0
        var deadline: TimeInterval?
        /// Keys and buttons physically down.
        var held: Set<UInt16> = []
        var buttons: Set<Int> = []
        /// What the app has as down.
        var app: Set<UInt16> = []
        var appButtons: Set<Int> = []
        /// Since when both ⌘ and nothing else have been held, as this model sees it.
        var commands: TimeInterval?
        /// Keys held since before the lock: it cannot know of the letters unless they repeat.
        var before: Set<UInt16> = []

        var flags: KeyFlags {
            var flags: KeyFlags = []
            for code in held { flags.formUnion(KeyFlags.flags(forModifierCode: code) ?? []) }
            return flags
        }

        var onlyBothCommands: Bool { held.subtracting(before.intersection([0, 7, 12])) == [54, 55] }
    }

    private func run(_ random: inout Generator, total: inout (swallowed: Int, commands: Int, times: Int), fail: (String) -> Void) {
        var world = World()
        let pointer = random.chance(50)
        let ends = CleaningEnd.allCases
        for step in 0..<80 {
            world.now += [0.01, 0.1, 0.4, 1, 3.5, 20][random.int(random.chance(90) ? 4 : 6)]
            let now = world.now
            var ended: CleaningEnd?
            func expectEnd() {
                if ended == .commandKeys {
                    total.commands += 1
                    if (world.commands.map { now - $0 } ?? 0) < CleaningLock.commandHoldTime - 1e-9 {
                        fail("step \(step): ended on ⌘ keys held too short")
                    }
                }
                if ended == .time { total.times += 1 }
            }
            switch random.int(12) {
            case 0 where !world.lock.isLocked:
                let duration = [2.0, 10, 40][random.int(3)]
                world.lock.start(now: now, duration: duration, locksPointer: pointer)
                world.deadline = now + duration
                // What was held before does not count towards the three seconds until an event shows it.
                world.commands = nil
                world.before = world.held
            case 1:
                let reason = ends[random.int(ends.count)]
                if reason == .time || reason == .commandKeys { continue }
                world.lock.end(reason)
                // A blind gap follows a blind end: the app gets what happens, the lock sees none of it.
                if reason.mayBeBlind, random.chance(60) {
                    for code in Self.letters + Self.modifiers where random.chance(30) {
                        if world.held.contains(code) {
                            world.held.remove(code)
                            world.app.remove(code)
                        } else {
                            world.held.insert(code)
                            world.app.insert(code)
                        }
                    }
                }
            case 2:
                ended = world.lock.timeUp(now: now)
                expectEnd()
            case 3 where random.chance(60):
                let button = random.int(2)
                let event: CleaningPointerEvent
                if world.buttons.contains(button) {
                    event = random.chance(30) ? .dragged(button) : .up(button)
                } else {
                    event = random.chance(20) ? .scrolled : .down(button)
                }
                let (swallow, over) = world.lock.pointer(event, now: now)
                ended = over
                expectEnd()
                if swallow, !pointer { fail("step \(step): the pointer was swallowed but not locked") }
                switch event {
                case .down(let b):
                    world.buttons.insert(b)
                    if swallow, !world.lock.isLocked { fail("step \(step): a press swallowed after the end") }
                    if !swallow { world.appButtons.insert(b) }
                case .up(let b):
                    world.buttons.remove(b)
                    if swallow {
                        if world.appButtons.contains(b) { fail("step \(step): kept back the release of a button the app has") }
                    } else {
                        world.appButtons.remove(b)
                    }
                case .dragged, .scrolled:
                    if swallow, !world.lock.isLocked { fail("step \(step): scrolling swallowed after the end") }
                }
            default:
                // Both ⌘ keys are favoured, so that they are held together often enough.
                let isModifier = random.chance(65)
                let code = isModifier ? Self.modifiers[random.int(random.chance(90) ? 2 : 3)] : Self.letters[random.int(3)]
                let wasHeld = world.held.contains(code)
                let repeated = wasHeld && !isModifier && random.chance(40)
                if wasHeld && !repeated { world.held.remove(code) } else { world.held.insert(code) }
                if wasHeld && !repeated { world.before.remove(code) }
                let event: KeyEvent
                if isModifier {
                    event = KeyEvent(code: code, kind: .flagsChanged, flags: world.flags, time: now)
                } else if wasHeld && !repeated {
                    event = .up(code, at: now, flags: world.flags)
                } else {
                    event = .down(code, at: now, flags: world.flags, isRepeat: repeated)
                }
                let (verdict, over) = world.lock.key(event, now: now)
                ended = over
                expectEnd()
                let isUp = wasHeld && !repeated
                switch verdict {
                case .swallow:
                    total.swallowed += 1
                    if isUp {
                        if world.app.contains(code) { fail("step \(step): kept back the release of a key the app has") }
                    } else if !repeated, !world.lock.isLocked {
                        fail("step \(step): a press swallowed after the end")
                    }
                case .pass(let clearing):
                    var flags = event.flags
                    for cleared in clearing { flags = flags.releasing(modifierCode: cleared) }
                    for modifier in Self.modifiers where modifier != code && !world.app.contains(modifier)
                        && !world.before.contains(modifier) && world.lock.isLocked {
                        if let bit = KeyFlags.deviceBit(forModifierCode: modifier), flags.rawValue & bit != 0 {
                            fail("step \(step): the flag of a swallowed modifier reached the app")
                        }
                    }
                    if isUp { world.app.remove(code) } else if !repeated { world.app.insert(code) }
                }
                if world.lock.isLocked {
                    world.commands = world.onlyBothCommands && !event.flags.contains(.shift) ? now : nil
                }
            }
            if let deadline = world.deadline, now >= deadline, world.lock.isLocked {
                // Nothing looked at the time yet: the next event or tick must end it.
                var copy = world.lock
                _ = copy.timeUp(now: now)
                if copy.isLocked { fail("step \(step): still locked past the deadline") }
            }
        }
        // Everything let go: the app holds nothing.
        world.now += 1
        for code in world.held.sorted() {
            world.held.remove(code)
            let event = Self.modifiers.contains(code)
                ? KeyEvent(code: code, kind: .flagsChanged, flags: world.flags, time: world.now)
                : KeyEvent.up(code, at: world.now, flags: world.flags)
            if case .pass = world.lock.key(event, now: world.now).verdict { world.app.remove(code) }
        }
        if !world.app.isEmpty { fail("the app is left with keys down: \(world.app.sorted())") }
    }
}
