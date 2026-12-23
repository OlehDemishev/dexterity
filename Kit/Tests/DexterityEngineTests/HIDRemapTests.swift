import XCTest
import DexterityCore
@testable import DexterityEngine

/// hidutil as the tests see it: a small set of services, each with its own `UserKeyMapping`, answering `--get`,
/// `--set` and `list` with `--matching` the way the real tool does (rows filtered by the matching; a set changes
/// only the services matched). Records every set; never reads or changes the Mac's key mapping.
final class FakeHIDUtil: HIDUtilRunning {
    struct Run: Equatable {
        var json: String
        /// Whether the remap marker existed when hidutil ran.
        var markerExisted: Bool
    }

    struct Service: Equatable {
        var registryID: String
        var vendorID: UInt64 = 0
        var productID: UInt64 = 0
        /// Above 32 bits: a Bluetooth Low Energy location, which no `LocationID` matching selects.
        var locationID: UInt64 = 0
        var usagePage = 1
        var usage = 6
        var transport = "USB"
        var builtIn = false
        var mapping: [HIDMappingEntry] = []
        var isKeyboard: Bool { usagePage == 1 && usage == 6 }
    }

    // Set by the test thread, read on the controller's queue: all behind the lock.
    private let lock = NSLock()
    private var storage: [Run] = []
    private var matchings: [String?] = []
    private var _markerURL: URL?
    private var _succeeds = true
    private var _gate: DispatchSemaphore?
    private var _services: [Service] = FakeHIDUtil.defaultServices
    private var _getOutput: String?
    private var _getSucceeds = true
    private var _listSucceeds = true
    private var _changesEvenWhenFailing = false
    private var _gets = 0
    private var getMatchingStorage: [String?] = []
    private var _failSet: ((String?) -> Bool)?
    private var _lists = 0
    private var _listOutput: String?

    /// A Mac with one keyboard and two services that are not keyboards.
    static let defaultServices: [Service] = [
        Service(registryID: "100000858", locationID: 0x5452_3564, usagePage: 65280, usage: 5),
        Service(registryID: "100000a01", vendorID: 0x1234, productID: 0x0001, locationID: 0x0100_0000),
        Service(registryID: "100000b02", vendorID: 0x5ac, productID: 0x0324, locationID: 0x4299_6721, usagePage: 65280, usage: 11),
    ]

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
    /// What each set returns.
    var succeeds: Bool {
        get { locked { _succeeds } }
        set { locked { _succeeds = newValue } }
    }
    /// Sets wait for this, if set: shows that nobody else waits for them.
    var gate: DispatchSemaphore? {
        get { locked { _gate } }
        set { locked { _gate = newValue } }
    }
    var services: [Service] {
        get { locked { _services } }
        set { locked { _services = newValue } }
    }
    /// The mapping of the first keyboard: what other apps (or an earlier run) set on it.
    var mapping: [HIDMappingEntry] {
        get { locked { _services.first(where: \.isKeyboard)?.mapping ?? [] } }
        set { locked { if let i = _services.firstIndex(where: \.isKeyboard) { _services[i].mapping = newValue } } }
    }
    func mapping(of registryID: String) -> [HIDMappingEntry]? {
        locked { _services.first { $0.registryID == registryID }?.mapping }
    }
    /// What every `get` prints instead of the table, if set.
    var getOutput: String? {
        get { locked { _getOutput } }
        set { locked { _getOutput = newValue } }
    }
    var getSucceeds: Bool {
        get { locked { _getSucceeds } }
        set { locked { _getSucceeds = newValue } }
    }
    var listSucceeds: Bool {
        get { locked { _listSucceeds } }
        set { locked { _listSucceeds = newValue } }
    }
    /// A failed `set` changes the mapping anyway (a hidutil that timed out may have).
    var changesEvenWhenFailing: Bool {
        get { locked { _changesEvenWhenFailing } }
        set { locked { _changesEvenWhenFailing = newValue } }
    }
    /// A set with this `--matching` fails (and changes nothing) while this says so.
    var failSet: ((String?) -> Bool)? {
        get { locked { _failSet } }
        set { locked { _failSet = newValue } }
    }
    /// The `--matching` of every get, in order.
    var getMatchings: [String?] { locked { getMatchingStorage } }
    /// What every `list` prints instead of the table, if set (a layout the tests make by hand).
    var listOutput: String? {
        get { locked { _listOutput } }
        set { locked { _listOutput = newValue } }
    }
    var gets: Int { locked { _gets } }
    var lists: Int { locked { _lists } }

