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

    private let lock = NSLock()
    private var storage: [Run] = []
    /// Where the marker is, to record whether it existed at each run.
    var markerURL: URL?
    /// What each run returns.
    var succeeds = true
    /// Runs wait for this, if set: shows that nobody else waits for them.
    var gate: DispatchSemaphore?

    var runs: [Run] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var jsons: [String] { runs.map(\.json) }

    func set(_ json: String, timeout: TimeInterval) -> Bool {
        gate?.wait()
        let existed = markerURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        lock.lock()
        storage.append(Run(json: json, markerExisted: existed))
        lock.unlock()
        return succeeds
    }
}

/// Security audit D5: hidutil remaps survive a crash; a marker lets the next start clear them.
final class HIDRemapTests: XCTestCase {
    private var root: URL!
    private var marker: URL!
    private var hidutil: FakeHIDUtil!
    private let fm = FileManager.default

    private let thisSession = LoginSession(bootTime: 1_700_000_000_000_000, auditSession: 100_001)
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

    private func controller(session: LoginSession? = nil, markerURL: URL? = nil) -> HIDRemapController {
        let session = session ?? thisSession
        return HIDRemapController(markerURL: markerURL ?? marker, hidutil: hidutil, currentSession: { session })
    }

    private func writeMarker(session: LoginSession?) throws {
        struct Marker: Encodable { var session: LoginSession? }
        try JSONEncoder().encode(Marker(session: session)).write(to: marker)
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

    func testAMarkerFromThisLoginSessionClearsTheRemaps() throws {
        try writeMarker(session: thisSession)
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

    func testAMarkerFromAnEarlierBootOrLoginIsOnlyRemoved() throws {
        // Those remaps ended with their session; remaps set since by someone else must stay.
        let earlier = [
            LoginSession(bootTime: thisSession.bootTime - 1, auditSession: thisSession.auditSession),
            LoginSession(bootTime: thisSession.bootTime, auditSession: thisSession.auditSession + 1)
        ]
        for session in earlier {
            try writeMarker(session: session)
            let remaps = controller()
            remaps.clearLeftovers()
            XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
            XCTAssertEqual(hidutil.jsons, [], "\(session)")
            XCTAssertFalse(markerExists, "\(session)")
        }
    }

    func testAMarkerThatCannotBeToldApartIsCleared() throws {
        // Unreadable marker, a marker without a session, or a system that does not say which session this is:
        // clearing is harmless if the remaps are gone already.
        try writeText("not json", to: marker)
        var remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        try writeMarker(session: nil)
        remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        try writeMarker(session: thisSession)
        remaps = HIDRemapController(markerURL: marker, hidutil: hidutil, currentSession: { nil })
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        XCTAssertEqual(hidutil.jsons, [clearJSON, clearJSON, clearJSON])
        XCTAssertFalse(markerExists)
    }

    func testAFailedClearAtStartKeepsTheMarker() throws {
        try writeMarker(session: thisSession)
        hidutil.succeeds = false
        let remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertTrue(markerExists)
    }

    func testTheCurrentLoginSessionIsKnown() {
        // Read-only system calls: boot time and the audit session.
        let session = LoginSession.current()
        XCTAssertNotNil(session)
        XCTAssertEqual(session, LoginSession.current(), "stable within one process")
    }
}

/// The engine and the marker together.
final class HIDRemapEngineTests: XCTestCase {
    private let session = LoginSession(bootTime: 1_700_000_000_000_000, auditSession: 100_001)
    private let capsToEscape = [HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)]
    private let clearJSON = HIDKeyRemap.hidutilJSON([])
    private let fm = FileManager.default

    private func harness(_ hidutil: FakeHIDUtil, root: URL? = nil) -> EngineHarness {
        let session = self.session
        let h = EngineHarness(root: root, hidutil: hidutil, loginSession: { session })
        hidutil.markerURL = h.store.hidRemapMarkerURL
        h.keyboard.handlesRemaps = true
        return h
    }

    private func writeMarker(in store: ConfigFolderStore) throws {
        struct Marker: Encodable { var session: LoginSession }
        try JSONEncoder().encode(Marker(session: session)).write(to: store.hidRemapMarkerURL)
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
        XCTAssertFalse(h.keyboard.isRunning)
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
        XCTAssertTrue(h.keyboard.isRunning)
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
        let remaps = HIDRemapController(markerURL: store.hidRemapMarkerURL, hidutil: hidutil, currentSession: { nil })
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
