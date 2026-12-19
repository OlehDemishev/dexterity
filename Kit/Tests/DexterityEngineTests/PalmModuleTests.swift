import XCTest
import DexterityCore
@testable import DexterityEngine

/// Palm rejection through the trackpad module (#62, ADR-0047): a palm that lands small and grows, beside fingers or alone,
/// with taps, double taps, taps beside resting fingers, holds and swipes armed. A fake backend and fake buttons: no device is
/// opened, no event is posted.
final class PalmModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var buttons: FakeMouseButtons!
    private var input: InputThread!
    private var context: ModuleContext!
    private let fired = Atomic<[Trigger]>([])
    private var folder: URL!
    private let duration = 0.05

    override func setUp() {
        backend = FakeMultitouchBackend()
        scheduler = FakeScheduler()
        router = FrameRouter()
        backend.router = router
        buttons = FakeMouseButtons()
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: scheduler), buttons: buttons)
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fired = self.fired
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            mayWaitForDoubleTap: { _ in true },
            statusChanged: { }
        )
    }

    override func tearDown() {
        module.stop()
        input.cancel()
        XCTAssertTrue(backend.outstanding.isEmpty)
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle() { input.performSync { } }

    private func start(_ triggers: [Trigger], palm: PalmRejection = .normal) {
        var settings = AppSettings()
        settings.gestures.hold.duration = duration
        settings.gestures.palmRejection = palm
        backend.present = [.init(key: 10)]
        module.rulesDidChange(RuleIndex(rules: triggers.map { Rule(name: "r", trigger: $0, actions: [.hideFrontApp]) }, excludedApps: []),
                              settings: settings)
        XCTAssertTrue(module.start(context: context))
        settle()
    }

    private func send(_ touches: [TouchPoint], at time: Double) {
        guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route") }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
        settle()
    }

    private func finger(_ id: Int, x: Double, y: Double = 0.5, size: Double = 0.8) -> TouchPoint {
        TouchPoint(id: id, x: x, y: y, size: size, phase: .touching)
    }

    /// `count` fingers (ids 1...) and a palm (id 9) that is small until `growsAt` and big after; fingers up at `fingersUp`,
    /// palm up at `palmUp`. Frames every 0.01 s; `rise`: how far the fingers move up per second.
    private func play(fingers count: Int, growsAt: Double, fingersUp: Double, palmUp: Double, rise: Double = 0) {
        var t = 0.0
        while t < palmUp {
            var touches: [TouchPoint] = []
            if t < fingersUp {
                touches = (0..<count).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), y: 0.3 + rise * t) }
            }
            touches.append(finger(9, x: 0.85, y: 0.15, size: t < growsAt ? 1.0 : 5.0))
            send(touches, at: t)
            t += 0.01
        }
        send([], at: palmUp)
    }

    private func waitOut() {
        let done = expectation(description: "timers ran")
        DispatchQueue.global().asyncAfter(deadline: .now() + duration + 0.2) { done.fulfill() }
        wait(for: [done], timeout: 5)
        settle()
    }

    private var timers: Int { let module = self.module!; return input.performSync { module.holdTimerCount } }

    func testALoneGrowingPalmFiresNothingAndLeavesNoTimer() {
        start([.trackpadTap(fingers: 1), .trackpadDoubleTap(fingers: 1), .trackpadTipTap(resting: 1, side: .left),
               .trackpadTipTap(resting: 1, side: .right), .trackpadHold(fingers: 2)])
        for growsAt in [0.04, 0.3] {
            var t = 0.0
            while t < 0.8 {
                send([finger(9, x: 0.85, y: 0.15, size: t < growsAt ? 1.0 : 5.0)], at: t)
                t += 0.01
            }
            send([], at: 0.8)
            waitOut()
            XCTAssertEqual(fired.value, [], "grown at \(growsAt)")
            XCTAssertEqual(timers, 0)
            fired.set([])
        }
    }

    func testAGrowingPalmBesideFingersThatTapLetsThemTap() {
        for count in 1...3 {
            fired.set([])
            let tap = Trigger.trackpadTap(fingers: count)
            start([tap, .trackpadTap(fingers: count + 1)])
            play(fingers: count, growsAt: 0.04, fingersUp: 0.12, palmUp: 0.3)
            waitOut()
            XCTAssertEqual(fired.value, [tap], "\(count) fingers")
            module.stop()
            settle()
        }
    }

    func testAGrowingPalmBesideFingersThatSwipeLetsThemSwipe() {
        for count in 2...3 {
            fired.set([])
            let swipe = Trigger.trackpadSwipe(fingers: count, direction: .up)
            start([swipe, .trackpadSwipe(fingers: count + 1, direction: .up)])
            play(fingers: count, growsAt: 0.04, fingersUp: 0.3, palmUp: 0.4, rise: 1.2)
            waitOut()
            XCTAssertEqual(fired.value, [swipe], "\(count) fingers")
            module.stop()
            settle()
        }
    }

    func testAGrowingPalmBesideRestingFingersLetsThemHold() {
        for count in 2...3 {
            fired.set([])
            let hold = Trigger.trackpadHold(fingers: count)
            start([hold, .trackpadHold(fingers: count + 1)])
            play(fingers: count, growsAt: 0.04, fingersUp: 0.5, palmUp: 0.6)
            waitOut()
            XCTAssertEqual(fired.value, [hold], "\(count) fingers")
            module.stop()
            settle()
        }
        // One resting finger is no hold.
        fired.set([])
        start([.trackpadHold(fingers: 2)])
        play(fingers: 1, growsAt: 0.04, fingersUp: 0.5, palmUp: 0.6)
        waitOut()
        XCTAssertEqual(fired.value, [])
    }

    func testAPalmThatGrowsLateEndsTheTouchAndOffThereIsNoSuchEnd() {
        let swipe = Trigger.trackpadSwipe(fingers: 2, direction: .up)
        start([swipe, .trackpadSwipe(fingers: 3, direction: .up)])
        play(fingers: 2, growsAt: 0.2, fingersUp: 0.5, palmUp: 0.6, rise: 0.5)
        waitOut()
        XCTAssertEqual(fired.value, [], "grown after the window: the touch ended there")
        module.stop()
        settle()
        fired.set([])
        // With palm rejection off the same touch is a 3-finger swipe: three contacts, one of them big.
        start([swipe, .trackpadSwipe(fingers: 3, direction: .up)], palm: .off)
        play(fingers: 2, growsAt: 0.2, fingersUp: 0.5, palmUp: 0.6, rise: 0.5)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadSwipe(fingers: 3, direction: .up)])
    }
}
