import XCTest
import DexterityCore

/// The wheel's settings (ADR-0067 point 3): pure, no event is tapped or posted.
final class ScrollTests: XCTestCase {
    func testNothingSetPassesEverything() {
        XCTAssertEqual(ScrollSettings().change(vertical: 1, held: []), .pass)
        XCTAssertEqual(ScrollSettings().change(vertical: 1, held: [.cmd]), .pass)
    }

    func testReverseStepAndKeys() {
        let settings = ScrollSettings(reversed: true, step: 2, fasterKey: .opt, sidewaysKey: .ctrl, zoomKey: .cmd)
        XCTAssertEqual(settings.change(vertical: 1, held: []), .scroll(factor: -2, sideways: false, drop: nil))
        XCTAssertEqual(settings.change(vertical: 1, held: [.opt]), .scroll(factor: -6, sideways: false, drop: .opt))
        XCTAssertEqual(settings.change(vertical: 1, held: [.ctrl]), .scroll(factor: -2, sideways: true, drop: .ctrl))
        XCTAssertEqual(settings.change(vertical: 1, held: [.cmd]), .zoom(in: false))
        XCTAssertEqual(settings.change(vertical: 1, held: [.cmd, .opt]), .scroll(factor: -2, sideways: false, drop: nil))
    }

    func testAStepNeverShrinksToNothing() {
        XCTAssertEqual(ScrollSettings.scaled(1, by: 1.0 / 3), 1)
        XCTAssertEqual(ScrollSettings.scaled(-1, by: 0.5), -1)
        XCTAssertEqual(ScrollSettings.scaled(0, by: 5), 0)
        XCTAssertEqual(ScrollSettings.scaled(3, by: -2), -6)
    }

    func testItIsReadLeniently() {
        var module = ModuleSettings()
        module.options[ScrollSettings.optionKey] = #"{"step":99,"zoomKey":"hyper","reversed":true}"#
        XCTAssertEqual(ScrollSettings(settings: module), ScrollSettings(reversed: true, step: 5))
    }
}