    var runs: [Run] { locked { storage } }
    var jsons: [String] { runs.map(\.json) }
    /// The `--matching` of every set, in order.
    var setMatchings: [String?] { locked { matchings } }

    func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool {
        gate?.wait()
        let existed = markerURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        return locked {
            storage.append(Run(json: json, markerExisted: existed))
            matchings.append(matching)
            if _failSet?(matching) == true { return false }
            if _succeeds || _changesEvenWhenFailing {
                let entries = Self.entries(inSetJSON: json)
                for i in _services.indices where Self.matches(_services[i], matching) { _services[i].mapping = entries }
            }
            return _succeeds
        }
    }

    func get(matching: String?, timeout: TimeInterval) -> String? {
        locked {
            _gets += 1
            getMatchingStorage.append(matching)
            guard _getSucceeds else { return nil }
            if let output = _getOutput { return output }
            let rows = _services.filter { Self.matches($0, matching) }
            guard !rows.isEmpty else { return "" }  // the real tool prints nothing when nothing matches
            return Self.table(rows)
        }
    }

    func list(timeout: TimeInterval) -> String? {
        locked {
            _lists += 1
            guard _listSucceeds else { return nil }
            if let output = _listOutput { return output }
            // Columns at the header's offsets, as the real tool aligns them.
            let header = "VendorID ProductID LocationID         UsagePage Usage RegistryID       Transport            Class                                Product                              UserClass               Built-In "
            func row(_ vendor: String, _ product: String, _ location: String, _ page: Int, _ usage: Int, _ id: String,
                     _ transport: String, builtIn: Bool = false) -> String {
                func pad(_ text: String, _ width: Int) -> String { text + String(repeating: " ", count: max(1, width - text.count)) }
                return pad(vendor, 9) + pad(product, 10) + pad(location, 19) + pad("\(page)", 10) + pad("\(usage)", 6)
                    + pad("0x" + id, 17) + pad(transport, 21) + pad("SomeClass", 37) + pad("Some Product", 37) + pad("(null)", 24) + (builtIn ? "1" : "0")
            }
            func hex(_ n: UInt64) -> String { "0x" + String(n, radix: 16) }
            var text = "Services:\n" + header + "\n"
            for s in _services {
                text += row(hex(s.vendorID), hex(s.productID), hex(s.locationID), s.usagePage, s.usage, s.registryID, s.transport, builtIn: s.builtIn) + "\n"
                // A keyboard also has a device row (another registry id) that no matching ever selects.
                if s.isKeyboard {
                    text += row(hex(s.vendorID), hex(s.productID), hex(s.locationID & 0xffff_ffff), s.usagePage, s.usage, s.registryID + "0", s.transport) + "\n"
                }
            }
            return text + "\nDevices:\nVendorID ProductID LocationID UsagePage Usage Transport Class Product\n"
        }
    }

    /// The table `hidutil property --get UserKeyMapping` prints, in the real tool's layout.
    static func table(_ rows: [Service]) -> String {
        var text = "RegistryID  Key                   Value\n"
        for row in rows {
            if row.mapping.isEmpty {
                text += "\(row.registryID)   UserKeyMapping   (null)\n"
                continue
            }
            let items = row.mapping.map {
                "        {\n        HIDKeyboardModifierMappingDst = \($0.dst);\n        HIDKeyboardModifierMappingSrc = \($0.src);\n    }"
            }
            text += "\(row.registryID)   UserKeyMapping   (\n" + items.joined(separator: ",\n") + "\n)\n"
        }
        return text
    }

