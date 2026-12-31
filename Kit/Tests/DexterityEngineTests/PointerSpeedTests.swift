import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The pointer's speed (ADR-0067 point 5) against a fake hidutil: nothing here touches this Mac's mouse.
final class PointerSpeedTests: XCTestCase {
    /// One USB mouse, Apple's built-in trackpad, an Apple Magic Trackpad and a Magic Mouse, as `hidutil list` shows them.
    private final class FakeHID: PointerHID {
        static let header = "VendorID ProductID LocationID UsagePage Usage RegistryID Transport Class Product UserClass Built-In"
        var listed = [
            "0x46d 0xb034 0x1 1 2 0x100 USB AppleUserHIDEventDriver Mouse (null) 0",
            "0x5ac 0x343 0x2 1 2 0x101 SPI AppleMultitouch Trackpad (null) 1",
            "0x4c 0x265 0x3 1 2 0x102 Bluetooth AppleMultitouch Trackpad (null) 0",
            "0x46d 0xb034 0x1 1 6 0x103 USB AppleUserHIDEventDriver Keys (null) 0",
        ]
        var values = [PointerSpeedController.accelerationKey: "45056", PointerSpeedController.linearKey: "0"]
        var connected = true
        var fails = false
        var sets: [(json: String, matching: String?)] = []

        func list(timeout: TimeInterval) -> String? { ([Self.header] + listed).joined(separator: "\n") }
        func read(_ key: String, matching: String, timeout: TimeInterval) -> String? {
            connected ? "RegistryID Key Value\n100 \(key) \(values[key] ?? "(null)")" : ""
        }
        func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool {
            if !fails { sets.append((json, matching)) }
            return !fails
        }
    }

    private let mouse = #"{"VendorID":1133,"ProductID":45108,"PrimaryUsagePage":1,"PrimaryUsage":2}"#
    private var folder: URL!
    private var marker: URL { folder.appendingPathComponent("pointer.json") }

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func controller(_ hid: FakeHID, boot: String = "a") -> PointerSpeedController {
        PointerSpeedController(markerURL: marker, hid: hid, currentBoot: { boot })
    }

    private func json(_ acceleration: Int, _ linear: Int) -> String {
        "{\"HIDMouseAcceleration\":\(acceleration),\"HIDUseLinearScalingMouseAcceleration\":\(linear)}"
    }

    private func run(_ controller: PointerSpeedController, _ settings: PointerSettings) {
        controller.apply(settings)
        XCTAssertTrue(controller.waitUntilIdle(timeout: 5))
    }

    func testOnlyTheMouseIsChangedAndGetsItsValuesBack() {
        let hid = FakeHID()
        let c = controller(hid)
        run(c, PointerSettings(speed: 2))
        XCTAssertEqual(hid.sets.map(\.matching), [mouse])
        XCTAssertEqual(hid.sets.last?.json, json(131_072, 0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        run(c, PointerSettings())
        XCTAssertEqual(hid.sets.last?.json, json(45_056, 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testAStartAfterACrashPutsTheOldValuesBackAndARestartForgetsThem() {
        for (boot, expected) in [("a", 1), ("b", 0)] {
            run(controller(FakeHID()), PointerSettings(withoutAcceleration: true))
            let hid = FakeHID()
            let next = controller(hid, boot: boot)
            next.restore()
            XCTAssertTrue(next.waitUntilIdle(timeout: 5))
            XCTAssertEqual(hid.sets.count, expected, boot)
            XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        }
    }

    func testOurValuesAreNeverWrittenDownAsTheOldOnes() {
        let hid = FakeHID()
        let c = controller(hid)
        run(c, PointerSettings(speed: 3))
        // The put-back fails and the mouse now reads as Dexterity left it.
        hid.fails = true
        hid.values[PointerSpeedController.accelerationKey] = "196608"
        run(c, PointerSettings(speed: 1))
        hid.fails = false
        run(c, PointerSettings())
        XCTAssertEqual(hid.sets.last?.json, json(45_056, 0))
    }

    func testAMouseWhoseValueCannotBeReadIsLeftAloneAndOneThatIsGoneIsForgotten() {
        let hid = FakeHID()
        hid.values[PointerSpeedController.accelerationKey] = nil
        let c = controller(hid)
        var applied: [Int] = []
        c.onApplied = { applied.append($0) }
        run(c, PointerSettings(speed: 2))
        XCTAssertTrue(hid.sets.isEmpty)
        XCTAssertEqual(applied, [0])

        hid.values[PointerSpeedController.accelerationKey] = "45056"
        run(c, PointerSettings(speed: 2))
        hid.connected = false
        hid.listed = []
        hid.sets = []
        run(c, PointerSettings())
        XCTAssertTrue(hid.sets.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testSettingsAreReadLeniently() {
        var module = ModuleSettings(enabled: true)
        module.options[PointerSettings.optionKey] = #"{"speed":99,"withoutAcceleration":"yes"}"#
        XCTAssertEqual(PointerSettings(settings: module), PointerSettings(speed: 3))
        PointerSettings().write(into: &module)
        XCTAssertNil(module.options[PointerSettings.optionKey])
    }
}
