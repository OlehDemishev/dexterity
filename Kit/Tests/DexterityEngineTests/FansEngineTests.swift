import XCTest
import DexterityCore
import FanContract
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
    private let helper = FakeHelper()
    private var time: TimeInterval = 100
    private func made(control: Bool = false) -> (FansModule, () -> Int) {
        var changes = 0
        let module = FansModule(system: system, control: helper, now: { [unowned self] in self.time })
        var context = ModuleContext(
            inputThread: InputThread(),
            settings: ModuleSettings(options: control ? [FansModule.controlKey: "true"] : [:]),
            hidRemaps: HIDRemapController(markerURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                                          hidutil: NoHIDUtil(), currentBoot: { nil }),
            fire: { _, _ in false },
            continuous: ModuleContext.ContinuousHandler(begin: { _, _ in false }, changed: { _, _ in }, ended: { _ in }),
            statusChanged: {}
        )
        context.fans = FansHost(onScreen: false, asleep: false, controlAsleep: false, changed: { changes += 1 })
        XCTAssertTrue(module.start(context: context))
        return (module, { changes })
    }

    func testNothingIsReadUntilThePageIsShownAndNothingAfterItGoes() {
        let (module, _) = made()
        XCTAssertFalse(module.isTicking)
        XCTAssertEqual(system.reads.value, 0)
        module.setOnScreen(true)
        XCTAssertTrue(module.isTicking)
        let read = expectation(description: "a reading arrives")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { read.fulfill() }
        wait(for: [read], timeout: 3)
        XCTAssertNotNil(module.latest)
        module.setOnScreen(false)
        XCTAssertFalse(module.isTicking)
        XCTAssertNil(module.latest, "shown and forgotten")
    }

    func testSleepAndStopEndTheReading() {
        let (module, _) = made()
        module.setOnScreen(true)
        module.setAsleep(true, control: true)
        XCTAssertFalse(module.isTicking)
        module.setAsleep(false, control: false)
        XCTAssertTrue(module.isTicking)
        module.stop()
        XCTAssertFalse(module.isTicking)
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

    // MARK: - Control

    func testWithoutTheSecondSwitchTheHelperIsNeverAsked() {
        let (module, _) = made()
        module.setOnScreen(true)
        XCTAssertFalse(module.choose(.turbo))
        XCTAssertFalse(module.check())
        XCTAssertTrue(helper.sent.isEmpty)
        XCTAssertEqual(helper.registrations, 0)
    }

    func testSwitchingControlOnRegistersAndOffRemoves() {
        helper.helperStatus = .notRegistered
        helper.statusAfterRegister = .requiresApproval
        let (module, _) = made()
        XCTAssertTrue(module.setControl(true))
        XCTAssertEqual(helper.registrations, 1)
        XCTAssertEqual(helper.opened, 1)
        XCTAssertTrue(module.setControl(false))
        XCTAssertEqual(helper.removals, 1)
        XCTAssertEqual(module.controlState.enabled, false)
    }

    func testTurboIsHeldAndGivenBack() {
        let (module, _) = made(control: true)
        helper.answer = { [unowned self] in self.helper.reply(for: $0) }
        module.setOnScreen(true)
        XCTAssertTrue(module.choose(.turbo))
        settle()
        XCTAssertEqual(helper.sent, [.status, .apply(targets: [4900], lease: nil)])
        XCTAssertEqual(module.controlState.profile, .turbo)
        module.setOnScreen(false)
        XCTAssertTrue(module.isTicking, "the heartbeats go on without the window")
        XCTAssertTrue(module.choose(.system))
        XCTAssertEqual(helper.sent.last, .release("lease"))
        XCTAssertFalse(module.isTicking)
    }

    func testSleepAndStopCloseTheConnectionAndForgetTheProfile() {
        let (module, _) = made(control: true)
        helper.answer = { [unowned self] in self.helper.reply(for: $0) }
        module.setOnScreen(true)
        _ = module.choose(.turbo)
        settle()
        module.setAsleep(true, control: false)
        XCTAssertEqual(module.controlState.profile, .turbo, "a dark display does not end it")
        module.setAsleep(true, control: true)
        XCTAssertEqual(helper.disconnects, 1)
        XCTAssertEqual(module.controlState.profile, .system)
        XCTAssertFalse(module.isTicking)
        module.setAsleep(false, control: false)
        module.stop()
        XCTAssertEqual(helper.disconnects, 2)
    }

    func testAnOlderHelperIsRegisteredAgainOnce() {
        helper.helperBuild = "7"
        let (module, _) = made(control: true)
        helper.answer = { [unowned self] in self.helper.reply(for: $0, build: "6") }
        module.setOnScreen(true)
        _ = module.choose(.system)
        settle()
        XCTAssertEqual(helper.removals, 1)
        _ = module.choose(.system)
        settle()
        XCTAssertEqual(helper.removals, 1)
    }

    func testTheCheckAsksOncePerTick() {
        let (module, _) = made(control: true)
        helper.answer = { request in
            var reply = CoolingReply(state: request == .status ? "automatic" : "starting", message: "", lease: request == .status ? nil : "check")
            reply.fanCheck = request == .status ? .needed : .running
            return reply
        }
        module.setOnScreen(true)
        _ = module.choose(.system)
        XCTAssertTrue(module.check())
        XCTAssertEqual(helper.sent.filter { $0 != .status }, [.check], "nothing follows before the next tick")
        module.stop()
    }

    private func settle() {
        let done = expectation(description: "main has run what was queued")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 3)
    }
}

/// A helper in memory: it registers nothing and writes to no fan.
private final class FakeHelper: FanControlSystem {
    var helperStatus = FanHelperStatus.enabled
    var statusAfterRegister = FanHelperStatus.enabled
    var helperBuild: String?
    var registrations = 0, removals = 0, opened = 0, disconnects = 0
    var sent: [FanRequest] = []
    var answer: (FanRequest) -> CoolingReply? = { _ in nil }

    func register() throws { registrations += 1; helperStatus = statusAfterRegister }
    func unregister(completion: @escaping () -> Void) { removals += 1; helperStatus = .notRegistered; completion() }
    func openSettings() { opened += 1 }
    func send(_ request: FanRequest, reply: @escaping (CoolingReply?) -> Void) {
        sent.append(request)
        reply(answer(request))
    }
    func disconnect() { disconnects += 1 }

    func reply(for request: FanRequest, build: String? = nil) -> CoolingReply {
        var reply = CoolingReply(state: "automatic", message: "",
                                 fans: [CoolingFan(index: 0, mode: 0, target: 1000, actual: 1200, minimum: 1000, maximum: 4900)])
        switch request {
        case .apply, .heartbeat: reply.lease = "lease"; return with(reply, state: "confirmed", build: build)
        default: reply.helperBuild = build; return reply
        }
    }

    private func with(_ old: CoolingReply, state: String, build: String?) -> CoolingReply {
        var new = CoolingReply(state: state, message: "", lease: old.lease, fans: old.fans)
        new.helperBuild = build
        return new
    }
}
