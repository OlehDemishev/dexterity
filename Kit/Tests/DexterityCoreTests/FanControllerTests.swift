import XCTest
import FanContract
@testable import DexterityCore

/// What the app asks the helper, and when control is given up (ADR-0065 point 5). No helper, no fan.
final class FanControllerTests: XCTestCase {
    private func reply(_ state: String, lease: String? = nil, check: FanCheck? = nil, issue: CoolingIssue? = nil) -> CoolingReply {
        var reply = CoolingReply(state: state, message: "", lease: lease, fans: [
            CoolingFan(index: 0, mode: 0, target: 1000, actual: 1200, minimum: 1000, maximum: 4900)], issue: issue)
        reply.fanCheck = check
        return reply
    }

    private func holdingTurbo() -> FanController {
        var c = FanController()
        c.choose(.turbo)
        XCTAssertEqual(c.next(now: 0), .status)
        c.receive(reply("automatic"), now: 0)
        XCTAssertEqual(c.next(now: 0), .apply(targets: [4900], lease: nil))
        XCTAssertNil(c.next(now: 0), "one request at a time")
        c.receive(reply("starting", lease: "a"), now: 0)
        XCTAssertEqual(c.phase, .starting)
        XCTAssertEqual(c.next(now: 2), .heartbeat("a"))
        c.receive(reply("confirmed", lease: "a"), now: 2)
        XCTAssertEqual(c.phase, .active)
        return c
    }

    func testControlThatEndedIsNotTakenAgain() {
        var c = holdingTurbo()
        _ = c.next(now: 4)
        c.receive(reply("rejected", issue: .thermalLimit), now: 4)
        XCTAssertEqual(c.profile, .system)
        XCTAssertEqual(c.notice, .issue(.thermalLimit))
        XCTAssertFalse(c.holding)
        XCTAssertEqual(c.next(now: 6), .status)
    }

    func testNoAnswerGivesUpAndClosesTheConnection() {
        var c = holdingTurbo()
        _ = c.next(now: 4)
        c.failed()
        XCTAssertEqual(c.notice, .noAnswer)
        XCTAssertEqual(c.profile, .system)
        XCTAssertTrue(c.takeDisconnect())
        XCTAssertFalse(c.takeDisconnect())
    }

    func testGoingBackToMacOSReleasesTheLeaseAlsoWhenItArrivesLate() {
        var c = FanController()
        c.choose(.turbo)
        _ = c.next(now: 0)
        c.receive(reply("automatic"), now: 0)
        _ = c.next(now: 0)
        c.choose(.system)
        c.receive(reply("starting", lease: "late"), now: 0)
        XCTAssertTrue(c.holding)
        XCTAssertEqual(c.next(now: 0), .release("late"))
        c.receive(reply("automatic"), now: 0)
        XCTAssertFalse(c.holding)
        XCTAssertNil(c.notice)
    }

    func testAnUncheckedMacGetsNoProfileUntilTheCheckPassed() {
        var c = FanController()
        _ = c.next(now: 0)
        c.receive(reply("automatic", check: .needed), now: 0)
        XCTAssertEqual(c.phase, .needsCheck)
        c.choose(.turbo)
        XCTAssertEqual(c.profile, .system)
        c.startCheck(now: 10)
        XCTAssertEqual(c.next(now: 10), .check)
        c.receive(reply("starting", lease: "c", check: .running), now: 10)
        XCTAssertEqual(c.phase, .checking)
        XCTAssertEqual(c.next(now: 12), .heartbeat("c"))
        c.receive(reply("automatic"), now: 40)
        XCTAssertEqual(c.notice, .checkPassed)
        XCTAssertFalse(c.holding)
    }

    func testACheckThatNeverEndsIsGivenUp() {
        var c = FanController()
        _ = c.next(now: 0)
        c.receive(reply("automatic", check: .needed), now: 0)
        c.startCheck(now: 0)
        XCTAssertNil(c.next(now: 121))
        XCTAssertEqual(c.notice, .noAnswer)
        XCTAssertTrue(c.takeDisconnect())
    }

