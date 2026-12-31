import XCTest
import DexterityCore
@testable import DexterityEngine

/// #67: Dexterity shares hidutil's mappings with other apps, and hidutil keeps one mapping per keyboard service
/// (BetterDisplay's list differs from one keyboard to the next). Only the fake hidutil runs here, which answers
/// `--get`, `--set` and `list` with `--matching` as the real tool does; the Mac's real mapping is never read or
/// changed. All services, numbers and entries are made up.
final class HIDRemapSharingTests: XCTestCase {
    private var root: URL!
    private var marker: URL!
    private var hidutil: FakeHIDUtil!
    private let fm = FileManager.default
    private let thisBoot = "6478DCB3-0000-4000-8000-000000000001"

    private let capsToEscape = HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)
    private let leftCmdToCtrl = HIDKeyRemap(fromUsage: HIDKeyRemap.leftCommand, toUsage: HIDKeyRemap.leftControl)
    private var caps: HIDMappingEntry { HIDMappingEntry(capsToEscape) }
    private var cmd: HIDMappingEntry { HIDMappingEntry(leftCmdToCtrl) }

    /// Another app's entries: consumer page keys to F14 and F15, a vendor page key, and a keyboard page key.
    private let brightness = HIDMappingEntry(src: 0xC_0000_0040, dst: 0x7_0000_0069)
    private let volume = HIDMappingEntry(src: 0xC_0000_00E9, dst: 0x7_0000_006A)
    private let vendorKey = HIDMappingEntry(src: 0xFF_0100_0000_0021, dst: 0x7_0000_006B)
    private let swapped = HIDMappingEntry(src: 0x7_0000_0035, dst: 0x7_0000_0064)

    private typealias Service = FakeHIDUtil.Service
    private let smc = Service(registryID: "200000001", locationID: 0x5452_3564, usagePage: 65280, usage: 5)
    private let buttons = Service(registryID: "200000002", usagePage: 12, usage: 1)
    private var usb: Service { Service(registryID: "200000a11", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0000, mapping: [brightness, volume, vendorKey]) }
    private var ble: Service { Service(registryID: "200000a12", vendorID: 0x2222, productID: 0x2, locationID: 0xffff_ffff_0000_1234, transport: "Bluetooth Low Energy", mapping: [brightness, volume, vendorKey]) }
    private var virtual: Service { Service(registryID: "200000a13", transport: "Virtual", mapping: []) }
    /// The same kind as `usb`, another place, another mapping.
    private var usb2: Service { Service(registryID: "200000a14", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0001, mapping: [swapped]) }
    private var headset: Service { Service(registryID: "200000b01", vendorID: 0x3333, productID: 0x3, locationID: 0x1, usagePage: 12, usage: 1, mapping: [brightness]) }

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        marker = root.appendingPathComponent("marker.json")
        hidutil = FakeHIDUtil()
        hidutil.markerURL = marker
        hidutil.services = [smc, buttons, usb, ble, virtual, headset]
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
        super.tearDown()
    }

    private final class Problems: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [HIDRemapProblem?] = []
        func add(_ problem: HIDRemapProblem?) { lock.lock(); all.append(problem); lock.unlock() }
        var last: HIDRemapProblem?? { lock.lock(); defer { lock.unlock() }; return all.last }
    }
    private var problems = Problems()

    private func controller() -> HIDRemapController {
        let boot = thisBoot
        problems = Problems()
        let c = HIDRemapController(markerURL: marker, hidutil: hidutil, currentBoot: { boot })
        let seen = problems
        c.onProblem = { seen.add($0) }
        return c
    }

    private func idle(_ c: HIDRemapController) { XCTAssertTrue(c.waitUntilIdle(timeout: 5)) }

    private func writeMarker(boot: String?, groups: [HIDMarkerGroup]?) throws {
        struct Marker: Encodable { var bootSessionUUID: String?; var groups: [HIDMarkerGroup]? }
        try JSONEncoder().encode(Marker(bootSessionUUID: boot, groups: groups)).write(to: marker)
    }

    private func markerGroups() throws -> [HIDMarkerGroup]? {
        struct Marker: Decodable { var groups: [HIDMarkerGroup]? }
        return try JSONDecoder().decode(Marker.self, from: Data(contentsOf: marker)).groups
    }

    private func mapping(_ id: String) -> [HIDMappingEntry]? { hidutil.mapping(of: id) }

    // MARK: - The table hidutil prints

    func testTheTableOfTheRealToolIsRead() {
        let text = """
            RegistryID  Key                   Value
            200000001   UserKeyMapping   (null)
            200000a11   UserKeyMapping   (
                    {
                    HIDKeyboardModifierMappingDst = 30064771179;
                    HIDKeyboardModifierMappingSrc = 51539607616;
                },
                    {
                    HIDKeyboardModifierMappingDst = 30064771181;
                    HIDKeyboardModifierMappingSrc = 1095216660513;
                }
            )
            200000a12   UserKeyMapping   (
                    {
                    HIDKeyboardModifierMappingDst = 30064771181;
                    HIDKeyboardModifierMappingSrc = 30064771200;
                }
            )
            200000a13   UserKeyMapping   (null)

            """
        XCTAssertEqual(HIDMapping.parseTable(text), [
            HIDService(registryID: "200000001", mapping: []),
            HIDService(registryID: "200000a11", mapping: [
                HIDMappingEntry(src: 51539607616, dst: 30064771179), HIDMappingEntry(src: 1095216660513, dst: 30064771181)]),
            HIDService(registryID: "200000a12", mapping: [HIDMappingEntry(src: 30064771200, dst: 30064771181)]),
            HIDService(registryID: "200000a13", mapping: []),
        ])
        XCTAssertEqual(HIDMapping.parseTable(""), [], "nothing matched: the tool prints nothing")
        XCTAssertEqual(HIDMapping.parseTable("RegistryID  Key                   Value\n"), [])
    }

    func testATableThatCannotBeReadIsNil() {
        let header = "RegistryID  Key                   Value\n"
        XCTAssertNil(HIDMapping.parseTable("garbage"))
        XCTAssertNil(HIDMapping.parseTable(header + "200000001   UserKeyMapping   (garbage {{\n"))
        XCTAssertNil(HIDMapping.parseTable(header + "200000001   UserKeyMapping   ( { HIDKeyboardModifierMappingSrc = 1; } )\n"))
        XCTAssertNil(HIDMapping.parseTable(header + "200000001   UserKeyMapping   ( { HIDKeyboardModifierMappingSrc = 1; HIDKeyboardModifierMappingDst = 2; Other = 3; } )\n"))
        XCTAssertNil(HIDMapping.parseTable(header + "200000001   UserKeyMapping   (null)\n200000a11   UserKeyMapping   ({ unfinished\n"),
                     "one bad row makes the whole table unreadable")
    }

    func testTheDeviceListIsReadWithItsTransports() {
        let text = """
            Services:
            VendorID ProductID LocationID         UsagePage Usage RegistryID       Transport            Class                                Product                              UserClass               Built-In
            0x0      0x0       0x54523564         65280     5     0x200000001      (null)               SomeSMC                              Some sensor                          (null)                  1
            0x46d    0xb35b    0xffffffffcc5eb163 1         6     0x200000a12      Bluetooth Low Energy SomeService                  Some keyboard                        SomeDriver              0
            0x303a   0x1001    0x3140000          1         6     0x200000a11      USB                  SomeService                          Some keyboard                        SomeDriver              0
            (null)   (null)    (null)             1         6     0x200000a13      Virtual              SomeService                          (null)                               SomeDriver              0
            0x5ac    0x324     0x1                1         6     0x200000a14      USB Extra            SomeService                          Some keyboard                        SomeDriver              0

            Devices:
            VendorID ProductID LocationID UsagePage Usage Transport Class Product
            """
        let devices = HIDDeviceList.parse(text)
        XCTAssertEqual(devices.map(\.registryID), ["200000001", "200000a12", "200000a11", "200000a13", "200000a14"],
                       "a (null) number does not drop the row")
        XCTAssertEqual(devices.map(\.transport), [nil, "Bluetooth Low Energy", "USB", "Virtual", "USB Extra"])
        XCTAssertEqual(devices[2], HIDListedDevice(registryID: "200000a11", vendorID: 0x303a, productID: 0x1001,
                                                    locationID: 0x3140000, transport: "USB", isBuiltIn: false,
                                                    usagePage: 1, usage: 6))
        XCTAssertEqual(devices.map(\.isBuiltIn), [true, false, false, false, false], "the Built-In column is the last word of a row, aligned or not")
        XCTAssertNil(devices[3].vendorID)
        XCTAssertNil(devices[3].locationID)
        XCTAssertEqual(devices[2].allowedLocation, 0x3140000)
        XCTAssertNil(devices[1].allowedLocation, "a Bluetooth location comes from the address")
        XCTAssertNil(devices[4].allowedLocation, "only exactly USB")
        XCTAssertNil(HIDListedDevice(registryID: "1", locationID: 5).allowedLocation, "no transport, no location")
        XCTAssertNil(HIDListedDevice(registryID: "1", locationID: 5, transport: "Bluetooth").allowedLocation)
        // Without a header the transport cannot be told, so it is unknown.
        XCTAssertEqual(HIDDeviceList.parse("0x1 0x2 0x3 1 6 0x9 USB SomeClass").map(\.transport), [nil])
    }

    func testAMatchingLeavesOutWhatIsNull() {
        let virtual = HIDListedDevice(registryID: "1", transport: "Virtual")
        XCTAssertEqual(HIDMatching.json(for: [virtual], withLocation: true), "[{\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}]")
    }

    // MARK: - Apply and clear

    func testApplyKeepsEveryKeyboardsOwnMappingAndAddsOurs() throws {
        let before = hidutil.services
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(mapping("200000a12"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(mapping("200000a13"), [caps])
        // Not keyboards: never touched, nor are entries of other pages.
        for id in ["200000001", "200000002", "200000b01"] {
            XCTAssertEqual(mapping(id), before.first { $0.registryID == id }?.mapping, id)
        }
        XCTAssertEqual(hidutil.services.map(\.registryID), before.map(\.registryID))
        XCTAssertFalse(hidutil.setMatchings.contains { $0 == nil }, "never a set that selects every service")
        XCTAssertEqual(problems.last, .some(nil))
        // Keyboards with the same mapping are set together: usb and ble in one run, virtual in another.
        XCTAssertEqual(hidutil.jsons.count, 2)
    }

    func testTheMarkerSaysWhatWasAddedAndWhereWithoutNames() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        let groups = try XCTUnwrap(markerGroups())
        XCTAssertEqual(groups.flatMap(\.entries), [caps, caps])
        let text = try String(contentsOf: marker, encoding: .utf8)
        XCTAssertTrue(text.contains("VendorID"))
        XCTAssertFalse(text.contains("Product\""), "no device name")
        XCTAssertFalse(text.contains("Some"), "no name of any kind")
    }

    func testClearRestoresEveryServiceExactly() throws {
        let before = hidutil.services
        let c = controller()
        c.apply([capsToEscape, leftCmdToCtrl])
        idle(c)
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.services, before)
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        XCTAssertFalse(hidutil.setMatchings.contains { $0 == nil })
    }

    func testClearLeavesAnEntryAnotherAppChangedMeanwhile() throws {
        let c = controller()
        c.apply([capsToEscape, leftCmdToCtrl])
        idle(c)
        // Another app took Caps Lock over on the USB keyboard (same source, its own destination).
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)
        var services = hidutil.services
        let i = try XCTUnwrap(services.firstIndex { $0.registryID == "200000a11" })
        services[i].mapping = [brightness, volume, vendorKey, theirs, cmd]
        hidutil.services = services
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, theirs], "only what is still ours, unchanged, goes")
        XCTAssertEqual(mapping("200000a12"), [brightness, volume, vendorKey], "the other keyboard is set on its own")
        XCTAssertEqual(mapping("200000a13"), [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testClearWhenOursAreAlreadyGoneSetsNothing() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        hidutil.services = [smc, buttons, usb, ble, virtual, headset]  // someone replaced every mapping
        let sets = hidutil.jsons.count
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.jsons.count, sets)
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testApplyingTwiceIsTheSameAsOnce() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        let once = hidutil.services
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.services, once, "no duplicate, and our own entry is not a conflict")
        XCTAssertEqual(problems.last, .some(nil))
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey])
    }

    func testApplyingADifferentListReplacesOnlyOurOldEntries() throws {
        let c = controller()
        c.apply([capsToEscape])
        c.apply([leftCmdToCtrl])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, cmd])
        XCTAssertEqual(mapping("200000a13"), [cmd])
    }

    func testAKeyboardConnectedAfterTheApplyGetsNothingAndClearLeavesItAlone() throws {
        // Accepted for now (#103: per-keyboard remaps).
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        var services = hidutil.services
        services.append(Service(registryID: "200000a99", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0099, mapping: [caps]))
        hidutil.services = services
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a99"), [caps], "the matching selects it, but it was not among the keyboards Dexterity set: its entry is left")
    }

    // MARK: - Keyboards that differ

    func testAKeyboardOfTheSameKindWithAnotherMappingIsToldApartByItsLocation() throws {
        hidutil.services = [smc, usb, usb2]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(mapping("200000a14"), [swapped, caps])
        XCTAssertEqual(problems.last, .some(nil))
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey])
        XCTAssertEqual(mapping("200000a14"), [swapped])
    }

    func testAKeyboardThatCannotBeToldApartIsNotTouched() throws {
        // Same vendor and product as `usb`, a location no matching can use, another mapping: no matching
        // selects it alone, so it gets nothing; `usb` can still be told apart by its location.
        let lookAlike = Service(registryID: "200000a15", vendorID: 0x1111, productID: 0x1,
                                locationID: 0xffff_ffff_0000_aaaa, transport: "Bluetooth Low Energy", mapping: [swapped])
        hidutil.services = [smc, usb, lookAlike]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(mapping("200000a15"), [swapped], "left exactly as it was")
        XCTAssertEqual(problems.last, .some(.someKeyboardsSkipped))
    }

    func testNothingIsSetWhenNoKeyboardCanBeSelected() throws {
        let a = Service(registryID: "200000a21", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0001, transport: "Bluetooth Low Energy", mapping: [swapped])
        let b = Service(registryID: "200000a22", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0002, transport: "Bluetooth Low Energy", mapping: [])
        hidutil.services = [a, b]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        XCTAssertEqual(problems.last, .some(.someKeyboardsSkipped))
    }

    func testTwoKeyboardsOfTheSameKindAndMappingAreSetTogether() throws {
        let a = Service(registryID: "200000a21", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0001, transport: "Bluetooth Low Energy", mapping: [brightness])
        let b = Service(registryID: "200000a22", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0002, transport: "Bluetooth Low Energy", mapping: [brightness])
        hidutil.services = [a, b]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a21"), [brightness, caps])
        XCTAssertEqual(mapping("200000a22"), [brightness, caps])
        XCTAssertEqual(hidutil.jsons.count, 1)
    }

    // MARK: - After a crash

    func testLeftoversOfACrashAreRemovedByTheMarkersList() throws {
        let before = hidutil.services
        let crashed = controller()
        crashed.apply([capsToEscape])
        idle(crashed)
        // "Crash": nothing cleared. Another app added a key to the USB keyboard meanwhile.
        var services = hidutil.services
        let i = try XCTUnwrap(services.firstIndex { $0.registryID == "200000a11" })
        services[i].mapping.append(swapped)
        hidutil.services = services
        let next = controller()
        next.clearLeftovers()
        idle(next)
        var expected = before
        expected[expected.firstIndex { $0.registryID == "200000a11" }!].mapping.append(swapped)
        XCTAssertEqual(hidutil.services, expected)
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testLeftoversAreRemovedOnlyWhileTheyAreUnchanged() throws {
        try writeMarker(boot: thisBoot, groups: [HIDMarkerGroup(matching: "keyboard", entries: [caps], services: nil)])
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)
        var services = hidutil.services
        services[services.firstIndex { $0.registryID == "200000a13" }!].mapping = [theirs]
        hidutil.services = services
        let c = controller()
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(mapping("200000a13"), [theirs])
        XCTAssertEqual(hidutil.jsons, [], "nothing of ours is on: no set")
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAMarkerFromAnotherBootIsOnlyRemoved() throws {
        try writeMarker(boot: "6478DCB3-0000-4000-8000-000000000002", groups: [HIDMarkerGroup(matching: "keyboard", entries: [caps], services: nil)])
        let c = controller()
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.gets, 0)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAnOldMarkerWithoutAListOnlyGoes() throws {
        // Written before #67: it says neither which entries are ours nor where, and guessing could take another
        // app's away. Hidutil is not run; at worst an old remap of Dexterity stays until the Mac restarts.
        let before = hidutil.services
        try writeMarker(boot: thisBoot, groups: nil)
        let c = controller()
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.gets + hidutil.lists, 0)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertEqual(hidutil.services, before)
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        // A marker that cannot be read at all is the same.
        try "not json".write(to: marker, atomically: true, encoding: .utf8)
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.gets + hidutil.lists, 0)
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAFailedClearKeepsTheMarkerAndItsList() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        let applied = hidutil.services
        hidutil.getSucceeds = false
        c.clear()
        idle(c)
        XCTAssertNotNil(try markerGroups(), "could not read the mappings: tried again at the next start")
        XCTAssertEqual(hidutil.services, applied)
        hidutil.getSucceeds = true
        hidutil.succeeds = false
        c.clear()
        idle(c)
        XCTAssertNotNil(try markerGroups(), "could not set: tried again at the next start")
    }

    // MARK: - Conflicts

    func testAKeyAnotherAppMapsIsNeverReplacedOnThatKeyboard() throws {
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)  // Caps Lock to A, on the USB keyboard only
        var services = hidutil.services
        services[services.firstIndex { $0.registryID == "200000a11" }!].mapping.append(theirs)
        hidutil.services = services
        let c = controller()
        c.apply([capsToEscape, leftCmdToCtrl])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, theirs, cmd], "their entry stays, the free key is applied")
        XCTAssertEqual(mapping("200000a12"), [brightness, volume, vendorKey, caps, cmd], "the other keyboards get both")
        XCTAssertEqual(problems.last, .some(.conflicts([HIDKeyRemap.capsLock])))
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, theirs])
        XCTAssertEqual(mapping("200000a12"), [brightness, volume, vendorKey])
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testTheSameEntryFromAnotherAppIsAConflictToo() throws {
        hidutil.services = [smc, Service(registryID: "200000a11", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0000, mapping: [caps])]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [caps])
        XCTAssertEqual(hidutil.jsons, [], "nothing to set")
        XCTAssertFalse(fm.fileExists(atPath: marker.path), "nothing of ours was added, so no marker")
        XCTAssertEqual(problems.last, .some(.conflicts([HIDKeyRemap.capsLock])))
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [caps], "clearing never removes what was never ours")
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testTheConflictIsNamedByItsKey() {
        XCTAssertEqual(HIDKeyRemap.displayName(usage: HIDKeyRemap.capsLock), "⇪")
        XCTAssertEqual(HIDKeyRemap.displayName(usage: 0x04), "A")
        XCTAssertEqual(HIDKeyRemap.displayName(usage: 0x3E), "F5")
        XCTAssertEqual(HIDKeyRemap.displayName(usage: 0x3E + 99), "Key 0xA1")
    }

    // MARK: - Reading fails

    func testMappingsThatCannotBeReadChangeNothing() throws {
        let before = hidutil.services
        for output in ["garbage {{", "RegistryID  Key  Value\n200000a11   UserKeyMapping   ( { HIDKeyboardModifierMappingSrc = 1; } )\n"] {
            hidutil.getOutput = output
            let c = controller()
            c.apply([capsToEscape])
            idle(c)
            XCTAssertEqual(hidutil.jsons, [], output)
            XCTAssertFalse(fm.fileExists(atPath: marker.path), output)
            XCTAssertEqual(problems.last, .some(.unreadable), output)
        }
        XCTAssertEqual(hidutil.services, before)
    }

    func testAFailingGetOrListChangesNothing() throws {
        let before = hidutil.services
        hidutil.getSucceeds = false
        var c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(problems.last, .some(.unreadable))
        // Stopping the module afterwards clears the message and still runs nothing.
        c.clear()
        idle(c)
        XCTAssertEqual(problems.last, .some(nil))

        hidutil.getSucceeds = true
        hidutil.listSucceeds = false
        c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(problems.last, .some(.unreadable))
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        XCTAssertEqual(hidutil.services, before)
    }

    func testAFailedSetIsReported() throws {
        hidutil.succeeds = false
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(problems.last, .some(.notApplied))
    }

    // MARK: - Threads, the runner and the defaults

    func testNothingWaitsForTheRead() {
        let gate = DispatchSemaphore(value: 0)
        hidutil.gate = gate
        let c = controller()
        let started = Date()
        c.apply([capsToEscape])
        c.clear()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        for _ in 0..<20 { gate.signal() }
        idle(c)
    }

    func testTheDefaultHidutilNeverReadsTheRealMapping() {
        XCTAssertNil(NoHIDUtil().get(matching: nil, timeout: 1))
        XCTAssertNil(NoHIDUtil().list(timeout: 1))
        XCTAssertTrue(EngineDependencies.live.hidutil is SystemHIDUtil)
    }

    func testTheRunnerPassesTheMatchingAndReturnsWhatTheScriptPrints() throws {
        func script(_ body: String) throws -> URL {
            let url = root.appendingPathComponent("fake-hidutil-\(UUID().uuidString).sh")
            try writeText("#!/bin/sh\n" + body + "\n", to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        let args = root.appendingPathComponent("args")
        let echo = SystemHIDUtil(executableURL: try script("echo \"$@\" >> '\(args.path)'\necho '(null)'"))
        XCTAssertEqual(echo.get(matching: "keyboard", timeout: 5), "(null)\n")
        XCTAssertEqual(echo.list(timeout: 5), "(null)\n")
        XCTAssertTrue(echo.set("{}", matching: "[{\"VendorID\":1}]", timeout: 5))
        let lines = try String(contentsOf: args, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, ["property --matching keyboard --get UserKeyMapping", "list",
                               "property --matching [{\"VendorID\":1}] --set {}"])
        XCTAssertNil(SystemHIDUtil(executableURL: try script("echo x; exit 2")).get(matching: nil, timeout: 5))
        XCTAssertNil(SystemHIDUtil(executableURL: URL(fileURLWithPath: root.path + "/missing")).get(matching: nil, timeout: 5))
    }

    func testTheMatchingNamesNothingButNumbers() {
        let devices = [HIDListedDevice(registryID: "1", vendorID: 0x46d, productID: 0xb35b, locationID: 0x1000, transport: "USB"),
                       HIDListedDevice(registryID: "2", vendorID: 0x46d, productID: 0xb35b, locationID: 0x2000, transport: "Bluetooth Low Energy")]
        XCTAssertEqual(HIDMatching.json(for: devices, withLocation: false),
                       "[{\"VendorID\":1133,\"ProductID\":45915,\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}]")
        // Per device: the USB keyboard's location is named, the Bluetooth one's never is.
        XCTAssertEqual(HIDMatching.json(for: devices, withLocation: true),
                       "[{\"VendorID\":1133,\"ProductID\":45915,\"LocationID\":4096,\"PrimaryUsagePage\":1,\"PrimaryUsage\":6},"
                       + "{\"VendorID\":1133,\"ProductID\":45915,\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}]")
    }

    // MARK: - Round 3

    /// #151: up to v0.1.0-beta.237 Caps Lock became F18. One that crashed leaves no F18 behind once a newer one applies F19.
    func testCapsLockLeftOnF18ByAnOlderVersionBecomesF19() throws {
        let older = controller()
        older.apply([HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: 0x6D)])
        idle(older)
        let newer = controller()
        let remap = try XCTUnwrap(HyperKeyChoice.capsLock.remappedTo)
        newer.apply([remap])
        idle(newer)
        XCTAssertEqual(problems.last, .some(nil), "the old entry is ours, not another app's")
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, HIDMappingEntry(remap)])
    }

    func testAnApplyOverAMarkerOfAnEarlierRunClearsItFirst() throws {
        // A run applied and crashed; its leftovers were not cleared (no clearLeftovers, or it failed).
        let before = hidutil.services
        let crashed = controller()
        crashed.apply([capsToEscape])
        idle(crashed)
        let next = controller()
        next.apply([capsToEscape])
        idle(next)
        XCTAssertEqual(problems.last, .some(nil), "our own leftovers are not another app's conflict")
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(try markerGroups()?.flatMap(\.entries).count, 2)
        next.clear()
        idle(next)
        XCTAssertEqual(hidutil.services, before, "nothing orphaned")
    }

    func testAnApplyThatCannotClearTheMarkersGroupsAppliesNothingAndKeepsTheMarker() throws {
        let crashed = controller()
        crashed.apply([capsToEscape])
        idle(crashed)
        let marked = try markerGroups()
        let applied = hidutil.services
        hidutil.getSucceeds = false
        let next = controller()
        next.apply([leftCmdToCtrl])
        idle(next)
        XCTAssertEqual(problems.last, .some(.notApplied))
        XCTAssertEqual(try markerGroups(), marked, "no group still on is dropped")
        XCTAssertEqual(hidutil.services, applied)
    }

    func testAMarkerFromAnotherBootOrWithoutAListDoesNotStopAnApply() throws {
        try writeMarker(boot: "6478DCB3-0000-4000-8000-000000000002", groups: [HIDMarkerGroup(matching: "keyboard", entries: [caps], services: nil)])
        var c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a13"), [caps])
        try writeMarker(boot: thisBoot, groups: nil)
        c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(problems.last, .some(.conflicts([HIDKeyRemap.capsLock])), "an old marker's remaps are not guessed at")
    }

    func testAGroupIsSplitIntoSingleKeyboardsWhenNoMatchingSelectsItAsAWhole() throws {
        // a (USB) and b (Bluetooth) have the same mapping and kind; c, also Bluetooth, has another mapping. No matching
        // selects exactly a and b; a can be selected alone by its location, b cannot be told from c: only b is skipped.
        let a = Service(registryID: "200000a31", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0031, mapping: [brightness])
        let b = Service(registryID: "200000a32", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0032, transport: "Bluetooth Low Energy", mapping: [brightness])
        let c = Service(registryID: "200000a33", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0033, transport: "Bluetooth Low Energy", mapping: [swapped])
        hidutil.services = [a, b, c]
        let ctl = controller()
        ctl.apply([capsToEscape])
        idle(ctl)
        XCTAssertEqual(mapping("200000a31"), [brightness, caps])
        XCTAssertEqual(mapping("200000a32"), [brightness])
        XCTAssertEqual(mapping("200000a33"), [swapped])
        XCTAssertEqual(problems.last, .some(.someKeyboardsSkipped))
        ctl.clear()
        idle(ctl)
        XCTAssertEqual(mapping("200000a31"), [brightness])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAMixedMatchingNamesTheLocationOnlyWhereItMay() throws {
        // a (USB) and b (USB) with the same mapping, c (USB) of the same kind with another one: the whole group is
        // selected by a matching that names each one's location, never a Bluetooth one's.
        let a = Service(registryID: "200000a41", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0041, mapping: [brightness])
        let b = Service(registryID: "200000a42", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0042, mapping: [brightness])
        let c = Service(registryID: "200000a43", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0043, mapping: [swapped])
        hidutil.services = [a, b, c]
        let ctl = controller()
        ctl.apply([capsToEscape])
        idle(ctl)
        XCTAssertEqual(mapping("200000a41"), [brightness, caps])
        XCTAssertEqual(mapping("200000a42"), [brightness, caps])
        XCTAssertEqual(mapping("200000a43"), [swapped, caps])
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testABluetoothKeyboardsLocationNeverReachesTheMarkerOrAMatching() throws {
        // Its LocationID is made from the Bluetooth address, even where it fits in 32 bits.
        let location: UInt64 = 0xcc5e_b163
        let a = Service(registryID: "200000a51", vendorID: 0x46d, productID: 0xb35b, locationID: location,
                        transport: "Bluetooth Low Energy", mapping: [brightness])
        let b = Service(registryID: "200000a52", vendorID: 0x46d, productID: 0xb35b, locationID: 0xffff_ffff_0000_0052,
                        transport: "Bluetooth Low Energy", mapping: [swapped])
        hidutil.services = [a, b]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        c.clear()
        idle(c)
        let forbidden = [String(location), String(location, radix: 16), String(0xffff_ffff_0000_0052 as UInt64), "LocationID"]
        let seen = (hidutil.getMatchings + hidutil.setMatchings).compactMap { $0 }
        for text in seen + [(try? String(contentsOf: marker, encoding: .utf8)) ?? ""] {
            for word in forbidden { XCTAssertFalse(text.contains(word), "\(word) in \(text)") }
        }
        // And a marker written during the apply:
        let again = controller()
        again.apply([capsToEscape])
        idle(again)
        let text = (try? String(contentsOf: marker, encoding: .utf8)) ?? ""
        for word in forbidden { XCTAssertFalse(text.contains(word), word) }
    }

    func testAFailedGroupStaysInTheMarkerAndOnlyItIsRetried() throws {
        let c = controller()
        c.apply([capsToEscape])  // group 1: usb and ble (the same mapping); group 2: the virtual keyboard
        idle(c)
        XCTAssertEqual(try markerGroups()?.count, 2)
        // Clearing the group that holds the virtual keyboard fails.
        hidutil.failSet = { matching in (matching ?? "").contains("\"VendorID\":0,") }
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey], "the group that cleared is gone")
        XCTAssertEqual(mapping("200000a13"), [caps])
        let left = try XCTUnwrap(markerGroups())
        XCTAssertEqual(left.count, 1)
        XCTAssertEqual(left.first?.services, ["200000a13"])
        // Meanwhile another app maps Caps Lock on the keyboard that was cleared: a retry must not touch it.
        var services = hidutil.services
        services[services.firstIndex { $0.registryID == "200000a11" }!].mapping.append(caps)
        hidutil.services = services
        hidutil.failSet = nil
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(mapping("200000a13"), [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testClearReportsNothingLeftForAnOldMarkerAndApplyOfNothingStaysQuiet() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        hidutil.getSucceeds = false
        // Another run's problem is on the menu; an old marker with no list is only removed and the message goes.
        let fresh = controller()
        fresh.apply([capsToEscape])  // fails: unreadable (and the marker of `c` is still there, so it is "not applied")
        idle(fresh)
        XCTAssertNotNil(problems.last.flatMap { $0 })
        try writeMarker(boot: thisBoot, groups: nil)
        let old = controller()
        old.clear()
        idle(old)
        XCTAssertEqual(problems.last, .some(nil), "an old marker is only removed, and nothing of ours is left on")
        XCTAssertFalse(fm.fileExists(atPath: marker.path))

        let none = controller()
        try? fm.removeItem(at: marker)
        none.apply([])
        idle(none)
        XCTAssertEqual(problems.last, .some(nil), "nothing to apply: nothing to say, even when the mappings cannot be read")
    }

    // MARK: - Round 4

    func testAKeyboardThatWasClearedIsNeverTouchedByARetry() throws {
        // A USB and a Bluetooth keyboard of one kind are set as one group. Then a second Bluetooth keyboard of the
        // same kind appears: clearing can select the USB one alone, not the Bluetooth one.
        let usbKeyboard = Service(registryID: "200000a61", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0061, mapping: [brightness])
        let bluetooth = Service(registryID: "200000a62", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0062,
                                transport: "Bluetooth Low Energy", mapping: [brightness])
        hidutil.services = [usbKeyboard, bluetooth]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(try markerGroups()?.count, 1)
        var services = hidutil.services
        services.append(Service(registryID: "200000a63", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0063,
                                transport: "Bluetooth Low Energy", mapping: [brightness]))
        hidutil.services = services
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a61"), [brightness], "the USB one is cleared")
        XCTAssertEqual(mapping("200000a62"), [brightness, caps], "the Bluetooth one cannot be selected alone")
        let left = try XCTUnwrap(markerGroups())
        XCTAssertEqual(left.flatMap { $0.services ?? [] }, ["200000a62"], "only the keyboard that is still on stays listed")
        // Another app maps Caps Lock on the USB keyboard: a retry leaves it alone.
        services = hidutil.services
        services[services.firstIndex { $0.registryID == "200000a61" }!].mapping.append(caps)
        hidutil.services = services
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a61"), [brightness, caps])
        XCTAssertEqual(mapping("200000a62"), [brightness, caps])
    }

    func testOnlyTheKeyboardWhoseSetFailedStaysListed() throws {
        let u1 = Service(registryID: "200000a71", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0071, mapping: [brightness])
        let u2 = Service(registryID: "200000a72", vendorID: 0x1111, productID: 0x1, locationID: 0x200_0072, mapping: [brightness])
        hidutil.services = [u1, u2]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        // Another app added a key to the second one, so the two are cleared by separate sets.
        var services = hidutil.services
        services[1].mapping.append(swapped)
        hidutil.services = services
        hidutil.failSet = { ($0 ?? "").contains("\"LocationID\":\(0x200_0072)") }
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a71"), [brightness], "cleared")
        XCTAssertEqual(mapping("200000a72"), [brightness, caps, swapped], "its set failed")
        XCTAssertEqual(try markerGroups()?.flatMap { $0.services ?? [] }, ["200000a72"])
        services = hidutil.services
        services[0].mapping.append(caps)  // another app, on the one that was cleared
        hidutil.services = services
        hidutil.failSet = nil
        c.clear()
        idle(c)
        XCTAssertEqual(mapping("200000a71"), [brightness, caps], "the retry leaves it alone")
        XCTAssertEqual(mapping("200000a72"), [brightness, swapped])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testTheTransportIsReadAtTheRegistryIdColumnNotWhereTheSameTextFirstAppears() {
        // The vendor column has the same text as the RegistryID, which runs past the Transport column's start:
        // the row does not line up, so the transport is unknown.
        let header = "VendorID ProductID LocationID         UsagePage Usage RegistryID       Transport            Class                                Product                              UserClass               Built-In "
        let id = "0x1000000000000001"
        let row = id + " 0x1 0x3140000          1         6     " + id + " USB                  SomeClass                            Some Product"
        let devices = HIDDeviceList.parse(header + "\n" + row)
        XCTAssertEqual(devices.count, 1)
        XCTAssertNil(devices.first?.transport)
        XCTAssertNil(devices.first?.allowedLocation)
    }

    func testAFailedClearDropsTheOldConflictText() throws {
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)
        var services = hidutil.services
        services[services.firstIndex { $0.registryID == "200000a11" }!].mapping.append(theirs)
        hidutil.services = services
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(problems.last, .some(.conflicts([HIDKeyRemap.capsLock])))
        hidutil.getSucceeds = false
        c.clear()
        idle(c)
        XCTAssertEqual(problems.last, .some(nil), "the module stopped: no conflict text, and no text of its own for a failed clear")
        XCTAssertNotNil(try markerGroups(), "the marker stays; the next start tries again")
    }

    func testApplyingNothingOverAMarkerThatCannotBeClearedSaysNothingAndKeepsIt() throws {
        let crashed = controller()
        crashed.apply([capsToEscape])
        idle(crashed)
        let marked = try markerGroups()
        hidutil.getSucceeds = false
        let next = controller()
        next.apply([])
        idle(next)
        XCTAssertNil(problems.last, "no 'could not be applied' for an apply of nothing")
        XCTAssertEqual(try markerGroups(), marked)
    }

    func testTheRunnerReadsOutputAbove64KBAndNonUTF8() throws {
        func script(_ body: String) throws -> URL {
            let url = root.appendingPathComponent("fake-hidutil-\(UUID().uuidString).sh")
            try writeText("#!/bin/sh\n" + body + "\n", to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        let big = try XCTUnwrap(SystemHIDUtil(executableURL: try script("head -c 300000 /dev/zero | tr '\\0' 'a'")).list(timeout: 10))
        XCTAssertEqual(big.count, 300_000)
        let odd = try XCTUnwrap(SystemHIDUtil(executableURL: try script("printf 'a\\377b'")).list(timeout: 5))
        XCTAssertTrue(odd.hasPrefix("a") && odd.hasSuffix("b"), "a byte that is not UTF-8 does not make the output unreadable")
    }
}
