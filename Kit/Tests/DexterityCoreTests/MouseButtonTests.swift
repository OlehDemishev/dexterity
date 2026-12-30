import XCTest
import DexterityCore

final class MouseButtonTests: XCTestCase {
    private var machine = MouseButtonMachine()
    private func down(_ wanted: Set<MousePress>, at time: Double = 0) -> (swallow: Bool, outputs: [MouseButtonMachine.Output]) {
        machine.down(button: 3, held: [], wanted: wanted, x: 0, y: 0, at: time)
    }
    private func up(x: Double = 0, y: Double = 0, at time: Double = 0.1) -> (swallow: Bool, outputs: [MouseButtonMachine.Output]) {
        machine.up(button: 3, x: x, y: y, at: time)
    }
    private func fire(_ press: MousePress) -> MouseButtonMachine.Output { .fire(button: 3, press: press, held: []) }

    func testWithoutARuleTheButtonIsTheApps() {
        XCTAssertFalse(down([]).swallow)
        XCTAssertFalse(up().swallow)
        XCTAssertFalse(machine.down(button: 0, held: [], wanted: [.click], x: 0, y: 0, at: 0).swallow)
    }

    func testAClick() {
        XCTAssertTrue(down([.click]).swallow)
        let result = up()
        XCTAssertTrue(result.swallow)
        XCTAssertEqual(result.outputs, [fire(.click)])
    }

    func testAClickWaitsOnlyBesideADoubleClick() {
        _ = down([.click, .doubleClick])
        XCTAssertEqual(up().outputs, [])
        XCTAssertEqual(machine.deadline, 0.4)
        XCTAssertEqual(machine.timeUp(at: 0.4, pointer: (0, 0)), [fire(.click)])
        _ = down([.click, .doubleClick], at: 1)
        _ = up(at: 1.1)
        XCTAssertEqual(down([.click, .doubleClick], at: 1.2).outputs, [])
        XCTAssertEqual(up(at: 1.3).outputs, [fire(.doubleClick)])
        XCTAssertNil(machine.deadline)
    }

    func testOnlyADoubleClickRuleGivesASingleClickBack() {
        _ = down([.doubleClick])
        _ = up()
        XCTAssertEqual(machine.timeUp(at: 1, pointer: (0, 0)), [.click(button: 3)])
    }

    func testAHoldAndAReleaseBeforeIt() {
        _ = down([.hold])
        XCTAssertEqual(machine.timeUp(at: 0.5, pointer: (0, 0)), [fire(.hold)])
        XCTAssertEqual(up(at: 1).outputs, [])
        _ = down([.hold], at: 2)
        XCTAssertEqual(up(at: 2.1).outputs, [.click(button: 3)])
    }

    func testMovement() {
        for (x, y, way) in [(0.0, -50.0, MousePress.up), (0, 50, .down), (-50, 10, .left), (50, -10, .right)] {
            _ = down([.up, .down, .left, .right])
            XCTAssertEqual(up(x: x, y: y).outputs, [fire(way)])
        }
        // No movement: the ordinary click. Between two directions, or a direction without a rule: nothing.
        _ = down([.up])
        XCTAssertEqual(up().outputs, [.click(button: 3)])
        _ = down([.up])
        XCTAssertEqual(up(x: 50, y: -50).outputs, [])
        _ = down([.up])
        XCTAssertEqual(up(x: 0, y: 80).outputs, [])
    }

    func testAnEndForgetsButKeepsTheRelease() {
        _ = down([.hold, .click])
        machine.end()
        XCTAssertNil(machine.deadline)
        let result = up()
        XCTAssertTrue(result.swallow)
        XCTAssertEqual(result.outputs, [])
    }
}
