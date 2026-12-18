import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The real trackpad module with a fake multitouch backend (#65): a slide begins once, follows, and its end
/// reaches the engine on every way out the module sees: lift, device gone, module stopped, rules changed.
final class TrackpadModuleEdgeTests: XCTestCase {
    private enum Seen: Equatable {
        case begin(Trigger, Int?)
        case changed(Int?)
        case ended(Int?)
    }

    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var input: InputThread!
    private var folder: URL!
    private let seen = Atomic<[Seen]>([])
    private let fired = Atomic<[Trigger]>([])
    private let accept = Atomic(true)

    override func setUp() {
        backend = FakeMultitouchBackend()
        scheduler = FakeScheduler()
        router = FrameRouter()
        backend.router = router
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: scheduler))
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        module.stop()
        input.performSync {}
        input.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    private func start(_ devices: [FakeMultitouchBackend.Device], rules: [Rule]) {
        let seen = self.seen, fired = self.fired, accept = self.accept
        let context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            continuous: ModuleContext.ContinuousHandler(
                begin: { trigger, device in
                    seen.set(seen.value + [.begin(trigger, device)])
                    return accept.value
                },
                changed: { device, _ in
                    if seen.value.last != .changed(device) { seen.set(seen.value + [.changed(device)]) }
                },
                ended: { device in seen.set(seen.value + [.ended(device)]) }
            ),
            statusChanged: {}
        )
        backend.present = devices
        XCTAssertTrue(module.start(context: context))
        module.rulesDidChange(RuleIndex(rules: rules, excludedApps: []), settings: AppSettings())
        settle()
    }

    private let edgeRule = Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume)])

    private func settle() { input.performSync {} }

    @discardableResult
    private func send(_ key: UInt64, _ touches: [TouchPoint], at time: Double) -> Int? {
        guard let pointer = backend.outstanding.first(where: { $0.value == key }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return nil }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
        return route.device
    }

    /// One finger on the right edge moving up, without the lift.
    private func slideUp(_ key: UInt64, frames: Int = 20) {
        for i in 0..<frames {
            send(key, [TouchPoint(id: 1, x: 0.99, y: 0.2 + Double(i) * 0.01)], at: Double(i) * 0.01)
        }
        settle()
    }

    func testASlideBeginsOnceFollowsAndEndsOnTheLift() {
        start([.init(key: 10)], rules: [edgeRule])
        slideUp(10)
        let device = send(10, [], at: 0.5)
        settle()
        XCTAssertEqual(seen.value, [.begin(edgeRule.trigger, device), .changed(device), .ended(device)])
        XCTAssertEqual(fired.value, [])
    }

    /// A turn with 3 fingers (#86): begins once, follows, ends at the first finger that leaves; the rotation never fires.
    func testAThreeFingerTurnBeginsOnceFollowsAndEndsAtTheFirstLift() {
        let turn = Trigger.trackpadTurn(fingers: 3)
        let rotation = Trigger.trackpadRotate(fingers: 3, direction: .clockwise)
        start([.init(key: 10)], rules: [Rule(name: "Volume", trigger: turn, actions: [.adjustLevel(level: .volume)]),
                                        Rule(name: "Rotate", trigger: rotation, actions: [.hideFrontApp])])
        func hand(_ i: Int) -> [TouchPoint] {
            (0..<3).map { finger in
                let angle = (Double(i) * 6 + Double(finger) * 120) * .pi / 180
                return TouchPoint(id: finger, x: 0.5 + 0.12 * cos(angle), y: 0.5 + 0.12 * sin(angle))
            }
        }
        var device: Int?
        for i in 0..<25 { device = send(10, hand(i), at: Double(i) * 0.015) }
        settle()
        XCTAssertEqual(seen.value, [.begin(turn, device), .changed(device)])
        send(10, Array(hand(24).prefix(2)), at: 0.5)
        settle()
        XCTAssertEqual(seen.value, [.begin(turn, device), .changed(device), .ended(device)])
        send(10, [], at: 0.52)
        settle()
        XCTAssertEqual(seen.value.count, 3, "the last lift says nothing more")
        XCTAssertEqual(fired.value, [], "a turn that began takes its rotation")
    }

    /// Refused (the engine says no), the rotation of the same fingers fires on the frame the turn would have begun.
    func testARefusedTurnLeavesTheRotationToFire() {
        accept.set(false)
        let turn = Trigger.trackpadTurn(fingers: 3)
        let rotation = Trigger.trackpadRotate(fingers: 3, direction: .counterclockwise)
        start([.init(key: 10)], rules: [Rule(name: "Volume", trigger: turn, actions: [.adjustLevel(level: .volume)]),
                                        Rule(name: "Rotate", trigger: rotation, actions: [.hideFrontApp])])
        for i in 0..<25 {
            let touches = (0..<3).map { finger -> TouchPoint in
                let angle = (Double(i) * 6 + Double(finger) * 120) * .pi / 180
                return TouchPoint(id: finger, x: 0.5 + 0.12 * cos(angle), y: 0.5 + 0.12 * sin(angle))
            }
            send(10, touches, at: Double(i) * 0.015)
        }
        send(10, [], at: 0.5)
        settle()
        XCTAssertEqual(fired.value, [rotation])
        XCTAssertEqual(seen.value.count, 1, "asked once, refused: no changes, no end")
    }

    /// A spread with 3 fingers (#91): begins once, follows, ends at the first finger that leaves; the pinch never fires.
    func testAThreeFingerSpreadBeginsOnceFollowsAndEndsAtTheFirstLift() {
        let spread = Trigger.trackpadSpread(fingers: 3)
        let pinch = Trigger.trackpadPinch(fingers: 3, direction: .outward)
        start([.init(key: 10)], rules: [Rule(name: "Volume", trigger: spread, actions: [.adjustLevel(level: .volume)]),
                                        Rule(name: "Pinch", trigger: pinch, actions: [.hideFrontApp])])
        func hand(_ i: Int) -> [TouchPoint] {
            (0..<3).map { finger in
                let angle = Double(finger) * 120 * Double.pi / 180
                let radius = 0.05 + Double(i) * 0.004
                return TouchPoint(id: finger, x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
            }
        }
        var device: Int?
        for i in 0..<25 { device = send(10, hand(i), at: Double(i) * 0.015) }
        settle()
        XCTAssertEqual(seen.value, [.begin(spread, device), .changed(device)])
        send(10, Array(hand(24).prefix(2)), at: 0.5)
        settle()
        XCTAssertEqual(seen.value, [.begin(spread, device), .changed(device), .ended(device)])
        send(10, [], at: 0.52)
        settle()
        XCTAssertEqual(seen.value.count, 3, "the last lift says nothing more")
        XCTAssertEqual(fired.value, [], "a spread that began takes its pinch")
    }

    /// Refused (the engine says no), the pinch of the same fingers fires on the frame the spread would have begun.
    func testARefusedSpreadLeavesThePinchToFire() {
        accept.set(false)
        let spread = Trigger.trackpadSpread(fingers: 3)
        let pinch = Trigger.trackpadPinch(fingers: 3, direction: .outward)
        start([.init(key: 10)], rules: [Rule(name: "Volume", trigger: spread, actions: [.adjustLevel(level: .volume)]),
                                        Rule(name: "Pinch", trigger: pinch, actions: [.hideFrontApp])])
        for i in 0..<25 {
            let touches = (0..<3).map { finger -> TouchPoint in
                let angle = Double(finger) * 120 * Double.pi / 180
                let radius = 0.05 + Double(i) * 0.004
                return TouchPoint(id: finger, x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
            }
            send(10, touches, at: Double(i) * 0.015)
        }
        send(10, [], at: 0.5)
        settle()
        XCTAssertEqual(fired.value, [pinch])
        XCTAssertEqual(seen.value.count, 1, "asked once, refused: no changes, no end")
    }

    /// A slide with 3 fingers (#84): begins once, follows, and ends at the first finger that leaves.
    func testAThreeFingerSlideBeginsOnceFollowsAndEndsAtTheFirstLift() {
        let slide = Trigger.trackpadSlide(fingers: 3, axis: .vertical)
        start([.init(key: 10)], rules: [Rule(name: "Volume", trigger: slide, actions: [.adjustLevel(level: .volume)])])
        func hand(_ i: Int) -> [TouchPoint] { (0..<3).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.2 + Double(i) * 0.02) } }
        var device: Int?
        for i in 0..<25 { device = send(10, hand(i), at: Double(i) * 0.015) }
        settle()
        XCTAssertEqual(seen.value, [.begin(slide, device), .changed(device)])
        send(10, Array(hand(24).prefix(2)), at: 0.5)
        settle()
        XCTAssertEqual(seen.value, [.begin(slide, device), .changed(device), .ended(device)])
        send(10, [], at: 0.52)
        settle()
        XCTAssertEqual(seen.value.count, 3, "the last lift says nothing more")
        XCTAssertEqual(fired.value, [], "a slide that began takes its place: no swipe")
    }

    func testAGoneDeviceEndsItsSlide() {
        start([.init(key: 10), .init(key: 20)], rules: [edgeRule])
        slideUp(10)
        let first = seen.value.first
        backend.present = [.init(key: 20)]
        backend.notify()
        scheduler.runPending()
        settle()
        guard case .begin(_, let device)? = first else { return XCTFail("no begin") }
        XCTAssertEqual(seen.value.last, .ended(device))
    }

    func testStoppingTheModuleEndsTheSlide() {
        start([.init(key: 10)], rules: [edgeRule])
        slideUp(10)
        module.stop()
        settle()
        guard case .ended? = seen.value.last else { return XCTFail("\(seen.value)") }
    }

    func testRulesChangingMidSlideEndIt() {
        start([.init(key: 10)], rules: [edgeRule])
        slideUp(10)
        module.rulesDidChange(RuleIndex(rules: [], excludedApps: []), settings: AppSettings())
        settle()
        guard case .ended? = seen.value.last else { return XCTFail("\(seen.value)") }
        // The rest of that touch does nothing, and nothing waits for an edge any more.
        slideUp(10)
        send(10, [], at: 0.5)
        settle()
        XCTAssertEqual(seen.value.filter { if case .begin = $0 { return true } else { return false } }.count, 1)
    }

    func testARefusedStartGivesNoChangesAndNoEnd() {
        accept.set(false)
        start([.init(key: 10)], rules: [edgeRule])
        slideUp(10)
        send(10, [], at: 0.5)
        settle()
        XCTAssertEqual(seen.value.count, 1)
        guard case .begin? = seen.value.first else { return XCTFail("\(seen.value)") }
    }

    func testAMagicMouseNeverSlides() {
        start([.init(key: 30, kind: .magicMouse)], rules: [edgeRule])
        slideUp(30)
        send(30, [], at: 0.5)
        settle()
        XCTAssertEqual(seen.value, [])
    }
}
