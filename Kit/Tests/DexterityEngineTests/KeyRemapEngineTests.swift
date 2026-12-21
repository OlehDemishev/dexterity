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

    func testOneKeyBecomesOneThingOnTheBuiltInKeyboardAndAnotherOnAnExternalOne() {
        let capsToControl = HIDKeyRemap(fromUsage: 0x39, toUsage: 0xE0)
        applied(controller(), [(capsToEscape, .builtIn), (capsToControl, .device(vendor: 0x46d, product: 0xc33c))])
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [HIDMappingEntry(capsToControl)])
    }

    func testAVendorAndProductNeverSelectTheBuiltInKeyboardEvenWithItsNumbers() {
        applied(controller(), [(capsToEscape, .device(vendor: 0x5ac, product: 0x342))])
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [])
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
        // Nothing that must never be kept, as text, hexadecimal or decimal: the Bluetooth location, a name, a class.
        let location: UInt64 = 0xffff_ffff_0000_1234
        for word in ["Some Product", "SomeClass", "Bluetooth Low", "0xffff", "ffff", String(location), String(0x0100_0000), "16777216",
                     String(0x5452_3564), String(0x4299_6721), "300000a0", String(0x300000a04, radix: 10)] {
            XCTAssertFalse(encoded.contains(word), "\(word) in \(encoded)")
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

    private func realListLayout(_ rows: [String]) -> String {
        "Services:\nVendorID ProductID LocationID         UsagePage Usage RegistryID       Transport            Class                                Product                              UserClass               Built-In \n"
            + rows.joined(separator: "\n") + "\n"
    }

    func testTheBuiltInColumnIsTheLastWordWhateverTheColumnsBeforeAreLike() {
        let text = realListLayout([
            // The columns before it are wider than their header, and the product holds spaces and a curly apostrophe.
            "0x5ac    0x342     0x0                1         6     0x300000a01      FIFO                 AppleUserHIDEventServiceWithAVeryLongNameIndeed Oleh’s Internal Keyboard / Trackpad extra words here AppleUserHIDEventDriver-and-more 1",
            "0x46d    0xc33c    0x1000000          1         6     0x300000a02      USB                  AppleUserHIDEventService             Keyboard                             AppleUserHIDEventDriver 0        ",
            "0x46d    0xb35b    0x0                1         6     0x300000a04      Bluetooth Low Energy AppleUserHIDEventService             (null)                               (null)                  0",
        ])
        XCTAssertEqual(HIDDeviceList.parse(text).map(\.isBuiltIn), [true, false, false])
    }

    func testWithoutABuiltInColumnAtTheEndItIsUnknown() {
        let text = "Services:\nVendorID ProductID LocationID UsagePage Usage RegistryID Transport Class Product\n0x1 0x2 0x3 1 6 0x9 USB SomeClass Some Product 1\n"
        XCTAssertEqual(HIDDeviceList.parse(text).map(\.isBuiltIn), [nil])
    }

    func testTheBuiltInKeyboardIsListedAsBuiltInWhenItsRowOverflows() throws {
        hidutil.services = [builtIn]
        hidutil.listOutput = realListLayout([
            "0x5ac    0x342     0x0                1         6     0x300000a01      FIFO                 AppleUserHIDEventService             Apple Internal Keyboard / Trackpad with a name that overflows its column AppleUserHIDEventDriver 1"])
        XCTAssertEqual(try XCTUnwrap(listed()), [KeyboardChoice(kind: .builtIn, vendor: 0x5ac, product: 0x342)])
        applied(controller(), [(capsToEscape, .builtIn)])
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
    }

    func testOneKeyboardOnTwoTransportsIsOneChoiceWithoutAKind() throws {
        hidutil.services = [usbA, Service(registryID: "300000a09", vendorID: 0x46d, productID: 0xc33c, locationID: 0xffff_ffff_0000_1, transport: "Bluetooth Low Energy")]
        let choices = try XCTUnwrap(listed())
        XCTAssertEqual(choices, [KeyboardChoice(kind: .other, vendor: 0x46d, product: 0xc33c, count: 2)])
        XCTAssertEqual(Set(choices.map(\.target)).count, choices.count, "picker ids are unique")
        applied(controller(), [(capsToEscape, choices[0].target)])
        XCTAssertEqual(hidutil.mapping(of: "300000a09"), [caps], "as the one choice says: both")
        XCTAssertEqual(hidutil.mapping(of: usbA.registryID), [caps])
    }

    func testADeviceWithoutItsVendorOrProductIsNotOffered() throws {
        hidutil.services = [usbA, Service(registryID: "300000b05", vendorID: 0, productID: 0x7, transport: "USB")]
        hidutil.listOutput = realListLayout([
            "0x46d    0xc33c    0x1000000          1         6     0x300000a02      USB                  AppleUserHIDEventService             Keyboard                             AppleUserHIDEventDriver 0",
            "(null)   0x7       0x1                1         6     0x300000b05      USB                  AppleUserHIDEventService             Keyboard                             AppleUserHIDEventDriver 0",
            "0x9      (null)    0x2                1         6     0x300000b06      USB                  AppleUserHIDEventService             Keyboard                             AppleUserHIDEventDriver 0"])
        XCTAssertEqual(try XCTUnwrap(listed()), [KeyboardChoice(kind: .usb, vendor: 0x46d, product: 0xc33c)])
    }

    // MARK: - After a crash, and clearing by saving

    func testANewControllerClearsTargetedRemapsAMarkerLeftBehind() {
        let first = controller()
        applied(first, [(capsToEscape, .builtIn), (HIDKeyRemap(fromUsage: 0xE3, toUsage: 0xE0), .device(vendor: 0x1234, product: 0x1))])
        XCTAssertTrue(fm.fileExists(atPath: marker.path))
        // A crash: the first controller never clears. The next start finds the marker.
        let second = controller()
        second.clearLeftovers()
        XCTAssertTrue(second.waitUntilIdle(timeout: 5))
        for service in [builtIn, usbA, usbB, ble] { XCTAssertEqual(hidutil.mapping(of: service.registryID), [], service.registryID) }
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testSavingNothingOrSwitchingTheRemapOffClearsTheMappingAndTheMarker() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        var remap = KeyRemap(fromUsage: 0x39, toUsage: 0x29, keyboards: .builtIn)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [remap]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
        XCTAssertTrue(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))

        remap.enabled = false
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [remap]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [], "switched off")
        XCTAssertFalse(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))

        remap.enabled = true
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [remap]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [caps])
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: []), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: builtIn.registryID), [], "saved empty")
        XCTAssertFalse(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))
        h.engine.stop()
    }

    func testRepeatedIDsInASaveBecomeUniqueAndEachRowIsItsOwn() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        let a = KeyRemap(fromUsage: 4, toUsage: 5)
        var b = KeyRemap(fromUsage: 6, toUsage: 7)
        b.id = a.id
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [a, b]), from: .ui), .ok)
        let shown = try state(h).remaps
        XCTAssertEqual(shown.count, 2)
        XCTAssertEqual(Set(shown.map(\.id)).count, 2)
        h.engine.stop()
    }

    func testTheEngineSaysWhenTheKeyboardModuleStopsAndStarts() throws {
        let h = harness()
        defer { h.tearDown() }
        h.engine.start()
        var statuses = 0
        h.engine.onStatusChange = { _ in statuses += 1 }
        XCTAssertTrue(try state(h).moduleRunning)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertGreaterThan(statuses, 0, "the sheet follows the status, so the status must be sent")
        XCTAssertFalse(try state(h).moduleRunning)
        h.engine.stop()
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

    // MARK: - Product names (ADR-0049)

    /// Names for every registry id it is asked about; counts the asks. The real IORegistry is never read.
    private final class FakeNames: KeyboardProductReading {
        private let lock = NSLock()
        private var asked: [String] = []
        var names: [String: String] = [:]
        /// A name for ids that have none of their own.
        var fallback: String?
        var askedIDs: [String] { lock.lock(); defer { lock.unlock() }; return asked }
        func productName(registryID: String) -> String? {
            lock.lock(); asked.append(registryID); lock.unlock()
            return names[registryID] ?? fallback
        }
    }

    private let other = Service(registryID: "300000a05", vendorID: 0x7, productID: 0x8, locationID: 0, transport: "SPI")

    private func listed(names: FakeNames) throws -> [KeyboardChoice] {
        let c = HIDRemapController(markerURL: marker, hidutil: hidutil, currentBoot: { [boot] in boot }, productNames: names)
        let done = expectation(description: "listed")
        var result: [KeyboardChoice]?
        c.listKeyboards { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(result)
    }

    func testOnlyAUSBKeyboardCarriesANameAndTheReaderIsNotAskedForTheOthers() throws {
        hidutil.services = [builtIn, usbA, ble, other]
        let names = FakeNames()
        names.fallback = "Somebody's Keyboard"  // every id has a name, as a Bluetooth device's would
        let choices = try listed(names: names)
        XCTAssertEqual(choices.map(\.kind), [.builtIn, .usb, .bluetooth, .other])
        XCTAssertEqual(choices.map(\.name), [nil, "Somebody's Keyboard", nil, nil])
        XCTAssertEqual(names.askedIDs, [usbA.registryID], "never asked for the built-in, Bluetooth or other keyboards")
        XCTAssertEqual(choices[1].title, "Somebody's Keyboard (USB)")
        XCTAssertEqual(choices[2].title, "Bluetooth keyboard 046D:B35B")
        XCTAssertEqual(choices[3].title, "Keyboard 0007:0008")
        XCTAssertEqual(choices[0].title, "The built-in keyboard")
    }

    func testTheSameKeyboardOnUSBAndBluetoothIsOneChoiceWithoutANameOrAKind() throws {
        hidutil.services = [usbA, Service(registryID: "300000a09", vendorID: 0x46d, productID: 0xc33c, locationID: 0xffff_ffff_0000_1, transport: "Bluetooth Low Energy")]
        let names = FakeNames()
        names.fallback = "MX Keys"
        let choices = try listed(names: names)
        XCTAssertEqual(choices.count, 1)
        XCTAssertNil(choices[0].name)
        XCTAssertEqual(choices[0].kind, .other)
    }

    func testTheSameNameAndNumbersOverUSBAreOneChoiceWithACount() throws {
        hidutil.services = [usbA, Service(registryID: "300000a09", vendorID: 0x46d, productID: 0xc33c, locationID: 0x300_0000)]
        let names = FakeNames()
        names.fallback = "MX Keys"
        let choices = try listed(names: names)
        XCTAssertEqual(choices.count, 1)
        XCTAssertEqual(choices[0].title, "MX Keys (USB) (2 connected)")
        names.names["300000a09"] = "Other"
        XCTAssertNil(try listed(names: names)[0].name, "two names for the same numbers: neither is shown")
    }

    func testANameIsCleanedAndCapped() throws {
        let names = FakeNames()
        names.names[usbA.registryID] = "MX\u{202E} Keys\u{0007}\n\u{200B}"
        names.names[usbB.registryID] = String(repeating: "A", count: 100)
        let choices = try listed(names: names)
        XCTAssertEqual(choices[1].name, "MX Keys")
        XCTAssertEqual(choices[2].name?.count, 40)
        names.names[usbA.registryID] = "\u{202E}\u{0000}"
        XCTAssertNil(try listed(names: names)[1].name, "nothing left: the numbers")
        XCTAssertNil(KeyboardName.clean(nil))
        XCTAssertNil(KeyboardName.clean("   "))
    }

    func testAnEmptyOrBlankNameShowsTheNumbers() {
        for name in ["", "   ", " \n\t"] {
            XCTAssertEqual(KeyboardChoice(kind: .usb, vendor: 0x46d, product: 0xc33c, name: name).title, "USB keyboard 046D:C33C")
        }
        XCTAssertEqual(KeyboardChoice(kind: .usb, vendor: 0x46d, product: 0xc33c, name: "MX Keys").title, "MX Keys (USB)")
        // A name that is somehow on a Bluetooth or built-in choice is never drawn.
        XCTAssertEqual(KeyboardChoice(kind: .bluetooth, vendor: 0x46d, product: 0xb35b, name: "Oleh's Keys").title, "Bluetooth keyboard 046D:B35B")
        XCTAssertEqual(KeyboardChoice(kind: .builtIn, vendor: 0x5ac, product: 1, name: "Oleh's Mac").title, "The built-in keyboard")
    }

    func testTheNameIsNeverKeptOrReported() throws {
        let secret = "Zq Probe Board 9"
        let btName = "Magic Keyboard (Zq7 Owner)"
        let names = FakeNames()
        names.names = [usbA.registryID: secret, ble.registryID: btName, builtIn.registryID: btName]
        let keyboard = KeyboardModule(tap: FakeKeyTap(), permissionsGranted: { true })
        let boot = self.boot
        let h = EngineHarness(hidutil: hidutil, bootSession: { boot }, keyboardModule: keyboard, keyboardProductNames: names)
        defer { h.tearDown() }
        hidutil.markerURL = h.store.hidRemapMarkerURL
        h.engine.start()
        let save = Command.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x39, toUsage: 0x29, keyboards: .device(vendor: 0x46d, product: 0xc33c))])
        var results: [CommandResult] = []
        for command in [Command.refreshKeyboards, .listKeyRemaps, save, .listKeyRemaps, .getProblemReport] {
            XCTAssertFalse(command.summary.contains(secret))
            results.append(h.engine.execute(command, from: .ui))
            XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
            let arrived = expectation(description: "main")
            DispatchQueue.main.async { arrived.fulfill() }
            wait(for: [arrived], timeout: 5)
            if case .refreshKeyboards = command { results.removeLast() ; results.append(h.engine.execute(.refreshKeyboards, from: .ui)) }
        }
        // Every result: the sheet's own list may hold the USB name, nothing else may; no result holds the Bluetooth name.
        var listsSeen = 0
        for result in results {
            switch result {
            case .keyRemaps(var state):
                if let keyboards = state.keyboards { listsSeen += 1; XCTAssertEqual(keyboards.compactMap(\.name), [secret]) }
                state.keyboards = nil
                XCTAssertFalse(String(describing: state).contains(secret))
                XCTAssertFalse(String(describing: result).contains("Zq7"))
            case .problemReport(let report, let latest):
                // The real path: the report the app makes, and the issue text and link made from it.
                let draft = report.issue(whatHappened: "x")
                let all = String(decoding: try JSONEncoder().encode(report), as: UTF8.self) + draft.title + draft.body + draft.url.absoluteString + (latest ?? "")
                XCTAssertFalse(all.contains(secret))
                XCTAssertFalse(all.contains("Zq7"))
            default:
                XCTAssertFalse(String(describing: result).contains(secret), "\(result)")
                XCTAssertFalse(String(describing: result).contains("Zq7"))
            }
        }
        XCTAssertGreaterThan(listsSeen, 0)
        XCTAssertTrue(results.contains { if case .problemReport = $0 { return true }; return false })
        XCTAssertEqual(Set(names.askedIDs), [usbA.registryID, usbB.registryID], "only USB keyboards are read")
        // Nothing on disk: the config folder, the state folder and the marker.
        let files = fm.enumerator(at: h.root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        XCTAssertFalse(files.isEmpty)
        for file in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let text = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
            XCTAssertFalse(text.contains(secret), file.path)
            XCTAssertFalse(text.contains("Zq7"), file.path)
        }
        XCTAssertTrue(fm.fileExists(atPath: h.store.hidRemapMarkerURL.path))
        XCTAssertEqual(KeyRemapList(settings: h.store.loadModuleSettings(id: "keyboard")).remaps.first?.keyboards,
                       .device(vendor: 0x46d, product: 0xc33c))
        XCTAssertFalse(String(describing: h.engine.status).contains(secret))
        h.engine.stop()
    }

    /// Every call of dexLog, print or NSLog in `text` whose arguments interpolate something that holds one of the words a
    /// keyboard name travels in.
    static func leakyLogCalls(in text: String) -> [String] {
        let words = ["choice", "choices", "name", "title", "keyboardchoice", "productnames"]
        var found: [String] = []
        let chars = Array(text)
        for call in ["dexLog(", "print(", "NSLog("] {
            var from = text.startIndex
            while let range = text.range(of: call, range: from..<text.endIndex) {
                from = range.upperBound
                // The arguments, up to the closing parenthesis (nested ones and several lines included).
                var depth = 1
                var index = range.upperBound
                while index < text.endIndex, depth > 0 {
                    if text[index] == "(" { depth += 1 } else if text[index] == ")" { depth -= 1 }
                    index = text.index(after: index)
                }
                let args = String(text[range.upperBound..<index])
                // Interpolations: `\(` up to its balanced `)`.
                var scan = args.startIndex
                while let open = args.range(of: "\\(", range: scan..<args.endIndex) {
                    var d = 1
                    var i = open.upperBound
                    while i < args.endIndex, d > 0 {
                        if args[i] == "(" { d += 1 } else if args[i] == ")" { d -= 1 }
                        i = args.index(after: i)
                    }
                    let inside = args[open.upperBound..<i].lowercased()
                    if words.contains(where: { inside.contains($0) }) { found.append(call + args) }
                    scan = i
                }
            }
        }
        _ = chars
        return found
    }

    func testTheLogScannerFindsALeakyLine() {
        XCTAssertFalse(Self.leakyLogCalls(in: "dexLog(\"a \\(choice.name)\")").isEmpty)
        XCTAssertFalse(Self.leakyLogCalls(in: "dexLog(\n  \"a\" +\n  \"b \\(String(describing: choices))\"\n)").isEmpty)
        XCTAssertFalse(Self.leakyLogCalls(in: "print(\"x \\(KeyboardChoice(kind: .usb).title)\")").isEmpty)
        XCTAssertFalse(Self.leakyLogCalls(in: "NSLog(\"%@\", \"\\(name)\")").isEmpty)
        XCTAssertTrue(Self.leakyLogCalls(in: "dexLog(\"hidutil failed: \\(error)\")").isEmpty)
    }

    func testNoLogLineInTheFilesThatHandleAKeyboardChoiceInterpolatesIt() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let files = ["Kit/Sources/DexterityEngine/Core/Engine.swift", "Kit/Sources/DexterityCore/Keyboard/KeyRemaps.swift",
                     "Kit/Sources/DexterityEngine/Input/HIDRemaps.swift", "Kit/Sources/DexterityEngine/Input/KeyboardProductNames.swift",
                     "App/Sources/RuleEditor/KeyRemapModel.swift", "App/Sources/RuleEditor/KeyRemapViews.swift"]
        for path in files {
            let text = try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
            XCTAssertEqual(Self.leakyLogCalls(in: text), [], path)
        }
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
