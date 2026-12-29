import XCTest
import DexterityCore
@testable import DexterityEngine

/// Allowed for single apps only counts as not allowed (#156).
final class AccessibilityAccessEngineTests: XCTestCase {
    private func status(_ h: EngineHarness) throws -> EngineStatus {
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else { throw XCTSkip("no status") }
        return status
    }

    func testSingleAppsOnlyIsNotGranted() throws {
        let h = EngineHarness(accessibilityTrusted: false)
        h.permissions.someApps = true
        h.engine.start()
        defer { h.engine.stop() }
        let now = try status(h)
        XCTAssertEqual(now.accessibility, .someApps)
        XCTAssertFalse(now.accessibilityGranted)
    }

    func testAskingAgainAsksMacOSAndOnlyTheAppsOwnWindowsMay() throws {
        let h = EngineHarness(accessibilityTrusted: false)
        h.engine.start()
        defer { h.engine.stop() }
        let before = h.permissions.requests
        XCTAssertEqual(h.engine.execute(.requestAccessibility, from: .ui), .ok)
        XCTAssertEqual(h.permissions.requests, before + 1)
        guard case .denied = h.engine.execute(.requestAccessibility, from: .mcp) else { return XCTFail("asked for another program") }
        XCTAssertEqual(h.permissions.requests, before + 1)
    }

    func testTheWatchNoticesSingleAppsAndThenEveryApp() throws {
        let h = EngineHarness(accessibilityTrusted: false)
        h.engine.start()
        defer { h.engine.stop() }
        var seen: [AccessibilityAccess?] = []
        h.engine.onStatusChange = { seen.append($0.accessibility) }
        func wait(for access: AccessibilityAccess) {
            let end = Date().addingTimeInterval(6)
            while seen.last != .some(access), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            XCTAssertEqual(seen.last, .some(access))
        }
        h.permissions.someApps = true
        wait(for: .someApps)
        h.permissions.trusted = true
        wait(for: .all)
    }
}
