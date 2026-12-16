import XCTest
@testable import DexterityCore

final class LaunchAtLoginDefaultTests: XCTestCase {
    private func decide(
        applied: Bool = false,
        granted: Bool = true,
        allowed: Bool = true,
        current: LaunchAtLoginState = .disabled
    ) -> LaunchAtLoginDefault.Decision {
        LaunchAtLoginDefault.decide(
            alreadyApplied: applied,
            accessibilityGranted: granted,
            autoEnableAllowed: allowed,
            current: current
        )
    }

    func testEnablesOnceAfterFirstSuccessfulSetup() {
        XCTAssertEqual(decide(current: .disabled), .enable)
        // SMAppService reports notFound for some apps that were never registered: still turn it on.
        XCTAssertEqual(decide(current: .unavailable), .enable)
    }

    func testWaitsUntilAccessibilityIsGranted() {
        XCTAssertEqual(decide(granted: false), .wait)
    }

    func testNeverAgainOnceApplied() {
        // The user turned it off later, here or in System Settings.
        for state in [LaunchAtLoginState.disabled, .unavailable, .enabled, .requiresApproval] {
            XCTAssertEqual(decide(applied: true, current: state), .wait)
        }
    }

    func testDebugBuildsDoNotAutoEnable() {
        XCTAssertEqual(decide(allowed: false), .wait)
        XCTAssertEqual(decide(allowed: false, current: .enabled), .wait)
    }

    func testAlreadyOnIsOnlyRemembered() {
        XCTAssertEqual(decide(current: .enabled), .markApplied)
        XCTAssertEqual(decide(current: .requiresApproval), .markApplied)
    }

    func testToggleShowsOnWhileWaitingForApproval() {
        XCTAssertTrue(LaunchAtLoginState.enabled.isOn)
        XCTAssertTrue(LaunchAtLoginState.requiresApproval.isOn)
        XCTAssertFalse(LaunchAtLoginState.disabled.isOn)
        XCTAssertFalse(LaunchAtLoginState.unavailable.isOn)
    }

    func testStatusCarriesLaunchAtLoginAsJSON() throws {
        let status = EngineStatus(launchAtLogin: .requiresApproval)
        let decoded = try JSONDecoder().decode(EngineStatus.self, from: JSONEncoder().encode(status))
        XCTAssertEqual(decoded.launchAtLogin, .requiresApproval)
    }
}
