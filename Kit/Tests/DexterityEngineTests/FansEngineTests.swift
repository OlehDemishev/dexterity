import XCTest
import DexterityCore
@testable import DexterityEngine

private final class CountingFans: FanReading {
    let reads = Atomic(0)
    func read() -> FanHardwareReading {
        reads.set(reads.value + 1)
        return FanHardwareReading(fans: .values([FanSample(actual: 1200, minimum: 1000, maximum: 4900)]), sensors: [])
    }
}

/// The module "Fans" reads only while it is on and its page is on screen, and keeps nothing afterwards (ADR-0065).
final class FansEngineTests: XCTestCase {
    private let system = CountingFans()
    private func made() -> (FansModule, () -> Int) {
        var changes = 0
        let module = FansModule(system: system)
        var context = ModuleContext(
            inputThread: InputThread(),
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                                          hidutil: NoHIDUtil(), currentBoot: { nil }),
            fire: { _, _ in false },
            continuous: ModuleContext.ContinuousHandler(begin: { _, _ in false }, changed: { _, _ in }, ended: { _ in }),
            statusChanged: {}
        )
        context.fans = FansHost(onScreen: false, asleep: false, changed: { changes += 1 })
        XCTAssertTrue(module.start(context: context))
        return (module, { changes })
    }

    func testNothingIsReadUntilThePageIsShownAndNothingAfterItGoes() {
        let (module, _) = made()
        XCTAssertFalse(module.isReading)
        XCTAssertEqual(system.reads.value, 0)
        module.setOnScreen(true)
        XCTAssertTrue(module.isReading)
        let read = expectation(description: "a reading arrives")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { read.fulfill() }
        wait(for: [read], timeout: 3)
        XCTAssertNotNil(module.latest)
        module.setOnScreen(false)
        XCTAssertFalse(module.isReading)
        XCTAssertNil(module.latest, "shown and forgotten")
    }

    func testSleepAndStopEndTheReading() {
        let (module, _) = made()
        module.setOnScreen(true)
        module.setAsleep(true)
        XCTAssertFalse(module.isReading)
        module.setAsleep(false)
        XCTAssertTrue(module.isReading)
        module.stop()
        XCTAssertFalse(module.isReading)
        XCTAssertNil(module.latest)
    }

    func testALateReadingOfAnEarlierRunIsDropped() {
        let (module, _) = made()
        module.setOnScreen(true)
        module.queue.sync {}
        module.setOnScreen(false)
        let settled = expectation(description: "main has run what was queued")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 2)
        XCTAssertNil(module.latest)
    }
}
