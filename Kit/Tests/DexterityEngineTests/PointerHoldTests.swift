import XCTest
@testable import DexterityEngine

/// `WarpPointerHold` (#65, ADR-0036) against a fake window server. The real pointer is never touched.
final class PointerHoldTests: XCTestCase {
    private enum Call: Equatable { case warp(CGPoint), ignore(TimeInterval), defaults }
    private var calls: [Call] = []
    private var position: CGPoint? = CGPoint(x: 300, y: 200)

    private func makeHold() -> WarpPointerHold {
        WarpPointerHold(system: {
            WarpPointerHold.System(
                position: { self.position },
                warp: { self.calls.append(.warp($0)) },
                ignoreMovements: { self.calls.append(.ignore($0)) },
                restoreDefaults: { self.calls.append(.defaults) }
            )
        })
    }

    func testHoldsWhereThePointerWasAndKeepsItThere() {
        let hold = makeHold()
        let place = CGPoint(x: 300, y: 200)
        hold.hold()
        // Whatever slips through between two warps does not add up.
        position = CGPoint(x: 301, y: 203)
        hold.keep()
        hold.hold()
        XCTAssertEqual(calls, [.ignore(WarpPointerHold.lasts), .warp(place), .warp(place)])
    }

    func testReleaseFreesThePointerAtOnceAndOnlyOnce() {
        let hold = makeHold()
        hold.hold()
        calls = []
        hold.release()
        // The interval is 0 before the last warp, or the pointer would stay for another quarter second.
        XCTAssertEqual(calls, [.ignore(0), .warp(CGPoint(x: 300, y: 200)), .defaults])
        hold.release()
        hold.keep()
        XCTAssertEqual(calls.count, 3, "nothing is held: the pointer is not touched")
    }

    func testNothingIsTouchedWithoutAHoldOrAPosition() {
        let hold = makeHold()
        hold.keep()
        hold.release()
        position = nil
        hold.hold()
        hold.keep()
        hold.release()
        XCTAssertEqual(calls, [])
    }

    func testTheHoldIsRenewedWellBeforeItEnds() {
        XCTAssertLessThanOrEqual(LevelSlider.Timing().watchdogInterval * 2, WarpPointerHold.lasts)
    }
}
