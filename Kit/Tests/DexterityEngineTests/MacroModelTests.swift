import CoreGraphics
import XCTest
import DexterityCore
@testable import DexterityEngine

/// Random macros, played turn by turn on a made-up clock with every stop at random moments (#114, ADR-0061). Always: nothing
/// is down after a turn, nothing is posted after a stop, a down is followed by its up, and it ends. The events are the ones
/// the real system would post, collected instead. `MODEL_SEED=n swift test --filter MacroModelTests` replays one run.
final class MacroModelTests: XCTestCase {
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private final class World {
        var now: TimeInterval = 100
        var front: String? = "a"
        var blocked: MacroStop?
        var userDowns = 0
        var ownDowns = 0
        var lastClick: TimeInterval = 0
        var events: [CGEvent] = []
    }

    private func macro(_ random: inout Random) -> Macro {
        let apps: [String?] = [nil, "a", "b"]
        let steps = (0..<Int.random(in: 1...12, using: &random)).map { _ -> MacroStep in
            switch Int.random(in: 0..<3, using: &random) {
            case 0:
                return .key(combo: KeyCombo(key: ["a", "b", "escape"].randomElement(using: &random)!,
                                            modifiers: Bool.random(using: &random) ? [.cmd] : []),
                            app: apps.randomElement(using: &random)!)
            case 1:
                return .click(MacroClick(button: MouseKeyButton.allCases.randomElement(using: &random)!,
                                         x: Double(Int.random(in: 0...1200, using: &random)), y: 5,
                                         count: Int.random(in: 1...3, using: &random), app: apps.randomElement(using: &random)!))
            default:
                return .pause(seconds: Double.random(in: 0...1, using: &random))
            }
        }
        return Macro(steps: steps, origin: MacroOrigin.allCases.randomElement(using: &random)!)
    }

    /// Every down has its up right after it: between two turns nothing is down.
    private func assertWhole(_ events: [CGEvent], _ message: String) {
        var down: (CGEventType, Int64)?
        for event in events where event.type != .mouseMoved {
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), syntheticEventMarker, message)
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if let held = down {
                let up: [CGEventType: CGEventType] = [.keyDown: .keyUp, .leftMouseDown: .leftMouseUp,
                                                      .rightMouseDown: .rightMouseUp, .otherMouseDown: .otherMouseUp]
                XCTAssertEqual(event.type, up[held.0], message)
                if event.type == .keyUp { XCTAssertEqual(code, held.1, message) }
                down = nil
            } else {
                XCTAssertTrue([.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), message)
                down = (event.type, code)
            }
        }
        XCTAssertNil(down, message)
    }

    func testRandomMacrosWithRandomStops() throws {
        let chosen = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap(UInt64.init)
        let seeds: [UInt64] = chosen.map { [$0] } ?? (1...600).map { $0 }
        var finished = 0, stopped = 0
        for seed in seeds {
            var random = Random(state: seed)
            let world = World()
            let system = SystemMacroSystem()
            system.post = { event in
                world.events.append(event)
                if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
                    world.ownDowns += 1
                    world.lastClick = world.now
                }
            }
            system.pointerRead = { CGPoint(x: 10, y: 10) }
            system.screensRead = { [CGRect(x: 0, y: 0, width: 1000, height: 800)] }
            system.windowRead = { _ in world.front == "a" ? CGPoint(x: 1, y: 1) : nil }
            system.countRead = { $0 == .leftMouseDown ? world.ownDowns + world.userDowns : 0 }
            system.secondsRead = { $0 == .leftMouseDown ? world.now - world.lastClick : 1000 }
            let runner = MacroRunner(system: system, environment: MacroRunner.Environment(
                now: { world.now }, frontApp: { world.front }, blocked: { world.blocked }))
            var told: [MacroStop] = []
            runner.onStopped = { told.append($0) }
            guard case .run(let run) = runner.begin(macro(&random), ticket: runner.ticket()) else { return XCTFail("seed \(seed)") }
            let chance = Int.random(in: 5...200, using: &random)
            var turns = 0
            var postedAtStop: Int?
            while true {
                turns += 1
                guard turns < 5000 else { return XCTFail("seed \(seed): it does not end") }
                if Int.random(in: 0..<chance, using: &random) == 0 {
                    switch Int.random(in: 0..<7, using: &random) {
                    case 0: runner.stop(MacroStop.allCases.randomElement(using: &random)!)
                    case 1: runner.userPressedKey()
                    case 2: world.blocked = [.paused, .secureInput, .asleep, .noPermission].randomElement(using: &random)!
                    case 3: world.userDowns += 1; world.lastClick = world.now
                    case 4: world.front = ["a", "b", nil].randomElement(using: &random)!
                    case 5: runner.close()
                    default: world.front = "a"
                    }
                    // Stops that are told by a call take hold at once.
                    if !runner.isPlaying, postedAtStop == nil { postedAtStop = world.events.count }
                }
                let before = world.events.count
                let mustStop = world.blocked != nil
                let wait = runner.step(run)
                if mustStop || postedAtStop != nil {
                    XCTAssertEqual(world.events.count, before, "seed \(seed): posted while it must not")
                    XCTAssertNil(wait, "seed \(seed)")
                }
                assertWhole(world.events, "seed \(seed)")
                guard let wait else { break }
                world.now += max(wait, 0.001) * Double.random(in: 0.5...1.5, using: &random)
            }
            XCTAssertFalse(runner.isPlaying, "seed \(seed)")
            let end = world.events.count
            XCTAssertNil(runner.step(run), "seed \(seed): over is over")
            XCTAssertEqual(world.events.count, end, "seed \(seed)")
            XCTAssertLessThanOrEqual(told.count, 1, "seed \(seed): one reason")
            if told.isEmpty { finished += 1 } else { stopped += 1 }
        }
        if chosen == nil {
            XCTAssertGreaterThan(finished, 30, "the runs reach both ends")
            XCTAssertGreaterThan(stopped, 100)
        }
    }
}
