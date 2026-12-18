import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The real trackpad module with a fake multitouch backend (#58): diagonal swipes and swipes in from an edge
/// fire their rules once, on a trackpad, never on a Magic Mouse; a scroll in the middle fires nothing.
final class SwipeModuleTests: XCTestCase {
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

    /// `count` fingers stacked at (x, y) moving by (dx, dy) over 10 frames, then the lift.
    private func move(_ key: UInt64, _ count: Int, x: Double, y: Double, dx: Double, dy: Double) {
        for i in 0...10 {
            let f = Double(i) / 10
            send(key, (0..<count).map { TouchPoint(id: $0, x: x + dx * f, y: y + Double($0) * 0.04 + dy * f) }, at: Double(i) * 0.015)
        }
        send(key, [], at: 0.3)
        input.performSync {}
    }

    private let edgeRule = Rule(name: "Notes", trigger: .trackpadEdgeSwipe(edge: .left), actions: [.minimizeFrontWindow])
    private let diagonalRule = Rule(name: "Corner", trigger: .trackpadSwipe(fingers: 3, direction: .upRight), actions: [.hideFrontApp])

    func testAnEdgeSwipeFiresItsRuleOnce() {
        start([.init(key: 10)], rules: [edgeRule, diagonalRule])
        move(10, 2, x: 0.03, y: 0.4, dx: 0.25, dy: 0)
        XCTAssertEqual(fired.value, [edgeRule.trigger])
    }

    func testAScrollInTheMiddleFiresNothing() {
        start([.init(key: 10)], rules: [edgeRule, diagonalRule])
        move(10, 2, x: 0.4, y: 0.4, dx: 0.25, dy: 0)
        move(10, 2, x: 0.4, y: 0.2, dx: 0, dy: 0.3)
        XCTAssertEqual(fired.value, [])
    }

    func testADiagonalFiresItsRuleAndAStraightSwipeDoesNot() {
        start([.init(key: 10)], rules: [edgeRule, diagonalRule])
        move(10, 3, x: 0.3, y: 0.2, dx: 0.2, dy: 0.25)
        XCTAssertEqual(fired.value, [diagonalRule.trigger])
        move(10, 3, x: 0.3, y: 0.2, dx: 0, dy: 0.3)
        XCTAssertEqual(fired.value, [diagonalRule.trigger], "straight up has no rule")
    }

    func testAMagicMouseNeverSwipesInFromAnEdge() {
        start([.init(key: 30, kind: .magicMouse)], rules: [edgeRule])
        move(30, 2, x: 0.03, y: 0.4, dx: 0.25, dy: 0)
        XCTAssertEqual(fired.value, [])
    }

    func testTheEngineArmsTheTrackpadForTheNewTriggers() {
        let index = RuleIndex(rules: [edgeRule, diagonalRule], excludedApps: [])
        XCTAssertEqual(index.activeTriggers(forModule: "trackpad"), [edgeRule.trigger, diagonalRule.trigger])
    }
}
