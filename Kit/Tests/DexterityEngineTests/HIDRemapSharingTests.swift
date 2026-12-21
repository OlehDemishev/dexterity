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
    private var ble: Service { Service(registryID: "200000a12", vendorID: 0x2222, productID: 0x2, locationID: 0xffff_ffff_0000_1234, mapping: [brightness, volume, vendorKey]) }
    private var virtual: Service { Service(registryID: "200000a13", mapping: []) }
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

    func testTheDeviceListIsRead() {
        let text = """
            Services:
            VendorID ProductID LocationID         UsagePage Usage RegistryID       Transport            Class                                Product                              UserClass               Built-In
            0x0      0x0       0x54523564         65280     5     0x200000001      (null)               SomeSMC                              Some sensor                          (null)                  1
            0x46d    0xb35b    0xffffffffcc5eb163 1         6     0x200000a12      Bluetooth Low Energy SomeService                  Some keyboard                        SomeDriver              0
            0x303a   0x1001    0x3140000          1         6     0x200000a11      USB                  SomeService                          Some keyboard                        SomeDriver              0

            Devices:
            VendorID ProductID LocationID UsagePage Usage Transport Class Product
            """
        XCTAssertEqual(HIDDeviceList.parse(text), [
            HIDListedDevice(registryID: "200000001", vendorID: 0, productID: 0, locationID: 0x54523564),
            HIDListedDevice(registryID: "200000a12", vendorID: 0x46d, productID: 0xb35b, locationID: 0xffffffffcc5eb163),
            HIDListedDevice(registryID: "200000a11", vendorID: 0x303a, productID: 0x1001, locationID: 0x3140000),
        ])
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
                                locationID: 0xffff_ffff_0000_aaaa, mapping: [swapped])
        hidutil.services = [smc, usb, lookAlike]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(mapping("200000a11"), [brightness, volume, vendorKey, caps])
        XCTAssertEqual(mapping("200000a15"), [swapped], "left exactly as it was")
        XCTAssertEqual(problems.last, .some(.someKeyboardsSkipped))
    }

    func testNothingIsSetWhenNoKeyboardCanBeSelected() throws {
        let a = Service(registryID: "200000a21", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0001, mapping: [swapped])
        let b = Service(registryID: "200000a22", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0002, mapping: [])
        hidutil.services = [a, b]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        XCTAssertEqual(problems.last, .some(.someKeyboardsSkipped))
    }

    func testTwoKeyboardsOfTheSameKindAndMappingAreSetTogether() throws {
        let a = Service(registryID: "200000a21", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0001, mapping: [brightness])
        let b = Service(registryID: "200000a22", vendorID: 0x1111, productID: 0x1, locationID: 0xffff_ffff_0000_0002, mapping: [brightness])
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
        let devices = [HIDListedDevice(registryID: "1", vendorID: 0x46d, productID: 0xb35b, locationID: 0x1000),
                       HIDListedDevice(registryID: "2", vendorID: 0x46d, productID: 0xb35b, locationID: 0x2000)]
        XCTAssertEqual(HIDMatching.json(for: devices, withLocation: false),
                       "[{\"VendorID\":1133,\"ProductID\":45915,\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}]")
        XCTAssertEqual(HIDMatching.json(for: devices, withLocation: true).components(separatedBy: "LocationID").count, 3)
        XCTAssertFalse(HIDMatching.canUseLocation(HIDListedDevice(registryID: "3", vendorID: 0, productID: 0, locationID: 0xffff_ffff_cc5e_b163)))
    }
}