    /// `--matching`: nil is every service, "keyboard" the keyboards, JSON a dictionary or an array of them (any
    /// of). Only the keys hidutil's help lists that Dexterity uses; anything else matches nothing.
    static func matches(_ service: Service, _ matching: String?) -> Bool {
        guard let matching else { return true }
        if matching == "keyboard" { return service.isKeyboard }
        guard let object = try? JSONSerialization.jsonObject(with: Data(matching.utf8)) else { return false }
        let dictionaries = (object as? [[String: Any]]) ?? (object as? [String: Any]).map { [$0] } ?? []
        return dictionaries.contains { dictionary in
            !dictionary.isEmpty && dictionary.allSatisfy { key, value in
                guard let number = (value as? NSNumber)?.uint64Value else { return false }
                switch key {
                case "VendorID": return service.vendorID == number
                case "ProductID": return service.productID == number
                case "LocationID": return service.locationID == number && service.locationID <= UInt64(UInt32.max)
                case "PrimaryUsagePage": return UInt64(service.usagePage) == number
                case "PrimaryUsage": return UInt64(service.usage) == number
                default: return false
                }
            }
        }
    }

    private static func entries(inSetJSON json: String) -> [HIDMappingEntry] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let items = object["UserKeyMapping"] as? [[String: UInt64]] else { return [] }
        return items.map { HIDMappingEntry(src: $0["HIDKeyboardModifierMappingSrc"] ?? 0, dst: $0["HIDKeyboardModifierMappingDst"] ?? 0) }
    }
}

/// A key tap that installs nothing.
final class FakeKeyTap: KeyTapping {
    var onKey: ((KeyCombo) -> Bool)?
    var swallowsKey: (() -> Bool)?
    var onKeyEvent: ((KeyEvent) -> KeyDecision)?
    var onDisabled: (() -> Void)?
    var onDelayedKey: (() -> Void)?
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

