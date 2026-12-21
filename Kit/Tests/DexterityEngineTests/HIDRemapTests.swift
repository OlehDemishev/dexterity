import XCTest
import DexterityCore
@testable import DexterityEngine

/// hidutil as the tests see it: records every run, never changes the Mac's key mapping.
final class FakeHIDUtil: HIDUtilRunning {
    struct Run: Equatable {
        var json: String
        /// Whether the remap marker existed when hidutil ran.
        var markerExisted: Bool
    }

    // Set by the test thread, read on the controller's queue: all behind the lock.
    private let lock = NSLock()
    private var storage: [Run] = []
    private var _markerURL: URL?
    private var _succeeds = true
    private var _gate: DispatchSemaphore?

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Where the marker is, to record whether it existed at each run.
    var markerURL: URL? {
        get { locked { _markerURL } }
        set { locked { _markerURL = newValue } }
    }
    /// What each run returns.
    var succeeds: Bool {
        get { locked { _succeeds } }
        set { locked { _succeeds = newValue } }
    }
    /// Runs wait for this, if set: shows that nobody else waits for them.
    var gate: DispatchSemaphore? {
        get { locked { _gate } }
        set { locked { _gate = newValue } }
    }

    var runs: [Run] { locked { storage } }
    var jsons: [String] { runs.map(\.json) }

    func set(_ json: String, timeout: TimeInterval) -> Bool {
        gate?.wait()
        let existed = markerURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        return locked {
            storage.append(Run(json: json, markerExisted: existed))
            return _succeeds
        }
    }
}

/// A key tap that installs nothing.
final class FakeKeyTap: KeyTapping {
    var onKey: ((KeyCombo) -> Bool)?
    var swallowsKey: (() -> Bool)?
    var onKeyEvent: ((KeyEvent) -> KeyDecision)?
    var onDisabled: (() -> Void)?
    private(set) var isRunning = false
    func start(on runLoop: CFRunLoop) -> Bool {
        isRunning = true
        return true
    }
    func stop() { isRunning = false }
}

/// Security audit D5: hidutil remaps survive a crash; a marker lets the next start clear them.
final class HIDRemapTests: XCTestCase {
    private var root: URL!
    private var marker: URL!
    private var hidutil: FakeHIDUtil!
    private let fm = FileManager.default

