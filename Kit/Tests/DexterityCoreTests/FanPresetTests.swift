import XCTest
import FanContract
@testable import DexterityCore

/// The user's own fan profiles: what is kept of a file, and the speeds they ask for.
final class FanPresetTests: XCTestCase {
    func testCleaningSortsClampsAndNeverLetsSpeedFall() {
        let preset = FanPreset(id: "a", name: "  Mine\n ", points: [.init(celsius: 90, percent: 40), .init(celsius: 10, percent: 130),
                                                                    .init(celsius: 90, percent: 5)])
        XCTAssertEqual(preset.cleaned?.points, [.init(celsius: 20, percent: 100), .init(celsius: 90, percent: 100)])
        XCTAssertEqual(preset.cleaned?.name, "Mine")
        XCTAssertNil(FanPreset(name: "", points: FanPreset.startingPoints).cleaned)
        XCTAssertNil(FanPreset(name: "one", points: [.init(celsius: 50, percent: 1)]).cleaned)
    }

    func testAnUnreadableEntryDoesNotTakeTheOthers() {
        let good = FanPreset(id: "a", name: "A")
        let text = "[{\"id\":1}," + String(FanPreset.text(of: [good])!.dropFirst())
        XCTAssertEqual(FanPreset.list(from: text), [good])
        XCTAssertEqual(FanPreset.list(from: "nonsense"), [])
    }

    func testTheCurveAsksForSpeedsInTheFansRange() {
        let fan = CoolingFan(index: 0, mode: 0, target: 1000, actual: 1000, minimum: 1000, maximum: 5000)
        let preset = FanPreset(id: "a", name: "A", points: [.init(celsius: 50, percent: 0), .init(celsius: 90, percent: 100)])
        XCTAssertEqual(FanCurves.targets(.preset("a"), preset: preset, fans: [fan], celsius: 70), [3000])
        XCTAssertNil(FanCurves.targets(.preset("gone"), fans: [fan], celsius: 70))
    }

    func testARemovedPresetGivesTheFansBack() {
        var controller = FanController()
        controller.setPresets([FanPreset(id: "a", name: "A")])
        controller.choose(.preset("a"))
        XCTAssertEqual(controller.profile, .preset("a"))
        controller.setPresets([])
        XCTAssertEqual(controller.profile, .system)
        controller.choose(.preset("a"))
        XCTAssertEqual(controller.profile, .system)
    }
}
