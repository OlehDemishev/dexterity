import XCTest
import DexterityCore
@testable import DexterityEngine

/// Drag to an edge (ADR-0066 point 3): a fake tap and a fake window.
final class EdgeSnapTests: XCTestCase {
    private final class Tap: MouseTapping {
        var onEvent: ((MouseEvent) -> Bool)?
        var onGap: (() -> Void)?
        var isRunning = false
        func start(on runLoop: CFRunLoop) -> Bool { isRunning = true; return true }
        func stop() { isRunning = false }
    }

    private final class Window: DraggedWindow {
        let frame = CGRect(x: 300, y: 300, width: 400, height: 300)
        var now: CGRect
        let bundleID: String? = "com.example.app"
        var origin: CGPoint?
        var size: CGSize?
        init() { now = frame }
        func currentFrame() -> CGRect? { now }
        func move(to origin: CGPoint) { self.origin = origin }
        func resize(to size: CGSize) { self.size = size }
    }

    private struct Windows: DragWindows {
        let found: Window
        func all() -> [DraggedWindow] { [] }
        func greenButton(at point: CGPoint) -> DraggedWindow? { nil }
        func window(at point: CGPoint) -> DraggedWindow? { found }
    }

    func testTheZones() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        func at(_ x: CGFloat, _ y: CGFloat) -> SnapPosition? { SnapZones.position(at: CGPoint(x: x, y: y), screen: screen) }
        XCTAssertEqual(at(0, 400), .leftHalf)
        XCTAssertEqual(at(1199, 400), .rightHalf)
        XCTAssertEqual(at(600, 0), .maximize)
        XCTAssertEqual(at(2, 30), .topLeft)
        XCTAssertEqual(at(1170, 799), .bottomRight)
        XCTAssertNil(at(600, 799))
        XCTAssertNil(at(600, 400))
    }

    private let window = Window(), tap = Tap()
    private var previews: [CGRect?] = []

    private func controller(_ settings: WindowSettings = WindowSettings()) -> EdgeSnapController {
        let screen = SnapGeometry.Screen(frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
                                         visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let controller = EdgeSnapController(tap: tap, windows: Windows(found: window), environment: .init(
            allowed: { true }, displays: { .init(screens: [screen], main: screen) }, settings: { settings },
            preview: { [unowned self] in previews.append($0) }), settle: 0)
        controller.configure(enabled: true)
        addTeardownBlock { controller.configure(enabled: false) }
        return controller
    }

    private func send(_ kind: MouseEvent.Kind, _ x: Double, _ y: Double) {
        XCTAssertFalse(tap.onEvent!(MouseEvent(kind: kind, button: .left, x: x, y: y)), "no click is ever taken")
    }

    func testAMovedWindowTakesThePlaceOfTheEdge() {
        let snap = controller()
        send(.down, 400, 310)
        snap.flush()
        window.now.origin = CGPoint(x: 10, y: 350)
        send(.dragged, 0, 400)
        snap.flush()
        XCTAssertEqual(previews, [CGRect(x: 0, y: 0, width: 600, height: 800)])
        send(.up, 0, 400)
        snap.flush()
        snap.flush()
        XCTAssertEqual(window.origin, .zero)
        XCTAssertEqual(window.size, CGSize(width: 600, height: 800))
        XCTAssertEqual(previews.count, 2)
    }

    func testAWindowThatStayedOrWasResizedIsLeftAlone() {
        let snap = controller()
        for moved in [window.frame, CGRect(x: 0, y: 300, width: 700, height: 300)] {
            send(.down, 400, 310)
            snap.flush()
            window.now = moved
            send(.dragged, 0, 400)
            send(.up, 0, 400)
            snap.flush()
            snap.flush()
        }
        XCTAssertNil(window.origin)
        XCTAssertEqual(previews, [])
    }

    func testAnEdgeWithItsOwnAreaUsesIt() {
        let area = GridArea(columns: 3, rows: 1, x: 0, y: 0, width: 1, height: 1)
        let snap = controller(WindowSettings(edges: true, edgeAreas: [SnapPosition.leftHalf.rawValue: area]))
        send(.down, 400, 310)
        snap.flush()
        window.now.origin = CGPoint(x: 10, y: 350)
        send(.dragged, 0, 400)
        snap.flush()
        XCTAssertEqual(previews, [CGRect(x: 0, y: 0, width: 400, height: 800)])
    }
}