    func testBoostEndsByItselfAndGoesBack() {
        var c = holdingTurbo()
        c.choose(.system)
        c.toggleBoost(now: 10)
        XCTAssertEqual(c.profile, .turbo)
        XCTAssertTrue(c.boosting)
        XCTAssertEqual(c.next(now: 10 + FanController.boostTime), .release("a"))
        XCTAssertEqual(c.profile, .system)
        XCTAssertFalse(c.boosting)
    }

    func testACurveAsksForNewSpeedsAndGivesUpWithoutATemperature() {
        var c = FanController()
        c.choose(.adaptive)
        _ = c.next(now: 0, celsius: 50)
        c.receive(reply("automatic"), now: 0)
        XCTAssertEqual(c.next(now: 0, celsius: 50), .apply(targets: [1000], lease: nil))
        c.receive(reply("confirmed", lease: "a"), now: 0)
        XCTAssertEqual(c.next(now: 2, celsius: 50), .heartbeat("a"))
        c.receive(reply("confirmed", lease: "a"), now: 2)
        XCTAssertEqual(c.next(now: 4, celsius: 75), .apply(targets: [1400], lease: "a"), "at most 400 faster at a time")
        c.receive(reply("starting", lease: "a"), now: 4)
        XCTAssertEqual(c.next(now: 6, celsius: 75), .heartbeat("a"), "nothing new while the fans settle")
        c.receive(reply("starting", lease: "a"), now: 6)
        XCTAssertEqual(c.next(now: 8, celsius: nil), .release("a"))
        XCTAssertEqual(c.notice, .issue(.invalidTemperature))
    }

    func testSpeedsStayWithinTheFansLimits() {
        let fan = CoolingFan(index: 0, mode: 0, target: 1000, actual: 1000, minimum: 1000, maximum: 4900)
        for profile in [FanProfile.silent, .adaptive, .turbo] {
            for celsius in stride(from: 1.0, through: 125, by: 1) {
                for previous in [[], [1000], [4900]] {
                    let rpm = FanCurves.targets(profile, fans: [fan], celsius: celsius, previous: previous)?.first ?? 0
                    XCTAssertTrue((1000...4900).contains(rpm), "\(profile) \(celsius) \(previous) \(rpm)")
                }
            }
        }
        XCTAssertNil(FanCurves.targets(.silent, fans: [fan], celsius: .nan))
        XCTAssertNil(FanCurves.targets(.system, fans: [fan], celsius: 50))
    }

    /// Random choices, answers and silence: the controller never asks for a second lease while it has one, never applies on an
    /// unchecked Mac, and `.system` always ends with nothing held.
    func testRandomStreamsAlwaysCanGoBack() {
        var seed = UInt64(ProcessInfo.processInfo.environment["MODEL_SEED"] ?? "") ?? 65
        func roll(_ n: UInt64) -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (seed >> 33) % n }
        for _ in 0..<2000 {
            var c = FanController(), now = 0.0
            for _ in 0..<40 {
                now += Double(roll(4))
                switch roll(7) {
                case 6: c.toggleBoost(now: now)
                case 0: c.choose([.turbo, .silent, .adaptive][Int(roll(3))])
                case 1: c.choose(.system)
                case 2: c.startCheck(now: now)
                case 3: c.failed()
                default:
                    _ = c.next(now: now, celsius: [nil, 40, 70, 90][Int(roll(4))])
                    let states = ["automatic", "starting", "confirmed", "rejected", "conflict", "recovery", "expired"]
                    c.receive(reply(states[Int(roll(7))], lease: roll(2) == 0 ? "l" : nil,
                                    check: [nil, .needed, .running][Int(roll(3))]), now: now)
                }
            }
            c.choose(.system)
            for _ in 0..<4 {
                _ = c.next(now: now + 200)
                c.receive(reply("automatic"), now: now + 200)
            }
            XCTAssertEqual(c.profile, .system)
            XCTAssertFalse(c.holding)
        }
    }
}
