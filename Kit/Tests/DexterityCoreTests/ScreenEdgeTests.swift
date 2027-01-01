import CoreGraphics
import XCTest
import DexterityCore

final class ScreenEdgeTests: XCTestCase {
    private let one = [CGRect(x: 0, y: 0, width: 1000, height: 800)]

    func testCornersAndEdges() {
        func at(_ x: Double, _ y: Double) -> ScreenPlace? { ScreenEdges.place(x: x, y: y, screens: one) }
        XCTAssertEqual(at(0, 0), .topLeft)
        XCTAssertEqual(at(999.5, 799.5), .bottomRight)
        XCTAssertEqual(at(500, 0), .top)
        XCTAssertEqual(at(999, 400), .right)
        XCTAssertNil(at(10, 0), "beside a corner is neither")
        XCTAssertNil(at(500, 400))
    }

    func testNoEdgeWhereTheNextScreenGoesOn() {
        let two = one + [CGRect(x: 1000, y: 0, width: 1000, height: 800)]
        XCTAssertNil(ScreenEdges.place(x: 999.5, y: 400, screens: two))
        XCTAssertNil(ScreenEdges.place(x: 1000, y: 400, screens: two))
        XCTAssertEqual(ScreenEdges.place(x: 1999.5, y: 400, screens: two), .right)
    }

    func testARestRunsOnceUntilThePointerLeaves() {
        var rest = ScreenRest()
        rest.moved(to: .topLeft, at: 0)
        XCTAssertNil(rest.timeUp(at: 0.1))
        rest.moved(to: .topLeft, at: 0.15)
        XCTAssertEqual(rest.timeUp(at: 0.2), .topLeft)
        rest.moved(to: .topLeft, at: 1)
        XCTAssertNil(rest.deadline)
        rest.moved(to: nil, at: 2)
        rest.moved(to: .topLeft, at: 3)
        rest.cancel()
        XCTAssertNil(rest.timeUp(at: 4))
    }

    func testTheRestingTimeCanBeLonger() {
        var rest = ScreenRest()
        rest.moved(to: .topLeft, at: 0, restTime: 0.6)
        XCTAssertNil(rest.timeUp(at: 0.5))
        XCTAssertEqual(rest.timeUp(at: 0.6), .topLeft)
        var settings = ModuleSettings()
        PointerSettings(edgeRest: 0.6).write(into: &settings)
        XCTAssertEqual(PointerSettings(settings: settings).edgeRest, 0.6)
        XCTAssertEqual(PointerSettings(edgeRest: 5).edgeRest, ScreenEdges.restTime)
        PointerSettings().write(into: &settings)
        XCTAssertNil(settings.options[PointerSettings.optionKey])
    }
}
