import XCTest
import DexterityCore
@testable import DexterityEngine

final class RadialMenuEngineTests: XCTestCase {
    func testTheSettingsKeepAtMostEight() {
        let ids = (0..<12).map { _ in UUID() }
        var stored = ModuleSettings()
        RadialMenuSettings(rules: ids).write(into: &stored)
        XCTAssertEqual(RadialMenuSettings(settings: stored).rules, Array(ids.prefix(8)))
    }

    func testAnUnknownRuleDoesNotRun() {
        let h = EngineHarness()
        defer { h.tearDown() }
        h.engine.start()
        XCTAssertNotEqual(h.engine.execute(.runRadialItem(id: UUID()), from: .ui), .ok)
    }
}
