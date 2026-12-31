import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// Rules taken over from another app (ADR-0072) are saved and never approved.
final class ImportRulesTests: XCTestCase {
    func testImportedRulesThatRunCodeWaitForApproval() {
        let h = EngineHarness()
        defer { h.tearDown() }
        h.engine.start()
        let code = Rule(name: "code", trigger: .trackpadTap(fingers: 3), actions: [.runShell(command: "true")])
        let plain = Rule(name: "plain", trigger: .trackpadTap(fingers: 4), actions: [.system(command: .missionControl)])
        XCTAssertEqual(h.engine.execute(.importRules(rules: [code, plain]), from: .ui), .ok)
        guard case .rules(let saved) = h.engine.execute(.listRules, from: .ui),
              case .waitingRules(let waiting) = h.engine.execute(.listWaitingRules, from: .ui) else { return XCTFail() }
        XCTAssertEqual(saved.suffix(2).map(\.name), ["code", "plain"])
        XCTAssertFalse(saved.contains { $0.id == code.id }, "a new id")
        XCTAssertEqual(waiting.count, 1)
        guard case .denied = h.engine.execute(.importRules(rules: [plain]), from: .cli) else { return XCTFail("app only") }
    }
}
