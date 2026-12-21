import XCTest
import DexterityCore
@testable import DexterityEngine

/// #103: remaps per keyboard, made in the Rules window. Only the fake hidutil runs; the Mac's keyboards are never listed.
final class KeyRemapEngineTests: XCTestCase {
    private typealias Service = FakeHIDUtil.Service
    private let fm = FileManager.default
    private let boot = "6478DCB3-0000-4000-8000-000000000001"
    private var root: URL!
    private var marker: URL!
    private var hidutil: FakeHIDUtil!

    private let builtIn = Service(registryID: "300000a01", vendorID: 0x5ac, productID: 0x342, locationID: 0, transport: "FIFO", builtIn: true)
    private let usbA = Service(registryID: "300000a02", vendorID: 0x46d, productID: 0xc33c, locationID: 0x100_0000)
    private let usbB = Service(registryID: "300000a03", vendorID: 0x1234, productID: 0x1, locationID: 0x200_0000)
    private let ble = Service(registryID: "300000a04", vendorID: 0x46d, productID: 0xb35b, locationID: 0xffff_ffff_0000_1234, transport: "Bluetooth Low Energy")

    private let capsToEscape = HIDKeyRemap(fromUsage: 0x39, toUsage: 0x29)
    private var caps: HIDMappingEntry { HIDMappingEntry(capsToEscape) }

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        marker = root.appendingPathComponent("marker.json")
        hidutil = FakeHIDUtil()
        hidutil.markerURL = marker
        hidutil.services = [builtIn, usbA, usbB, ble]
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
        super.tearDown()
    }

    private func controller() -> HIDRemapController {
        let boot = self.boot
        return HIDRemapController(markerURL: marker, hidutil: hidutil, currentBoot: { boot })
    }

    private func applied(_ c: HIDRemapController, _ remaps: [(remap: HIDKeyRemap, keyboards: KeyboardTarget)]) {
        c.apply(targeted: remaps)
        XCTAssertTrue(c.waitUntilIdle(timeout: 5))
    }

    // MARK: - Targets become matchings

    func testARemapForEveryKeyboardReachesEveryKeyboard() {
        applied(controller(), [(capsToEscape, .all)])
        for service in [builtIn, usbA, usbB, ble] { XCTAssertEqual(hidutil.mapping(of: service.registryID), [caps]) }
        XCTAssertEqual(hidutil.lists, 1, "every keyboard needs no list of devices for the plan, only for the matching")
    }

    func testARemapForTheBuiltInKeyboardReachesOnlyIt() {
        applied(controller(), [(capsToEscape, .builtIn)])
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
        for service in [usbA, usbB, ble] { XCTAssertEqual(hidutil.mapping(of: service.registryID), [], service.registryID) }
        XCTAssertTrue(fm.fileExists(atPath: marker.path))
    }

    func testARemapForOneVendorAndProductReachesOnlyThatKeyboard() {
        applied(controller(), [(capsToEscape, .device(vendor: 0x46d, product: 0xc33c))])
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [caps])
        for service in [builtIn, usbB, ble] { XCTAssertEqual(hidutil.mapping(of: service.registryID), [], service.registryID) }
        // The matching is made of numbers only.
        let matchings = hidutil.setMatchings.compactMap { $0 }
        XCTAssertFalse(matchings.isEmpty)
        for matching in matchings { XCTAssertFalse(matching.contains("Product\""), matching) }
    }

    func testABluetoothKeyboardIsSelectedWithoutItsLocation() throws {
        applied(controller(), [(capsToEscape, .device(vendor: 0x46d, product: 0xb35b))])
        XCTAssertEqual(hidutil.mapping(of: ble.registryID), [caps])
        for matching in hidutil.setMatchings.compactMap({ $0 }) {
            XCTAssertFalse(matching.contains("LocationID"), "a Bluetooth address is never put in a matching")
        }
        let text = try String(contentsOf: marker, encoding: .utf8)
        XCTAssertFalse(text.contains("LocationID"))
    }

    func testDifferentRemapsForDifferentKeyboardsEachGoToTheirOwn() {
        let cmdToCtrl = HIDKeyRemap(fromUsage: 0xE3, toUsage: 0xE0)
        applied(controller(), [(capsToEscape, .builtIn), (cmdToCtrl, .device(vendor: 0x1234, product: 0x1))])
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
        XCTAssertEqual(hidutil.mapping(of: usbB.registryID), [HIDMappingEntry(cmdToCtrl)])
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [])
    }

    func testATargetThatIsNotConnectedAppliesNowhereAndWritesNoMarker() {
        let c = controller()
        applied(c, [(capsToEscape, .device(vendor: 0x9999, product: 0x9))])
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAKeyAnotherAppMapsIsNotTakenOverOnTheTargetedKeyboard() {
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)
        hidutil.services[1].mapping = [theirs]  // usbA
        let seen = LockedProblems()
        let c = controller()
        c.onProblem = { seen.add($0) }
        applied(c, [(capsToEscape, .device(vendor: 0x46d, product: 0xc33c))])
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [theirs])
        XCTAssertEqual(seen.last, .conflicts([0x39]))
    }

    func testAKeyAnotherAppMapsOnAnotherKeyboardDoesNotBlockTheTargetedOne() {
        hidutil.services[2].mapping = [HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)]  // usbB
        applied(controller(), [(capsToEscape, .builtIn)])
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
    }

    func testNamedKeyboardsNeedTheListAndNothingIsAppliedWithout() {
        hidutil.listSucceeds = false
        let seen = LockedProblems()
        let c = controller()
        c.onProblem = { seen.add($0) }
        applied(c, [(capsToEscape, .builtIn)])
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertEqual(seen.last, .unreadable)
    }

    func testClearingTakesEveryTargetedRemapAwayAndRemovesTheMarker() {
        let c = controller()
        applied(c, [(capsToEscape, .builtIn), (HIDKeyRemap(fromUsage: 0xE3, toUsage: 0xE0), .device(vendor: 0x1234, product: 0x1))])
        c.clear()
        XCTAssertTrue(c.waitUntilIdle(timeout: 5))
        for service in [builtIn, usbA, usbB, ble] { XCTAssertEqual(hidutil.mapping(of: service.registryID), [], service.registryID) }
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    // MARK: - The list of keyboards

    private func listed() -> [KeyboardChoice]? {
        let c = controller()
        let done = expectation(description: "listed")
        var result: [KeyboardChoice]?
        c.listKeyboards { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }

    func testKeyboardsAreListedByKindAndNumbersOnly() throws {
        let choices = try XCTUnwrap(listed())
        XCTAssertEqual(choices, [
            KeyboardChoice(kind: .builtIn, vendor: 0x5ac, product: 0x342),
            KeyboardChoice(kind: .usb, vendor: 0x46d, product: 0xc33c),
            KeyboardChoice(kind: .usb, vendor: 0x1234, product: 0x1),
            KeyboardChoice(kind: .bluetooth, vendor: 0x46d, product: 0xb35b),
        ])
        let encoded = String(decoding: try JSONEncoder().encode(choices), as: UTF8.self)
        for word in ["Some Product", "SomeClass", "Bluetooth Low", "0xffff", "1234"] where word != "1234" {
            XCTAssertFalse(encoded.contains(word), encoded)
        }
        XCTAssertEqual(hidutil.runs.count, 0, "listing sets nothing")
    }

    func testTwoKeyboardsWithTheSameNumbersAreOneChoiceWithACount() throws {
        hidutil.services = [usbA, Service(registryID: "300000a09", vendorID: 0x46d, productID: 0xc33c, locationID: 0x300_0000)]
        XCTAssertEqual(try XCTUnwrap(listed()), [KeyboardChoice(kind: .usb, vendor: 0x46d, product: 0xc33c, count: 2)])
    }

    func testVirtualKeyboardsAndOtherDevicesAreNotOffered() throws {
        hidutil.services = [Service(registryID: "300000b01", transport: "Virtual"),
                            Service(registryID: "300000b02", vendorID: 1, productID: 1, usagePage: 12, usage: 1), usbA]
        XCTAssertEqual(try XCTUnwrap(listed()), [KeyboardChoice(kind: .usb, vendor: 0x46d, product: 0xc33c)])
    }

    func testAListThatCannotBeReadIsNil() {
        hidutil.listSucceeds = false
        XCTAssertNil(listed())
    }

    func testTheBuiltInColumnIsRead() {
        let devices = HIDDeviceList.parse(FakeHIDUtil().list(timeout: 1) ?? "")
        XCTAssertEqual(devices.first { $0.registryID == "100000a01" }?.isBuiltIn, false)
        hidutil.services = [builtIn]
        let parsed = HIDDeviceList.parse(hidutil.list(timeout: 1) ?? "")
        XCTAssertEqual(parsed.first { $0.registryID == "300000a01" }?.isBuiltIn, true)
    }

    // MARK: - The engine

    private final class LockedProblems: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [HIDRemapProblem?] = []
        func add(_ problem: HIDRemapProblem?) { lock.lock(); all.append(problem); lock.unlock() }
        var last: HIDRemapProblem?? { lock.lock(); defer { lock.unlock() }; return all.last }
    }

    private var keyboard: KeyboardModule!

    private func harness() -> EngineHarness {
        let boot = self.boot
        keyboard = KeyboardModule(tap: FakeKeyTap(), permissionsGranted: { true })
        let h = EngineHarness(hidutil: hidutil, bootSession: { boot }, keyboardModule: keyboard)
        hidutil.markerURL = h.store.hidRemapMarkerURL
        return h
    }

    private func state(_ h: EngineHarness) throws -> KeyRemapState {
        guard case .keyRemaps(let state) = h.engine.execute(.listKeyRemaps, from: .ui) else {
            XCTFail("no state")
            throw CocoaError(.coderInvalidValue)
        }
        return state
    }

    func testSavingRemapsAppliesThemAndTheListShowsThem() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(try state(h).remaps, [])
        let remap = KeyRemap(fromUsage: 0x39, toUsage: 0x29, keyboards: .builtIn)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [remap]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [])
        let shown = try state(h)
        XCTAssertEqual(shown.remaps, [remap])
        XCTAssertTrue(shown.moduleRunning)
        // Saved in the keyboard module's settings; read again at the next start.
        XCTAssertEqual(KeyRemapList(settings: h.store.loadModuleSettings(id: "keyboard")).remaps, [remap])
        h.engine.stop()
    }

    func testSavingAnotherListReplacesTheRemapsThatAreOn() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x39, toUsage: 0x29)]), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0xE3, toUsage: 0xE2, keyboards: .device(vendor: 0x1234, product: 1))]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [], "the first list is gone")
        XCTAssertEqual(hidutil.mapping(of: usbB.registryID), [HIDMappingEntry(HIDKeyRemap(fromUsage: 0xE3, toUsage: 0xE2))])
        h.engine.stop()
        XCTAssertEqual(hidutil.mapping(of: usbB.registryID), [])
    }

    func testASwitchedOffRemapIsSavedAndNotApplied() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        let remap = KeyRemap(fromUsage: 0x39, toUsage: 0x29, enabled: false)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [remap]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertEqual(try state(h).remaps, [remap])
        h.engine.stop()
    }

    func testAListWithAProblemIsRefusedAndChangesNothing() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        let same = KeyRemap(fromUsage: 4, toUsage: 4)
        guard case .failed = h.engine.execute(.saveKeyRemaps(remaps: [same]), from: .ui) else { return XCTFail() }
        XCTAssertEqual(try state(h).remaps, [])
        XCTAssertNil(h.store.loadModuleSettings(id: "keyboard").options["keyRemaps"])
        h.engine.stop()
    }

    func testRemapsOfTheOlderOptionAreListedAndKeptWhenSavedAgain() throws {
        let h = harness()
        defer { h.tearDown() }
        h.store.save(ModuleSettings(options: ["hidRemaps": #"[{"fromUsage":57,"toUsage":41}]"#]), id: "keyboard")
        h.engine.start()
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [caps], "still applied to every keyboard")
        let shown = try state(h)
        XCTAssertEqual(shown.remaps.count, 1)
        XCTAssertEqual(shown.remaps[0].keyboards, .all)
        var edited = shown.remaps
        edited[0].keyboards = .builtIn
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: edited), from: .ui), .ok)
        XCTAssertNil(h.store.loadModuleSettings(id: "keyboard").options["hidRemaps"])
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [])
        h.engine.stop()
    }

    func testEntriesThatCannotBeReadSurviveASave() throws {
        let h = harness()
        defer { h.tearDown() }
        h.store.save(ModuleSettings(options: ["keyRemaps": #"[{"fromUsage":57,"toUsage":41},{"fromUsage":1,"toUsage":2}]"#]), id: "keyboard")
        h.engine.start()
        let shown = try state(h)
        XCTAssertEqual(shown.unreadable, 1)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: []), from: .ui), .ok)
        XCTAssertEqual(try state(h).unreadable, 1, "kept as it was")
        h.engine.stop()
    }

    func testRefreshingKeyboardsFillsTheListAndMovesTheRevision() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        XCTAssertNil(try state(h).keyboards)
        let before = h.engine.status.keyRemapsRevision
        XCTAssertEqual(h.engine.execute(.refreshKeyboards, from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        let arrived = expectation(description: "main")
        DispatchQueue.main.async { arrived.fulfill() }
        wait(for: [arrived], timeout: 5)
        XCTAssertEqual(try state(h).keyboards?.count, 4)
        XCTAssertNotEqual(h.engine.status.keyRemapsRevision, before)
        h.engine.stop()
    }

    func testNoOtherTransportMayChangeOrReadRemaps() {
        for command in [Command.listKeyRemaps, .refreshKeyboards, .saveKeyRemaps(remaps: [])] {
            XCTAssertTrue(command.isUIOnly)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            for transport in [Transport.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport) \(command.summary)")
            }
        }
        XCTAssertEqual(Command.listKeyRemaps.risk, .read)
        XCTAssertEqual(Command.refreshKeyboards.risk, .read)
        XCTAssertEqual(Command.saveKeyRemaps(remaps: []).risk, .modify)
    }
}
