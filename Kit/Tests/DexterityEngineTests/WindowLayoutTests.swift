import XCTest
import DexterityCore

/// Saved window layouts (ADR-0066 point 5): pure, no window is read or moved.
final class WindowLayoutTests: XCTestCase {
    private let main = WindowLayout.Display(frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                            visible: CGRect(x: 0, y: 20, width: 1000, height: 780))
    private let side = WindowLayout.Display(frame: CGRect(x: 1000, y: 0, width: 2000, height: 1000),
                                            visible: CGRect(x: 1000, y: 0, width: 2000, height: 1000))

    private func layout() -> WindowLayout {
        WindowLayout.capture(name: "Work", windows: [("editor", CGRect(x: 0, y: 20, width: 500, height: 780)),
                                                     ("editor", CGRect(x: 2000, y: 0, width: 1000, height: 1000))],
                             displays: [main, side])
    }

    func testItPutsEachWindowBackByAppAndOrder() {
        let placed = layout().placements(for: ["browser", "editor", "editor", "editor"], displays: [main, side])
        XCTAssertEqual(placed.map(\.window), [1, 2])
        XCTAssertEqual(placed.map(\.frame), [CGRect(x: 0, y: 20, width: 500, height: 780),
                                             CGRect(x: 2000, y: 0, width: 1000, height: 1000)])
    }

    func testAGoneDisplayIsStoodInForAndTheLayoutNoLongerMatches() {
        let placed = layout().placements(for: ["editor", "editor"], displays: [main])
        XCTAssertEqual(placed.last?.frame, CGRect(x: 500, y: 20, width: 500, height: 780))
        XCTAssertTrue(layout().matches([main, side]))
        XCTAssertFalse(layout().matches([main]))
    }

    func testItIsKeptInTheSettingsWithoutTitles() {
        var settings = ModuleSettings()
        WindowLayout.write([layout()], into: &settings)
        XCTAssertEqual(WindowLayout.read(settings: settings), [layout()])
        WindowLayout.write([], into: &settings)
        XCTAssertNil(settings.options[WindowLayout.optionKey])
    }

    func testTheMissingAppsAreNamedOnceAndTheChoiceIsKept() throws {
        XCTAssertEqual(layout().missingApps(from: ["browser"]), ["editor"])
        XCTAssertEqual(layout().missingApps(from: ["editor"]), [])
        var chosen = layout()
        chosen.opens = true
        var settings = ModuleSettings()
        WindowLayout.write([chosen], into: &settings)
        XCTAssertEqual(WindowLayout.read(settings: settings).first?.opens, true)
        let old = try JSONDecoder().decode(WindowLayout.self, from: Data(#"{"name":"a","automatic":false,"windows":[]}"#.utf8))
        XCTAssertNil(old.opens, "a layout saved before opens nothing")
    }
}
