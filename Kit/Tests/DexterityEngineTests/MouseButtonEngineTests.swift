import XCTest
import DexterityCore
@testable import DexterityEngine

/// The controller with a fake tap: nothing is tapped or clicked.
final class MouseButtonEngineTests: XCTestCase {
    private final class FakeTap: ButtonTapping {
        var onEvent: ((ButtonEvent) -> Bool)?
        var stopped = false
        var clicks: [Int] = []
        func start(on runLoop: CFRunLoop) -> Bool { true }
        func stop() { stopped = true }
        func click(button: Int) { clicks.append(button) }
        var pointer: (x: Double, y: Double) { (0, 0) }
    }

    func testARuleTakesTheButtonAndAnEndRunsNothing() {
        let tap = FakeTap()
        var fired: [Trigger] = []
        var wanted: Set<MousePress> = [.click]
        let controller = MouseButtonController(tap: tap, now: { 0 }, wanted: { _ in wanted }, fire: { fired.append($0) })
        XCTAssertTrue(controller.start())
        let send = { (isDown: Bool) in tap.onEvent!(ButtonEvent(button: 3, isDown: isDown, held: [.cmd], x: 0, y: 0)) }
        XCTAssertTrue(send(true))
        XCTAssertTrue(send(false))
        XCTAssertEqual(fired, [.mouseButton(button: 3, press: .click, modifiers: ModifierKeys([.cmd]))])
        XCTAssertTrue(send(true))
        controller.end()
        XCTAssertTrue(send(false), "the release of a kept press")
        XCTAssertEqual(fired.count, 1)
        wanted = []
        XCTAssertFalse(send(true))
        XCTAssertFalse(send(false))
        XCTAssertEqual(tap.clicks, [])
        controller.stop()
        XCTAssertTrue(tap.stopped)
    }
}