    /// What another app (BetterDisplay) maps: a brightness key of the consumer page to F14.
    private let otherApp = HIDMappingEntry(src: 0xC_0000_0040, dst: 0x7_0000_0069)
    private var ours: HIDMappingEntry { HIDMappingEntry(HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)) }

    /// A marker as Dexterity writes it now; `added: nil` is one written before #67 (no list).
    private func writeMarker(boot: String?, added: [HIDMappingEntry]? = nil) throws {
        struct Marker: Encodable { var bootSessionUUID: String?; var groups: [HIDMarkerGroup]? }
        let groups = added.map { [HIDMarkerGroup(matching: "keyboard", entries: $0, services: nil)] }
        try JSONEncoder().encode(Marker(bootSessionUUID: boot, groups: groups)).write(to: marker)
    }

    private func markerEntries() throws -> [HIDMappingEntry]? {
        struct Marker: Decodable { var groups: [HIDMarkerGroup]? }
        return try JSONDecoder().decode(Marker.self, from: Data(contentsOf: marker)).groups?.flatMap(\.entries)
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
        try writeMarker(boot: thisBoot, added: [ours])
        hidutil.mapping = [ours]
        let remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.runs, [.init(json: clearJSON, markerExisted: true)])
        XCTAssertEqual(hidutil.mapping, [])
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
        hidutil.changesEvenWhenFailing = true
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
        // A marker without a session, or a system that does not say which session this is: removing our
        // entries is harmless if they are gone already.
        hidutil.mapping = [ours]
        try writeMarker(boot: nil, added: [ours])
        var remaps = controller()
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        hidutil.mapping = [ours]
        try writeMarker(boot: thisBoot, added: [ours])
        remaps = HIDRemapController(markerURL: marker, hidutil: hidutil, currentBoot: { nil })
        remaps.clearLeftovers()
        XCTAssertTrue(remaps.waitUntilIdle(timeout: 5))

        XCTAssertEqual(hidutil.jsons, [clearJSON, clearJSON])
        XCTAssertEqual(hidutil.mapping, [])
        XCTAssertFalse(markerExists)
    }

    func testAFailedClearAtStartKeepsTheMarker() throws {
        try writeMarker(boot: thisBoot, added: [ours])
        hidutil.mapping = [ours]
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
        XCTAssertTrue(SystemHIDUtil(executableURL: try script("exit 0")).set(clearJSON, matching: nil, timeout: 5))
        XCTAssertFalse(SystemHIDUtil(executableURL: try script("exit 3")).set(clearJSON, matching: nil, timeout: 5))
    }

    func testARunThatTimesOutIsEndedBeforeTheNextOne() throws {
        // Ignores SIGTERM, so it takes SIGKILL too.
        let pidFile = root.appendingPathComponent("pid")
        let runner = SystemHIDUtil(executableURL: try script("trap '' TERM\necho $$ > '\(pidFile.path)'\nwhile :; do sleep 1; done"))
        // Long enough for the script to start and write its pid on a busy machine: with 0.5 s a CI runner
        // once ended it before that, and the test failed on reading the file, not on what it checks.
        let timeout = 3.0
        let started = Date()
        XCTAssertFalse(runner.set(clearJSON, matching: nil, timeout: timeout))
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

    /// A marker of an earlier run that applied Caps Lock to Escape, which is still on in `hidutil`.
    private func writeMarker(in store: ConfigFolderStore, _ hidutil: FakeHIDUtil) throws {
        struct Marker: Encodable { var bootSessionUUID: String; var groups: [HIDMarkerGroup] }
        let entry = HIDMappingEntry(capsToEscape[0])
        hidutil.mapping = [entry]
        try JSONEncoder().encode(Marker(bootSessionUUID: boot, groups: [HIDMarkerGroup(matching: "keyboard", entries: [entry])])).write(to: store.hidRemapMarkerURL)
    }

    private func configureRemaps(_ store: ConfigFolderStore, enabled: Bool = true) throws {
        let json = String(decoding: try JSONEncoder().encode(capsToEscape), as: UTF8.self)
        store.save(ModuleSettings(enabled: enabled, options: ["hidRemaps": json]), id: "keyboard")
    }

    func testLeftoversAreClearedAtStartWhenNoRemapsAreConfigured() throws {
        let hidutil = FakeHIDUtil()
        let h = harness(hidutil)
        defer { h.tearDown() }
        try writeMarker(in: h.store, hidutil)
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
        try writeMarker(in: h.store, hidutil)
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
        try writeMarker(in: h.store, hidutil)
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [clearJSON, HIDKeyRemap.hidutilJSON(capsToEscape)])
        XCTAssertTrue(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path), "applied again: the marker stays")
    }

    func testAKeyAnotherAppMapsIsShownInTheStatus() throws {
        let hidutil = FakeHIDUtil()
        hidutil.mapping = [HIDMappingEntry(src: HIDMappingEntry(capsToEscape[0]).src, dst: 0x7_0000_0004)]
        let h = harness(hidutil)
        defer { h.tearDown() }
        try configureRemaps(h.store)
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        let shown = expectation(description: "status names the key")
        DispatchQueue.main.async { shown.fulfill() }  // after the queue's hop to main
        wait(for: [shown], timeout: 5)
        let text = try XCTUnwrap(h.engine.status.keyRemapProblem)
        XCTAssertTrue(text.contains("⇪"), text)
        XCTAssertEqual(hidutil.mapping.count, 1, "their entry stays")
        h.engine.stop()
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
        try writeMarker(in: h.store, hidutil)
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
        XCTAssertFalse(NoHIDUtil().set(HIDKeyRemap.hidutilJSON([]), matching: nil, timeout: 1))
        XCTAssertTrue(EngineDependencies.live.hidutil is SystemHIDUtil)
    }
}