    private let thisBoot = "6478DCB3-0000-4000-8000-000000000001"
    private let capsToEscape = [HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)]
    private var applyJSON: String { HIDKeyRemap.hidutilJSON(capsToEscape) }
    private let clearJSON = HIDKeyRemap.hidutilJSON([])

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        marker = root.appendingPathComponent("marker.json")
        hidutil = FakeHIDUtil()
        hidutil.markerURL = marker
    }

    override func tearDown() {
        hidutil.gate = nil
        try? fm.removeItem(at: root)
        super.tearDown()
    }

    private func controller(boot: String? = nil, markerURL: URL? = nil) -> HIDRemapController {
        let boot = boot ?? thisBoot
        return HIDRemapController(markerURL: markerURL ?? marker, hidutil: hidutil, currentBoot: { boot })
    }

    private func writeMarker(boot: String?) throws {
        struct Marker: Encodable { var bootSessionUUID: String? }
        try JSONEncoder().encode(Marker(bootSessionUUID: boot)).write(to: marker)
    }

    private var markerExists: Bool { fm.fileExists(atPath: marker.path) }

    // MARK: - Applying and clearing

    func testTheMarkerIsWrittenBeforeRemapsAreApplied() {
        let remaps = controller()
        remaps.apply(capsToEscape)
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.runs, [.init(json: applyJSON, markerExisted: true)],
                       "a crash right after hidutil ran must find the marker")
        XCTAssertTrue(markerExists)
    }

    func testRemapsAreNotAppliedWhenTheMarkerCannotBeWritten() throws {
        // The marker's folder is a file, so the marker cannot be written.
        let notAFolder = root.appendingPathComponent("state")
        try writeText("x", to: notAFolder)
        let remaps = controller(markerURL: notAFolder.appendingPathComponent("marker.json"))
        remaps.apply(capsToEscape)
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [], "remaps nothing would clear after a crash are not applied")
    }

    func testClearingRemovesTheMarkerOnlyWhenItSucceeded() {
        let remaps = controller()
        remaps.apply(capsToEscape)
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        hidutil.succeeds = false
        remaps.clear()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertTrue(markerExists, "clearing failed: the next start tries again")

        hidutil.succeeds = true
        remaps.clear()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertFalse(markerExists)
        XCTAssertEqual(hidutil.jsons, [applyJSON, clearJSON, clearJSON])
    }

    func testNothingWaitsForHidutil() {
        let gate = DispatchSemaphore(value: 0)
        hidutil.gate = gate
        let remaps = controller()
        let started = Date()
        remaps.apply(capsToEscape)
        remaps.clear()
        remaps.clearLeftovers()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "the caller (main thread) never waits for hidutil")
        XCTAssertFalse(remaps.waitUntilIdle(timeout: 0.1), "still running, and waiting gives up")
        gate.signal()
        gate.signal()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [applyJSON, clearJSON], "in the order asked; nothing left to clear at the end")
    }

    func testConfiguredRemapsAreReadFromTheKeyboardModulesOption() throws {
        XCTAssertEqual(HIDRemapController.configuredRemaps(ModuleSettings()), [])
        XCTAssertEqual(HIDRemapController.configuredRemaps(ModuleSettings(options: ["hidRemaps": "not json"])), [])
        XCTAssertEqual(HIDRemapController.configuredRemaps(ModuleSettings(options: ["hidRemaps": "[]"])), [])
        let json = String(decoding: try JSONEncoder().encode(capsToEscape), as: UTF8.self)
        XCTAssertEqual(HIDRemapController.configuredRemaps(ModuleSettings(options: ["hidRemaps": json])), capsToEscape)
    }

    // MARK: - The next start

    func testWithoutAMarkerHidutilIsNeverRunAtStart() {
        // Remaps the user set with hidutil outside Dexterity stay.
        let remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [])
    }

    func testAMarkerFromThisBootClearsTheRemaps() throws {
        // Also after a logout and login: the remaps last until restart (TN2450).
        try writeMarker(boot: thisBoot)
        let remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.runs, [.init(json: clearJSON, markerExisted: true)])
        XCTAssertFalse(markerExists)
    }

    func testAMarkerLeftByACrashIsCleared() throws {
        // A run applies remaps and "crashes": it never clears. The next run, same session, clears them.
        let crashed = controller()
        crashed.apply(capsToEscape)
        XCTAssertTrue(crashed.waitUntilIdle(timeout: 5))

        let next = controller()
        next.clearLeftovers()
        XCTAssertTrue(next.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [applyJSON, clearJSON])
        XCTAssertFalse(markerExists)
    }

    func testAMarkerFromAnEarlierBootIsOnlyRemoved() throws {
        // A restart ended those remaps; remaps set since by someone else must stay.
        try writeMarker(boot: "6478DCB3-0000-4000-8000-000000000002")
        let remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(markerExists)
    }

    func testClearingWithNothingAppliedRunsNoHidutil() throws {
        // The marker could not be written, so nothing was applied: the remaps that are on are someone else's.
        let notAFolder = root.appendingPathComponent("state")
        try writeText("x", to: notAFolder)
        let remaps = controller(markerURL: notAFolder.appendingPathComponent("marker.json"))
        remaps.apply(capsToEscape)
        remaps.clear()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [])

        // Nor without a marker from an earlier run.
        let fresh = controller()
        fresh.clear()
        XCTAssertTrue(fresh.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [])
    }

    func testAFailedApplyIsStillCleared() {
        // A failed or timed-out hidutil may have changed the mapping anyway.
        hidutil.succeeds = false
        let remaps = controller()
        remaps.apply(capsToEscape)
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        hidutil.succeeds = true
        remaps.clear()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [applyJSON, clearJSON])
        XCTAssertFalse(markerExists)
    }

    func testAMarkerThatCannotBeToldApartIsCleared() throws {
        // Unreadable marker, a marker without a session, or a system that does not say which session this is:
        // clearing is harmless if the remaps are gone already.
        try writeText("not json", to: marker)
        var remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        try writeMarker(boot: nil)
        remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        try writeMarker(boot: thisBoot)
        remaps = HIDRemapController(markerURL: marker, hidutil: hidutil, currentBoot: { nil })
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        XCTAssertEqual(hidutil.jsons, [clearJSON, clearJSON, clearJSON])
        XCTAssertFalse(markerExists)
    }

    func testAFailedClearAtStartKeepsTheMarker() throws {
        try writeMarker(boot: thisBoot)
        hidutil.succeeds = false
        let remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertTrue(markerExists)
    }

    func testTheCurrentBootIsKnown() throws {
        // A read-only sysctl.
        let boot = try XCTUnwrap(BootSession.current())
        XCTAssertNotNil(UUID(uuidString: boot), boot)
        XCTAssertEqual(boot, BootSession.current())
    }

    // MARK: - The real runner, with a script in place of hidutil

    private func script(_ body: String) throws -> URL {
        let url = root.appendingPathComponent("fake-hidutil-\(UUID().uuidString).sh")
        try writeText("#!/bin/sh\n" + body + "\n", to: url)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func testTheRunnerReportsTheExitStatus() throws {
        XCTAssertTrue(SystemHIDUtil(executableURL: try script("exit 0")).set(clearJSON, timeout: 5))
        XCTAssertFalse(SystemHIDUtil(executableURL: try script("exit 3")).set(clearJSON, timeout: 5))
    }

    func testARunThatTimesOutIsEndedBeforeTheNextOne() throws {
        // Ignores SIGTERM, so it takes SIGKILL too.
        let pidFile = root.appendingPathComponent("pid")
        let runner = SystemHIDUtil(executableURL: try script("trap '' TERM\necho $$ > '\(pidFile.path)'\nwhile :; do sleep 1; done"))
        // Long enough for the script to start and write its pid on a busy machine: with 0.5 s a CI runner
        // once ended it before that, and the test failed on reading the file, not on what it checks.
        let timeout = 3.0
        let started = Date()
        XCTAssertFalse(runner.set(clearJSON, timeout: timeout))
        XCTAssertLessThan(Date().timeIntervalSince(started), timeout + 2 * SystemHIDUtil.killGrace + 1)
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(kill(pid, 0), -1, "no hidutil left running to set its mapping later")
        XCTAssertEqual(errno, ESRCH)
    }
}

