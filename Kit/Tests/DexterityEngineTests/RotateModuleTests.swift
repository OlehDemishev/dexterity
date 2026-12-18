import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The real trackpad module with a fake multitouch backend (#59): rotations fire their rules once, on a
/// trackpad, never on a Magic Mouse; a two-finger scroll and a pinch fire nothing but what they are.
final class RotateModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var input: InputThread!
    private var folder: URL!
    private let fired = Atomic<[Trigger]>([])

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
        let fired = self.fired
        let context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            continuous: ModuleContext.ContinuousHandler(begin: { _, _ in false }, changed: { _, _ in }, ended: { _ in }),
            statusChanged: {}
        )
        backend.present = devices
        XCTAssertTrue(module.start(context: context))
        module.rulesDidChange(RuleIndex(rules: rules, excludedApps: []), settings: AppSettings())
        input.performSync {}
    }

    private func send(_ key: UInt64, _ touches: [TouchPoint], at time: Double) {
        guard let pointer = backend.outstanding.first(where: { $0.value == key }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route for \(key)") }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
    }

    /// Frames made in core tests (`RotateTests.hand`), sent through the backend, then the lift.
    private func play(_ key: UInt64, _ frames: [TouchFrame]) {
        for frame in frames where !frame.touches.isEmpty { send(key, frame.touches, at: frame.timestamp) }
        send(key, [], at: (frames.last?.timestamp ?? 0) + 0.05)
        input.performSync {}
    }

    /// `count` fingers stacked at (x, y) moving by (dx, dy) over 10 frames, then the lift.
    private func move(_ key: UInt64, _ count: Int, x: Double, y: Double, dx: Double, dy: Double) {
        for i in 0...10 {
            let f = Double(i) / 10
            send(key, (0..<count).map { TouchPoint(id: $0, x: x + dx * f, y: y + Double($0) * 0.04 + dy * f) }, at: Double(i) * 0.015)
        }
        send(key, [], at: 0.3)
        input.performSync {}
    }

    private let rotateRule = Rule(name: "Turn", trigger: .trackpadRotate(fingers: 2, direction: .clockwise), actions: [.minimizeFrontWindow])
    private let pinchRule = Rule(name: "Zoom", trigger: .trackpadPinch(fingers: 2, direction: .outward), actions: [.hideFrontApp])

    /// Two fingers 15 mm from their centre turning `degrees` (counterclockwise positive), optionally spreading.
    private func turn(_ degrees: Double, spread: Double = 1) -> [TouchFrame] {
        (0...20).map { step -> TouchFrame in
            let f = Double(step) / 20
            let touches = (0..<2).map { i -> TouchPoint in
                let a = (10 + Double(i) * 180 + degrees * f) * .pi / 180
                let r = 0.15 * (1 + (spread - 1) * f)
                return TouchPoint(id: i, x: 0.5 + r * cos(a), y: 0.5 + r * sin(a))
            }
            return TouchFrame(timestamp: Double(step) * 0.015, touches: touches)
        }
    }

    func testARotationFiresItsRuleOnce() {
        start([.init(key: 10)], rules: [rotateRule, pinchRule])
        play(10, turn(-60))
        XCTAssertEqual(fired.value, [rotateRule.trigger])
        play(10, turn(60))
        XCTAssertEqual(fired.value, [rotateRule.trigger], "counterclockwise has no rule")
    }

    func testAScrollFiresNothingAndAPinchIsAPinch() {
        start([.init(key: 10)], rules: [rotateRule, pinchRule])
        move(10, 2, x: 0.4, y: 0.2, dx: 0, dy: 0.3)
        move(10, 2, x: 0.2, y: 0.4, dx: 0.3, dy: 0)
        XCTAssertEqual(fired.value, [])
        play(10, turn(-10, spread: 1.6))
        XCTAssertEqual(fired.value, [pinchRule.trigger])
    }

    func testAMagicMouseNeverRotates() {
        start([.init(key: 30, kind: .magicMouse)], rules: [rotateRule])
        play(30, turn(-60))
        XCTAssertEqual(fired.value, [])
    }

    func testTheEngineArmsTheTrackpadForRotations() {
        let index = RuleIndex(rules: [rotateRule], excludedApps: [])
        XCTAssertEqual(index.activeTriggers(forModule: "trackpad"), [rotateRule.trigger])
    }
}
