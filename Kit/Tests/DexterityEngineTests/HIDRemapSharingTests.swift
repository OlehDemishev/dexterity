import XCTest
import DexterityCore
@testable import DexterityEngine

/// #67: Dexterity shares hidutil's one mapping with other apps (BetterDisplay maps the brightness keys). Only the
/// fake hidutil runs here; the Mac's real mapping is never read or changed.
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
    /// BetterDisplay: a brightness key of the consumer page to F14, and one more.
    private let brightness = HIDMappingEntry(src: 0xC_0000_0040, dst: 0x7_0000_0069)
    private let volume = HIDMappingEntry(src: 0xC_0000_00E9, dst: 0x7_0000_006B)

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        marker = root.appendingPathComponent("marker.json")
        hidutil = FakeHIDUtil()
        hidutil.markerURL = marker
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

    private func writeMarker(boot: String?, added: [HIDMappingEntry]?) throws {
        struct Marker: Encodable { var bootSessionUUID: String?; var added: [HIDMappingEntry]? }
        try JSONEncoder().encode(Marker(bootSessionUUID: boot, added: added)).write(to: marker)
    }

    private func markerEntries() throws -> [HIDMappingEntry]? {
        struct Marker: Decodable { var added: [HIDMappingEntry]? }
        return try JSONDecoder().decode(Marker.self, from: Data(contentsOf: marker)).added
    }

    // MARK: - Apply and clear

    func testApplyKeepsTheOtherAppsEntriesAndAddsOurs() throws {
        hidutil.mapping = [brightness, volume]
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.mapping, [brightness, volume, caps])
        XCTAssertEqual(try markerEntries(), [caps], "the marker names exactly what Dexterity added")
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testClearRemovesOnlyOurs() throws {
        hidutil.mapping = [brightness, volume]
        let c = controller()
        c.apply([capsToEscape, leftCmdToCtrl])
        idle(c)
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.mapping, [brightness, volume])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testClearLeavesAnEntryAnotherAppChangedMeanwhile() throws {
        let c = controller()
        c.apply([capsToEscape, leftCmdToCtrl])
        idle(c)
        // Another app took Caps Lock over (same source, its own destination) and added a key.
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)
        hidutil.mapping = [theirs, cmd, brightness]
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.mapping, [theirs, brightness], "only the entry that is still ours, unchanged, goes")
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testClearWhenOursAreAlreadyGoneSetsNothing() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        hidutil.mapping = [brightness]  // someone replaced the whole mapping
        let setsBefore = hidutil.jsons.count
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.jsons.count, setsBefore, "nothing of ours to remove: the mapping is not touched")
        XCTAssertEqual(hidutil.mapping, [brightness])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testApplyingTwiceIsTheSameAsOnce() throws {
        hidutil.mapping = [brightness]
        let c = controller()
        c.apply([capsToEscape])
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.mapping, [brightness, caps], "no duplicate, and our own entry is not a conflict")
        XCTAssertEqual(hidutil.jsons.count, 1)
        XCTAssertEqual(problems.last, .some(nil))
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.mapping, [brightness])
    }

    func testApplyingADifferentListReplacesOnlyOurOldEntries() throws {
        hidutil.mapping = [brightness]
        let c = controller()
        c.apply([capsToEscape])
        c.apply([leftCmdToCtrl])
        idle(c)
        XCTAssertEqual(hidutil.mapping, [brightness, cmd])
        XCTAssertEqual(try markerEntries(), [cmd])
    }

    func testApplyingNothingNewAfterOursWereAppliedRemovesThem() throws {
        let c = controller()
        c.apply([capsToEscape])
        c.apply([])
        idle(c)
        XCTAssertEqual(hidutil.mapping, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    // MARK: - After a crash

    func testLeftoversOfACrashAreRemovedByTheMarkersList() throws {
        hidutil.mapping = [brightness]
        let crashed = controller()
        crashed.apply([capsToEscape])
        idle(crashed)
        // "Crash": nothing cleared. The next run starts, another app added a key meanwhile.
        hidutil.mapping = hidutil.mapping + [volume]
        let next = controller()
        next.clearLeftovers()
        idle(next)
        XCTAssertEqual(hidutil.mapping, [brightness, volume])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testLeftoversAreRemovedOnlyWhileTheyAreUnchanged() throws {
        try writeMarker(boot: thisBoot, added: [caps])
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)
        hidutil.mapping = [theirs]
        let c = controller()
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.mapping, [theirs])
        XCTAssertEqual(hidutil.jsons, [], "nothing of ours is on: no set")
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAMarkerFromAnotherBootIsOnlyRemoved() throws {
        try writeMarker(boot: "6478DCB3-0000-4000-8000-000000000002", added: [caps])
        hidutil.mapping = [caps]
        let c = controller()
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.gets, 0)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAnOldMarkerWithoutAListOnlyGoes() throws {
        // Written before #67: it does not say which entries are ours, and guessing could take another app's
        // away. Hidutil is not run; at worst an old remap of Dexterity stays until the Mac restarts.
        try writeMarker(boot: thisBoot, added: nil)
        hidutil.mapping = [caps, brightness]
        let c = controller()
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.gets, 0)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertEqual(hidutil.mapping, [caps, brightness])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        // A marker that cannot be read at all is the same.
        try "not json".write(to: marker, atomically: true, encoding: .utf8)
        c.clearLeftovers()
        idle(c)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }

    func testAFailedClearKeepsTheMarkerAndItsList() throws {
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        hidutil.getSucceeds = false
        c.clear()
        idle(c)
        XCTAssertEqual(try markerEntries(), [caps], "could not read the mapping: tried again at the next start")
        XCTAssertEqual(hidutil.mapping, [caps])
    }

    // MARK: - Conflicts

    func testAKeyAnotherAppMapsIsNeverReplaced() throws {
        let theirs = HIDMappingEntry(src: caps.src, dst: 0x7_0000_0004)  // Caps Lock to A
        hidutil.mapping = [theirs, brightness]
        let c = controller()
        c.apply([capsToEscape, leftCmdToCtrl])
        idle(c)
        XCTAssertEqual(hidutil.mapping, [theirs, brightness, cmd], "their entry stays, the free key is applied")
        XCTAssertEqual(try markerEntries(), [cmd], "the marker never claims their entry")
        XCTAssertEqual(problems.last, .some(.conflicts([HIDKeyRemap.capsLock])))
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.mapping, [theirs, brightness])
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testTheSameEntryFromAnotherAppIsAConflictToo() throws {
        hidutil.mapping = [caps]  // someone else maps exactly what we want
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.mapping, [caps])
        XCTAssertEqual(hidutil.jsons, [], "nothing to set")
        XCTAssertFalse(fm.fileExists(atPath: marker.path), "nothing of ours was added, so no marker")
        XCTAssertEqual(problems.last, .some(.conflicts([HIDKeyRemap.capsLock])))
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.mapping, [caps], "clearing never removes what was never ours")
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testTheConflictIsNamedByItsKey() {
        XCTAssertEqual(HIDKeyRemap.displayName(usage: HIDKeyRemap.capsLock), "⇪")
        XCTAssertEqual(HIDKeyRemap.displayName(usage: 0x04), "A")
        XCTAssertEqual(HIDKeyRemap.displayName(usage: 0x3E), "F5")
        XCTAssertEqual(HIDKeyRemap.displayName(usage: 0x3E + 99), "Key 0xA1")
    }

    // MARK: - Reading the mapping

    func testAMappingThatCannotBeReadChangesNothing() throws {
        hidutil.mapping = [brightness]
        for output in ["garbage {{", "{ \"a\" = 1; }", "( { HIDKeyboardModifierMappingSrc = 1; } )",
                       "( { HIDKeyboardModifierMappingSrc = 1; HIDKeyboardModifierMappingDst = 2; Other = 3; } )"] {
            hidutil.getOutput = .some(output)
            let c = controller()
            c.apply([capsToEscape])
            idle(c)
            XCTAssertEqual(hidutil.jsons, [], output)
            XCTAssertFalse(fm.fileExists(atPath: marker.path), output)
            XCTAssertEqual(problems.last, .some(.unreadable), output)
        }
    }

    func testAFailingGetChangesNothing() throws {
        hidutil.mapping = [brightness]
        hidutil.getSucceeds = false
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
        XCTAssertEqual(hidutil.mapping, [brightness])
        XCTAssertEqual(problems.last, .some(.unreadable))
        // Stopping the module afterwards clears the message and still runs nothing.
        c.clear()
        idle(c)
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertEqual(problems.last, .some(nil))
    }

    func testAFailedSetIsReported() throws {
        hidutil.succeeds = false
        let c = controller()
        c.apply([capsToEscape])
        idle(c)
        XCTAssertEqual(problems.last, .some(.notApplied))
    }

    func testBothFormsOfTheMappingAreRead() {
        XCTAssertEqual(HIDMapping.parse("(null)"), [])
        XCTAssertEqual(HIDMapping.parse(""), [])
        XCTAssertEqual(HIDMapping.parse("(\n)\n"), [])
        XCTAssertEqual(HIDMapping.parse("""
            (
                {
                    HIDKeyboardModifierMappingDst = 30064771129;
                    HIDKeyboardModifierMappingSrc = 30064771300;
                },
                {
                    HIDKeyboardModifierMappingDst = 30064771177;
                    HIDKeyboardModifierMappingSrc = 51539607616;
                }
            )
            """), [HIDMappingEntry(src: 30064771300, dst: 30064771129), HIDMappingEntry(src: 51539607616, dst: 30064771177)])
        XCTAssertEqual(HIDMapping.parse("[{\"HIDKeyboardModifierMappingSrc\":5,\"HIDKeyboardModifierMappingDst\":6}]"),
                       [HIDMappingEntry(src: 5, dst: 6)])
    }

    // MARK: - Threads and the defaults

    func testNothingWaitsForTheRead() {
        let gate = DispatchSemaphore(value: 0)
        hidutil.gate = gate
        let c = controller()
        let started = Date()
        c.apply([capsToEscape])
        c.clear()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        gate.signal()
        gate.signal()
        idle(c)
    }

    func testTheDefaultHidutilNeverReadsTheRealMapping() {
        XCTAssertNil(NoHIDUtil().get(timeout: 1))
        XCTAssertTrue(EngineDependencies.live.hidutil is SystemHIDUtil)
    }

    func testTheRunnerPrintsWhatTheScriptPrintsAndFailsOnAnExitStatus() throws {
        func script(_ body: String) throws -> URL {
            let url = root.appendingPathComponent("fake-hidutil-\(UUID().uuidString).sh")
            try writeText("#!/bin/sh\n" + body + "\n", to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        XCTAssertEqual(SystemHIDUtil(executableURL: try script("echo '(null)'")).get(timeout: 5), "(null)\n")
        XCTAssertNil(SystemHIDUtil(executableURL: try script("echo x; exit 2")).get(timeout: 5))
        XCTAssertNil(SystemHIDUtil(executableURL: URL(fileURLWithPath: root.path + "/missing")).get(timeout: 5))
    }
}
