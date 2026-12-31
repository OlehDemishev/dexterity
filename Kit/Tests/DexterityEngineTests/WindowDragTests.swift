import XCTest
import DexterityCore
@testable import DexterityEngine

/// Moving and resizing by dragging anywhere (ADR-0066 point 2): a fake tap and fake windows, no real click or window.
final class WindowDragTests: XCTestCase {
    private final class Tap: MouseTapping {
        var onEvent: ((MouseEvent) -> Bool)?
        var onGap: (() -> Void)?
        var isRunning = false
        func start(on runLoop: CFRunLoop) -> Bool { isRunning = true; return true }
        func stop() { isRunning = false }
    }

    private final class Window: DraggedWindow {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        var bundleID: String? = "com.example.app"
        var origin: CGPoint?
        var size: CGSize?
        func currentFrame() -> CGRect? { frame }
        func move(to origin: CGPoint) { self.origin = origin }
        func resize(to size: CGSize) { self.size = size }
        var minimized = 0
        func minimize() { minimized += 1 }
    }

    private struct Windows: DragWindows {
        let found: Window?
        var delay = 0.0
        func all() -> [DraggedWindow] { [] }
        var green: Window?
        var dock: Window?
        func dockWindow(at point: CGPoint) -> DraggedWindow? { dock }
        func greenButton(at point: CGPoint) -> DraggedWindow? { green }
        func window(at point: CGPoint) -> DraggedWindow? {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            return found
        }
    }

    private let tap = Tap(), window = Window()
    private var may = true
    private var excluded: Set<String> = []

    private func controller(_ windows: DragWindows? = nil) -> WindowDragController {
        let controller = WindowDragController(tap: tap, windows: windows ?? Windows(found: window), environment: .init(
            mayDrag: { [unowned self] in may }, excluded: { [unowned self] in excluded }), interval: 0)
        controller.configure(keys: [.ctrl, .opt])
        addTeardownBlock { controller.close() }
        return controller
    }

    private func send(_ kind: MouseEvent.Kind, _ x: Double, _ y: Double, button: ClickButton = .left,
                      keys: Set<KeyModifier> = [.ctrl, .opt]) -> Bool {
        var event = MouseEvent(kind: kind, button: button, x: x, y: y)
        event.modifiers = keys
        return tap.onEvent!(event)
    }

    func testTheDockClickGoesOnAndMinimizesAfterwards() {
        let drag = controller(Windows(found: nil, dock: window))
        drag.configure(keys: [], minimizes: true)
        XCTAssertFalse(send(.down, 500, 890, keys: []), "the Dock gets the press")
        XCTAssertFalse(send(.up, 500, 890, keys: []))
        Thread.sleep(forTimeInterval: 0.4)
        drag.flush()
        XCTAssertEqual(window.minimized, 1)
        // Dragged away: the icon was moved, nothing is minimized.
        XCTAssertFalse(send(.down, 500, 890, keys: []))
        XCTAssertFalse(send(.up, 700, 890, keys: []))
        Thread.sleep(forTimeInterval: 0.4)
        drag.flush()
        XCTAssertEqual(window.minimized, 1)
    }

    func testTheLeftButtonMovesAndItsReleaseIsTaken() {
        let drag = controller()
        XCTAssertTrue(send(.down, 200, 200))
        XCTAssertTrue(send(.dragged, 250, 230))
        drag.flush()
        XCTAssertEqual(window.origin, CGPoint(x: 150, y: 130))
        XCTAssertNil(window.size)
        XCTAssertTrue(send(.up, 260, 240))
        XCTAssertFalse(send(.up, 260, 240))
    }

    func testTheRightButtonResizesFromTheNearestCorner() {
        let drag = controller()
        XCTAssertTrue(send(.down, 120, 120, button: .right))
        XCTAssertTrue(send(.dragged, 100, 110, button: .right))
        drag.flush()
        XCTAssertEqual(window.origin, CGPoint(x: 80, y: 90))
        XCTAssertEqual(window.size, CGSize(width: 420, height: 310))
    }

    func testTheClickGoesOnWhenInDoubt() {
        _ = controller()
        XCTAssertFalse(send(.down, 200, 200, keys: [.ctrl]))
        XCTAssertFalse(send(.down, 200, 200, keys: [.ctrl, .opt, .cmd]))
        excluded = ["com.example.app"]
        XCTAssertFalse(send(.down, 200, 200))
        excluded = []
        may = false
        XCTAssertFalse(send(.down, 200, 200))
        XCTAssertFalse(send(.dragged, 210, 200))
        XCTAssertFalse(send(.up, 210, 200))
    }

    func testNoWindowAndALateAnswerLetTheClickGoOn() {
        _ = controller(Windows(found: nil))
        XCTAssertFalse(send(.down, 200, 200))
        let late = Tap()
        let slow = WindowDragController(tap: late, windows: Windows(found: window, delay: 0.4),
                                        environment: .init(mayDrag: { true }), interval: 0)
        slow.configure(keys: [.cmd])
        var event = MouseEvent(kind: .down, button: .left, x: 200, y: 200)
        event.modifiers = [.cmd]
        XCTAssertFalse(late.onEvent!(event))
        slow.close()
    }

    func testAPauseStopsTheWindowButTheReleaseStaysTaken() {
        let drag = controller()
        XCTAssertTrue(send(.down, 200, 200))
        may = false
        XCTAssertTrue(send(.dragged, 250, 230))
        may = true
        XCTAssertTrue(send(.dragged, 300, 300))
        drag.flush()
        XCTAssertNil(window.origin)
        XCTAssertTrue(send(.up, 300, 300))
    }

    func testAClickOnTheGreenButtonFillsTheScreen() {
        var filled = 0
        let tap = Tap()
        var windows = Windows(found: nil)
        windows.green = window
        let drag = WindowDragController(tap: tap, windows: windows, environment: .init(mayDrag: { true }, fill: { _ in filled += 1 }),
                                        interval: 0)
        drag.configure(keys: [], greenFills: true)
        addTeardownBlock { drag.close() }
        func click(_ kind: MouseEvent.Kind, _ x: Double, keys: Set<KeyModifier> = []) -> Bool {
            var event = MouseEvent(kind: kind, button: .left, x: x, y: 10)
            event.modifiers = keys
            return tap.onEvent!(event)
        }
        XCTAssertTrue(click(.down, 40))
        XCTAssertTrue(click(.up, 42))
        drag.flush()
        XCTAssertEqual(filled, 1)
        XCTAssertTrue(click(.down, 40))
        XCTAssertTrue(click(.up, 200))
        drag.flush()
        XCTAssertEqual(filled, 1, "moved away: the click is taken back")
        XCTAssertFalse(click(.down, 40, keys: [.opt]))
    }

    func testSwitchedOffDuringADragTheTapStaysForTheRelease() {
        let drag = controller()
        XCTAssertTrue(send(.down, 200, 200))
        drag.configure(keys: [])
        XCTAssertTrue(tap.isRunning)
        XCTAssertTrue(send(.up, 200, 200))
        let stopped = expectation(description: "the tap stops")
        DispatchQueue.main.async { stopped.fulfill() }
        wait(for: [stopped], timeout: 2)
        XCTAssertFalse(tap.isRunning)
    }
}
