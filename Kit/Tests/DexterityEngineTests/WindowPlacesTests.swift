import CoreGraphics
import DexterityCore
import XCTest
@testable import DexterityEngine

final class WindowPlacesTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 25, width: 1200, height: 800)

    private func place(_ position: SnapPosition) -> CGRect {
        SnapGeometry.target(for: position, in: visible, current: nil)
    }

    func testThirdsAndSixthsFillTheScreenExactly() {
        XCTAssertEqual(place(.leftThird), CGRect(x: 0, y: 25, width: 400, height: 800))
        XCTAssertEqual(place(.centerThird), CGRect(x: 400, y: 25, width: 400, height: 800))
        XCTAssertEqual(place(.rightThird), CGRect(x: 800, y: 25, width: 400, height: 800))
        XCTAssertEqual(place(.leftTwoThirds), CGRect(x: 0, y: 25, width: 800, height: 800))
        XCTAssertEqual(place(.rightTwoThirds), CGRect(x: 400, y: 25, width: 800, height: 800))
        let sixths: [SnapPosition] = [.topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth]
        XCTAssertEqual(sixths.map { place($0).width * place($0).height }.reduce(0, +), visible.width * visible.height)
        XCTAssertEqual(sixths.map(place).reduce(CGRect.null) { $0.union($1) }, visible)
    }

    func testEveryPositionIsInThePickerOnce() {
        let grouped = SnapPosition.groups.flatMap { $0 }
        XCTAssertEqual(grouped.count, SnapPosition.allCases.count)
        XCTAssertEqual(Set(grouped), Set(SnapPosition.allCases))
    }

    func testAMoveToAnotherDisplayKeepsThePlaceAndComesBack() {
        let left = SnapGeometry.Screen(frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                       visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let right = SnapGeometry.Screen(frame: CGRect(x: 1000, y: 0, width: 2000, height: 800),
                                        visibleFrame: CGRect(x: 1000, y: 0, width: 2000, height: 800))
        let displays = SnapGeometry.Displays(screens: [left, right], main: left)
        let window = CGRect(x: 500, y: 0, width: 500, height: 800)
        let there = SnapGeometry.targetFrame(for: .nextDisplay, window: window, displays: displays)
        XCTAssertEqual(there, CGRect(x: 2000, y: 0, width: 1000, height: 800))
        XCTAssertEqual(SnapGeometry.targetFrame(for: .previousDisplay, window: there, displays: displays), window)
        let alone = SnapGeometry.Displays(screens: [left], main: left)
        XCTAssertNil(SnapGeometry.targetFrame(for: .nextDisplay, window: window, displays: alone))
        XCTAssertNil(SnapGeometry.targetFrame(for: .restore, window: window, displays: displays))
    }

    func testTheWayBackIsTheFirstPlaceUntilTheUserMovesTheWindow() {
        var memory = WindowMemory<Int>()
        let own = CGRect(x: 10, y: 10, width: 300, height: 200)
        let half = CGRect(x: 0, y: 0, width: 600, height: 800)
        let third = CGRect(x: 0, y: 0, width: 400, height: 800)
        memory.moved(1, from: own, to: half)
        memory.moved(1, from: half, to: third)
        XCTAssertEqual(memory.take(1), own)
        XCTAssertNil(memory.take(1), "once")
        memory.moved(1, from: own, to: half)
        let dragged = half.offsetBy(dx: 100, dy: 0)
        memory.moved(1, from: dragged, to: third)
        XCTAssertEqual(memory.take(1), dragged)
        for window in 0...WindowMemory<Int>.limit { memory.moved(window, from: own, to: half) }
        XCTAssertEqual(memory.entries.count, WindowMemory<Int>.limit)
        XCTAssertNil(memory.take(0))
    }
}
