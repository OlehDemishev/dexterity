import XCTest
import DexterityCore
@testable import DexterityEngine

/// Grid areas, the gap and cycling (ADR-0066 point 1): pure geometry, no window is touched.
final class WindowGridTests: XCTestCase {
    private let displays = SnapGeometry.Displays(screens: [.init(frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
                                                               visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 800))], main: nil)
    private let window = CGRect(x: 10, y: 10, width: 300, height: 300)

    func testAnAreaOfTheGrid() {
        let area = GridArea(columns: 4, rows: 2, x: 1, y: 1, width: 2, height: 1)
        XCTAssertEqual(SnapGeometry.targetFrame(for: area, window: window, displays: displays),
                       CGRect(x: 300, y: 400, width: 600, height: 400))
        XCTAssertNil(SnapGeometry.targetFrame(for: GridArea(columns: 2, rows: 2, x: 2, y: 0, width: 1, height: 1),
                                              window: window, displays: displays))
    }

    func testTheGapIsWholeAtTheEdgesAndHalfBetween() {
        let settings = WindowSettings(gap: 20)
        XCTAssertEqual(SnapGeometry.targetFrame(for: .leftHalf, window: window, displays: displays, settings: settings),
                       CGRect(x: 20, y: 20, width: 570, height: 760))
        XCTAssertEqual(SnapGeometry.targetFrame(for: .rightHalf, window: window, displays: displays, settings: settings),
                       CGRect(x: 610, y: 20, width: 570, height: 760))
    }

    func testTheSameHalfAgainGoesOnOnlyWhenAsked() {
        let half = CGRect(x: 0, y: 0, width: 600, height: 800)
        XCTAssertEqual(SnapGeometry.targetFrame(for: .leftHalf, window: half, displays: displays), half)
        var at = half
        var widths: [CGFloat] = []
        for _ in 0..<3 {
            at = SnapGeometry.targetFrame(for: .leftHalf, window: at, displays: displays, settings: WindowSettings(cycle: true))!
            widths.append(at.width)
        }
        XCTAssertEqual(widths, [400, 800, 600])
    }

    func testAnAreaIsDraggedInAnyDirectionAndStaysOnItsGrid() {
        let area = GridArea(columns: 6, rows: 4).spanning((column: 9, row: 2), (column: 1, row: -3))
        XCTAssertEqual(area, GridArea(columns: 6, rows: 4, x: 1, y: 0, width: 5, height: 3))
        XCTAssertTrue(area.isValid)
        XCTAssertThrowsError(try JSONDecoder().decode(GridArea.self,
                                                     from: Data(#"{"columns":13,"rows":1,"x":0,"y":0,"width":1,"height":1}"#.utf8)))
    }
}