/// The engine and the marker together.
final class HIDRemapEngineTests: XCTestCase {
    private let boot = "6478DCB3-0000-4000-8000-000000000001"
    private let capsToEscape = [HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)]
    private let clearJSON = HIDKeyRemap.hidutilJSON([])
    private let fm = FileManager.default

    /// The real `KeyboardModule`, with a fake tap and permission.
    private var keyboard: KeyboardModule!

    private func harness(_ hidutil: FakeHIDUtil, root: URL? = nil) -> EngineHarness {
        let boot = self.boot
        keyboard = KeyboardModule(tap: FakeKeyTap(), permissionsGranted: { true })
        let h = EngineHarness(root: root, hidutil: hidutil, bootSession: { boot }, keyboardModule: keyboard)
        hidutil.markerURL = h.store.hidRemapMarkerURL
        return h
    }

    private func writeMarker(in store: ConfigFolderStore) throws {
        struct Marker: Encodable { var bootSessionUUID: String }
        try JSONEncoder().encode(Marker(bootSessionUUID: boot)).write(to: store.hidRemapMarkerURL)
    }

    private func configureRemaps(_ store: ConfigFolderStore, enabled: Bool = true) throws {
        let json = String(decoding: try JSONEncoder().encode(capsToEscape), as: UTF8.self)
        store.save(ModuleSettings(enabled: enabled, options: ["hidRemaps": json]), id: "keyboard")
    }

    func testLeftoversAreClearedAtStartWhenNoRemapsAreConfigured() throws {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        try writeMarker(in: h.store)
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [clearJSON])
        XCTAssertFalse(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))
    }

    func testLeftoversAreClearedWhenTheKeyboardModuleIsOff() throws {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        try configureRemaps(h.store, enabled: false)
        try writeMarker(in: h.store)
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertFalse(keyboard.isRunning)
        XCTAssertEqual(hidutil.jsons, [clearJSON], "configured, but the module is off: nothing applies them")
        XCTAssertFalse(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))
    }

    func testConfiguredRemapsAreAppliedAfterLeftoversAreCleared() throws {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        try configureRemaps(h.store)
        try writeMarker(in: h.store)
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [clearJSON, HIDKeyRemap.hidutilJSON(capsToEscape)])
        XCTAssertTrue(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path), "applied again: the marker stays")
    }

    func testANormalStartWithoutAMarkerRunsNoHidutil() {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [])
    }

    func testStartDoesNotWaitForHidutil() throws {
        let hidutil = FakeHIDUtil()
        let gate = DispatchSemaphore(value: 0)
        hidutil.gate = gate
        let h = harness(hidutil)
        defer {
            // Leftover clear, apply, and the clear on stop.
            (0..<3).forEach { _ in gate.signal() }
            h.tearDown()
        }
        try configureRemaps(h.store)
        try writeMarker(in: h.store)
        let started = Date()
        h.engine.start()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        XCTAssertTrue(keyboard.isRunning)
    }

    func testQuitClearsAndRemovesTheMarkerBeforeReturning() throws {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        try configureRemaps(h.store)
        h.engine.start()
        h.engine.stop()
        // No waiting here: stop (Quit) waited.
        XCTAssertEqual(hidutil.jsons, [HIDKeyRemap.hidutilJSON(capsToEscape), clearJSON])
        XCTAssertFalse(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))
    }

    func testTurningTheKeyboardModuleOffClearsTheRemaps() throws {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        try configureRemaps(h.store)
        h.engine.start()
        h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons.last, clearJSON)
        XCTAssertFalse(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))
    }

    func testTheKeyboardModuleAppliesNothingWithoutPermission() throws {
        let hidutil = FakeHIDUtil()
        let boot = self.boot
        let denied = KeyboardModule(tap: FakeKeyTap(), permissionsGranted: { false })
        let h = EngineHarness(hidutil: hidutil, bootSession: { boot }, keyboardModule: denied)
        defer { h.tearDown() }
        try configureRemaps(h.store)
        h.engine.start()
        h.engine.stop()
        XCTAssertFalse(denied.isRunning)
        XCTAssertEqual(hidutil.jsons, [], "not started: nothing applied, so nothing to clear")
    }

    func testTheMarkerIsNotWatchedConfig() throws {
        // Writing and removing the marker never looks like an outside edit of the config folder.
        let root = makeTempRoot()
        defer { try? fm.removeItem(at: root) }
        let clock = TestClock()
        let store = makeStore(root: root, clock: clock)
        defer { store.stopWatching() }
        clock.advance(10) // past the quiet period: any event in a watched folder would count
        let reloaded = expectation(description: "no reload")
        reloaded.isInverted = true
        store.watch { reloaded.fulfill() }

        let hidutil = FakeHIDUtil()
        let remaps = HIDRemapController(markerURL: store.hidRemapMarkerURL, hidutil: hidutil, currentBoot: { nil })
        remaps.apply(capsToEscape)
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertTrue(fm.fileExists(atPath: store.hidRemapMarkerURL.path))
        remaps.clear()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertFalse(fm.fileExists(atPath: store.hidRemapMarkerURL.path))
        wait(for: [reloaded], timeout: 1.0)
    }

    func testTheStateFolderExistsBeforeAnythingIsWatched() {
        let root = makeTempRoot()
        defer { try? fm.removeItem(at: root) }
        let store = makeStore(root: root, clock: TestClock())
        var isDirectory: ObjCBool = false
        XCTAssertTrue(fm.fileExists(atPath: store.stateDirectory.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(store.hidRemapMarkerURL.deletingLastPathComponent().standardizedFileURL,
                       store.stateDirectory.standardizedFileURL)
    }

    func testTheDefaultDependenciesNeverRunHidutil() {
        XCTAssertFalse(NoHIDUtil().set(HIDKeyRemap.hidutilJSON([]), timeout: 1))
        XCTAssertTrue(EngineDependencies.live.hidutil is SystemHIDUtil)
    }
}
