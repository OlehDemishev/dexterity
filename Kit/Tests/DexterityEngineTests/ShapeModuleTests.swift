import XCTest
import DexterityCore
@testable import DexterityEngine

/// Holds the modifier keys a test says are down, and counts the reads (no real keyboard is looked at).
final class FakeModifierFlags: ModifierFlagsReading {
    let held = Atomic<ModifierKeys>([])
    let reads = Atomic(0)
    func current() -> ModifierKeys {
        reads.set(reads.value + 1)
        return held.value
    }
}

/// The trackpad module with drawn shapes (#61, ADR-0046): keys are read into frames only while a shape rule that
/// begins with keys is armed (or the visualizer is open), a drawing is decided at the lift, and it is dropped, never
/// decided, by every way it can stop: Pause and sleep, a reload, the module stopping, its device going away.
/// A fake backend and fake keys: no device is opened, no real key is read.
final class ShapeModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var keys: FakeModifierFlags!
    private var buttons: FakeMouseButtons!
    private var input: InputThread!
    private var context: ModuleContext!
    private let fired = Atomic<[Trigger]>([])
    private var folder: URL!
    private let way = ShapeWay(fingers: 1, keys: [.ctrl, .opt])
    private var clock = 0.0

    override func setUp() {
        backend = FakeMultitouchBackend()
        scheduler = FakeScheduler()
        router = FrameRouter()
        backend.router = router
        keys = FakeModifierFlags()
        buttons = FakeMouseButtons()
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: scheduler), buttons: buttons, modifiers: keys)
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

    private func rules(_ triggers: [Trigger]) {
        module.rulesDidChange(RuleIndex(rules: triggers.map { Rule(name: "r", trigger: $0, actions: [.hideFrontApp]) }, excludedApps: []),
                              settings: AppSettings())
        settle()
    }

    private func start(_ triggers: [Trigger], devices ids: [UInt64] = [10]) {
        backend.present = ids.map { .init(key: $0) }
        rules(triggers)
        XCTAssertTrue(module.start(context: context))
        settle()
    }

    private func send(_ touches: [TouchPoint], at time: Double, key: UInt64 = 10) {
        guard let pointer = backend.outstanding.first(where: { $0.value == key }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
    }

    private func settle() { input.performSync { } }

    /// A point of a circle: `step` of `steps` of the way round.
    private func circle(_ step: Int, of steps: Int = 48) -> [TouchPoint] {
        let angle = 2 * Double.pi * Double(step) / Double(steps)
        return [TouchPoint(id: 1, x: 0.5 + 0.14 * cos(angle), y: 0.5 + 0.2 * sin(angle), size: 0.8, phase: .touching)]
    }

    /// Draws the circle frames from `from` up to (not including) `to`, 12 ms apart, carrying on from the last time.
    private func draw(from: Int = 0, to: Int = 49) {
        for step in from..<to {
            clock += 0.012
            send(circle(step), at: clock)
        }
        settle()
    }

    private func lift() {
        clock += 0.012
        send([], at: clock)
        settle()
    }

    private func drawAndLift() {
        draw()
        lift()
    }

    func testACircleDrawnWithTheKeysHeldFiresAtTheLift() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl, .opt])
        draw()
        XCTAssertEqual(fired.value, [], "decided at the end of the drawing, not before")
        lift()
        XCTAssertEqual(fired.value, [.shape("circle", way: way)])
    }

    func testKeysNotHeldIsOnlyPointing() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl])
        drawAndLift()
        XCTAssertEqual(fired.value, [])
        keys.held.set([.ctrl, .opt, .shift])
        drawAndLift()
        XCTAssertEqual(fired.value, [], "more keys than the rule's are not its keys")
    }

    func testKeysLetGoEndsTheDrawingAndDecidesIt() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl, .opt])
        draw()
        keys.held.set([])
        clock += 0.012
        send(circle(49), at: clock)
        settle()
        XCTAssertEqual(fired.value, [.shape("circle", way: way)], "the keys let go end the drawing, which is decided")
    }

    func testTheKeysAreReadOnlyWhileAShapeRuleWithKeysIsArmed() {
        start([.trackpadTap(fingers: 3), .shape("circle", way: ShapeWay(fingers: 5))])
        keys.held.set([.ctrl, .opt])
        drawAndLift()
        XCTAssertEqual(keys.reads.value, 0, "no rule needs the keys")
        rules([.shape("circle", way: way)])
        drawAndLift()
        XCTAssertGreaterThan(keys.reads.value, 0)
        let reads = keys.reads.value
        rules([])
        drawAndLift()
        XCTAssertEqual(keys.reads.value, reads, "and no more once the rule is gone")
    }

    func testAnIllFormedWayOrAnUnknownShapeArmsNothing() {
        start([.shape("circle", way: ShapeWay(fingers: 1)), .shape("circle", way: ShapeWay(fingers: 2, keys: [.ctrl])),
               .shape("circle", way: ShapeWay(fingers: 4, keys: [.ctrl])), .shape("heart", way: way)])
        keys.held.set([.ctrl, .opt])
        drawAndLift()
        XCTAssertEqual(fired.value, [])
        XCTAssertEqual(keys.reads.value, 0)
    }

    func testPauseAndSleepDropADrawingUnderWay() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl, .opt])
        draw(to: 30)
        module.dropWaitingTaps()
        settle()
        draw(from: 30)
        lift()
        XCTAssertEqual(fired.value, [], "the drawing began before the pause and does not fire after it")
        drawAndLift()
        XCTAssertEqual(fired.value, [.shape("circle", way: way)], "the next drawing does")
    }

    func testAReloadWithoutTheRuleDropsTheDrawing() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl, .opt])
        draw(to: 30)
        rules([.shape("square", way: way)])
        draw(from: 30)
        lift()
        XCTAssertEqual(fired.value, [], "nothing of a drawing under way survives a reload")
    }

    func testStoppingTheModuleDropsTheDrawing() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl, .opt])
        draw(to: 30)
        module.stop()
        settle()
        draw(from: 30)
        lift()
        XCTAssertEqual(fired.value, [])
    }

    func testADeviceGoingAwayDropsItsDrawing() {
        start([.shape("circle", way: way)])
        keys.held.set([.ctrl, .opt])
        draw(to: 30)
        backend.present = []
        backend.notify()
        scheduler.runPending()
        settle()
        draw(from: 30)
        lift()
        XCTAssertEqual(fired.value, [])
    }

    func testAShapeWithFiveFingersNeedsNoKeys() {
        let five = ShapeWay(fingers: 5)
        start([.shape("circle", way: five)])
        for step in 0..<49 {
            clock += 0.012
            let one = circle(step)[0]
            let touches = (0..<5).map { TouchPoint(id: $0 + 1, x: one.x - 0.12 + Double($0) * 0.06, y: one.y, size: 0.8, phase: .touching) }
            send(touches, at: clock)
        }
        lift()
        XCTAssertEqual(fired.value, [.shape("circle", way: five)])
        XCTAssertEqual(keys.reads.value, 0)
    }

    func testADragIsNeverADrawingAndTheButtonIsReadOnlyWhileAShapeIsArmed() {
        start([.trackpadTap(fingers: 3)])
        keys.held.set([.ctrl, .opt])
        drawAndLift()
        XCTAssertEqual(buttons.reads.value, 0, "no rule needs the button")
        rules([.shape("circle", way: way)])
        buttons.down.set(true)
        drawAndLift()
        XCTAssertGreaterThan(buttons.reads.value, 0)
        XCTAssertEqual(fired.value, [], "the button was down: a drag")
        buttons.down.set(false)
        drawAndLift()
        XCTAssertEqual(fired.value, [.shape("circle", way: way)])
    }

    func testFingersShapesReadTheButtonButNotTheKeys() {
        start([.shape("circle", way: ShapeWay(fingers: 4))])
        for step in 0..<10 {
            clock += 0.012
            send([TouchPoint(id: 1, x: 0.3 + Double(step) * 0.01, y: 0.5, size: 0.8, phase: .touching)], at: clock)
        }
        settle()
        XCTAssertGreaterThan(buttons.reads.value, 0)
        XCTAssertEqual(keys.reads.value, 0)
    }

    func testTheVisualizerAloneNeverReadsTheKeys() {
        start([.trackpadTap(fingers: 3)])
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        keys.held.set([.ctrl, .opt])
        drawAndLift()
        XCTAssertEqual(keys.reads.value, 0, "the visualizer is open, and no shape rule is armed")
        rules([.shape("circle", way: way)])
        drawAndLift()
        XCTAssertGreaterThan(keys.reads.value, 0, "an armed rule covers the visualizer")
    }
}
