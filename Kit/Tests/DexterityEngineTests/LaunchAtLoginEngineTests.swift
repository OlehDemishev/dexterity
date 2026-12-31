import XCTest
import DexterityCore
@testable import DexterityEngine

/// Launch at login (issue #8) through Engine.execute, with a fake login item. Never touches SMAppService.
final class LaunchAtLoginEngineTests: XCTestCase {
    private var harnesses: [EngineHarness] = []

    override func tearDown() {
        harnesses.forEach { $0.tearDown() }
        harnesses = []
        super.tearDown()
    }

    /// A started engine. Torn down after the test.
    private func start(
        trusted: Bool = true,
        state: LaunchAtLoginState = .disabled,
        autoEnable: Bool = false,
        loginItem: FakeLoginItem? = nil,
        root: URL? = nil
    ) -> EngineHarness {
        let h = EngineHarness(
            accessibilityTrusted: trusted,
            loginItem: loginItem ?? FakeLoginItem(state: state),
            autoEnableLaunchAtLogin: autoEnable,
            root: root
        )
        harnesses.append(h)
        h.engine.start()
        return h
    }

    private func status(_ h: EngineHarness) -> EngineStatus {
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else {
            XCTFail("getStatus did not return status")
            return EngineStatus()
        }
        return status
    }

    /// The flag as written in config.json, not as the engine holds it in memory.
    private func defaultAppliedOnDisk(_ h: EngineHarness) throws -> Bool {
        guard FileManager.default.fileExists(atPath: h.store.configURL.path) else { return false }
        let data = try Data(contentsOf: h.store.configURL)
        return try JSONDecoder().decode(AppSettings.self, from: data).launchAtLoginDefaultApplied
    }

    // MARK: - The command

    func testTurningOnRegisters() throws {
        let h = start()
        XCTAssertEqual(h.engine.execute(.setLaunchAtLogin(enabled: true), from: .ui), .ok)
        XCTAssertEqual(h.loginItem.registerCount, 1)
        XCTAssertEqual(status(h).launchAtLogin, .enabled)
        XCTAssertTrue(try defaultAppliedOnDisk(h))
    }

    func testTurningOffUnregisters() throws {
        let h = start(state: .enabled)
        XCTAssertEqual(h.engine.execute(.setLaunchAtLogin(enabled: false), from: .ui), .ok)
        XCTAssertEqual(h.loginItem.unregisterCount, 1)
        XCTAssertEqual(status(h).launchAtLogin, .disabled)
        XCTAssertTrue(try defaultAppliedOnDisk(h))
    }

    func testNothingHappensWhenAlreadyInThatState() {
        let on = start(state: .enabled)
        XCTAssertEqual(on.engine.execute(.setLaunchAtLogin(enabled: true), from: .ui), .ok)
        XCTAssertEqual(on.loginItem.registerCount, 0)
        XCTAssertEqual(on.loginItem.unregisterCount, 0)

        let off = start(state: .disabled)
        XCTAssertEqual(off.engine.execute(.setLaunchAtLogin(enabled: false), from: .ui), .ok)
        XCTAssertEqual(off.loginItem.registerCount, 0)
        XCTAssertEqual(off.loginItem.unregisterCount, 0)

        // Waiting for approval counts as on: turning it on again does not register twice.
        let pending = start(state: .requiresApproval)
        XCTAssertEqual(pending.engine.execute(.setLaunchAtLogin(enabled: true), from: .ui), .ok)
        XCTAssertEqual(pending.loginItem.registerCount, 0)
    }

    func testTurningOffWhileWaitingForApprovalUnregisters() {
        let h = start(state: .requiresApproval)
        XCTAssertEqual(h.engine.execute(.setLaunchAtLogin(enabled: false), from: .ui), .ok)
        XCTAssertEqual(h.loginItem.unregisterCount, 1)
        XCTAssertEqual(status(h).launchAtLogin, .disabled)
    }

    func testFailedRegisterFailsAndDoesNotMarkTheDefault() throws {
        let item = FakeLoginItem(state: .disabled)
        item.registerFails = true
        let h = start(loginItem: item)
        guard case .failed(let message) = h.engine.execute(.setLaunchAtLogin(enabled: true), from: .ui) else {
            return XCTFail("expected .failed")
        }
        XCTAssertTrue(message.contains("Could not change Open at Login"))
        XCTAssertEqual(status(h).launchAtLogin, .disabled)
        // Not a choice: the first-setup default can still apply later.
        XCTAssertFalse(h.engine.settings.launchAtLoginDefaultApplied)
        XCTAssertFalse(try defaultAppliedOnDisk(h))
    }

    func testFailedUnregisterFails() {
        let item = FakeLoginItem(state: .enabled)
        item.unregisterFails = true
        let h = start(loginItem: item)
        guard case .failed = h.engine.execute(.setLaunchAtLogin(enabled: false), from: .ui) else {
            return XCTFail("expected .failed")
        }
        XCTAssertEqual(status(h).launchAtLogin, .enabled)
    }

    // MARK: - The one-time default

    func testDefaultEnablesOnceAtStartAndIsRemembered() throws {
        let h = start(autoEnable: true)
        XCTAssertEqual(h.loginItem.registerCount, 1)
        XCTAssertEqual(status(h).launchAtLogin, .enabled)
        XCTAssertTrue(h.engine.settings.launchAtLoginDefaultApplied)
        XCTAssertTrue(try defaultAppliedOnDisk(h))
    }

    func testDefaultIsNotRepeatedOnNextStartAfterUserTurnedItOff() throws {
        let item = FakeLoginItem(state: .disabled)
        let first = EngineHarness(loginItem: item, autoEnableLaunchAtLogin: true)
        first.engine.start()
        XCTAssertEqual(item.registerCount, 1)
        first.engine.stop()

        // The user turns it off in System Settings → Login Items, then Dexterity starts again.
        item.state = .disabled
        let second = start(autoEnable: true, loginItem: item, root: first.root)
        XCTAssertEqual(item.registerCount, 1)
        XCTAssertEqual(status(second).launchAtLogin, .disabled)
    }

    func testDefaultOnlyRemembersWhenAlreadyOn() throws {
        let h = start(state: .requiresApproval, autoEnable: true)
        XCTAssertEqual(h.loginItem.registerCount, 0)
        XCTAssertTrue(try defaultAppliedOnDisk(h))
    }

    func testNoDefaultWhenAutoEnableIsNotAllowed() throws {
        let h = start(autoEnable: false)
        XCTAssertEqual(h.loginItem.registerCount, 0)
        XCTAssertEqual(status(h).launchAtLogin, .disabled)
        XCTAssertFalse(try defaultAppliedOnDisk(h))
    }

    func testNoDefaultWithoutAccessibility() throws {
        let h = start(trusted: false, autoEnable: true)
        XCTAssertEqual(h.loginItem.registerCount, 0)
        XCTAssertFalse(try defaultAppliedOnDisk(h))
    }

    // MARK: - Status

    func testGetStatusReadsFreshStateWithoutPublishing() {
        let h = start(state: .disabled)
        var published = 0
        h.engine.onStatusChange = { _ in published += 1 }

        // Changed in System Settings while Dexterity runs.
        h.loginItem.state = .requiresApproval
        XCTAssertEqual(status(h).launchAtLogin, .requiresApproval)
        h.loginItem.state = .enabled
        XCTAssertEqual(status(h).launchAtLogin, .enabled)
        XCTAssertEqual(published, 0)
    }

    // MARK: - Transports (ADR-0016)

    func testTransports() {
        let h = start()
        let on = Command.setLaunchAtLogin(enabled: true)

        XCTAssertEqual(h.engine.execute(on, from: .url), .denied(reason: "url may not: \(on.summary)"))
        XCTAssertEqual(h.loginItem.registerCount, 0)

        XCTAssertEqual(h.engine.execute(on, from: .mcp, confirmed: true), .denied(reason: "mcp may not: \(on.summary)"))
        XCTAssertEqual(h.engine.execute(on, from: .http), .denied(reason: "http may not: \(on.summary)"))
        XCTAssertEqual(h.loginItem.registerCount, 0)

        XCTAssertEqual(h.engine.execute(on, from: .cli), .ok)
        XCTAssertEqual(h.loginItem.registerCount, 1)
    }
}
