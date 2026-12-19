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
    private let recorded = Atomic<[ShapeCaptureResult]>([])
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
        let recorded = self.recorded
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            mayWaitForDoubleTap: { _ in true },
            shapeRecorded: { recorded.set(recorded.value + [$0]) },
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

    // MARK: - Own shapes (ADR-0046, step 2)

    /// The corners of a U, in the unit box and as 49 steps of a drawing 0.2 wide and 0.3 tall on the pad.
    private static let corners = [ShapePoint(x: 0, y: 1), ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0), ShapePoint(x: 1, y: 1)]

    private func uPoint(_ step: Int, of steps: Int = 48) -> ShapePoint {
        let along = Double(step) / Double(steps) * 3
        let leg = min(2, Int(along))
        let t = along - Double(leg)
        let a = Self.corners[leg]
        let b = Self.corners[leg + 1]
        return ShapePoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// A shape of one's own that is none of the ready-made ones: a U.
    private func ownU() -> OwnShape {
        let sample = OwnShape.sample(from: (0...48).map { uPoint($0) }) ?? []
        return OwnShape(name: "U", onlyAsDrawn: false, samples: [sample])
    }

    private func drawU(from: Int = 0, to: Int = 49) {
        for step in from..<to {
            clock += 0.012
            let p = uPoint(step)
            send([TouchPoint(id: 1, x: 0.4 + 0.2 * p.x, y: 0.35 + 0.3 * p.y, size: 0.8, phase: .touching)], at: clock)
        }
        settle()
    }

    func testAnOwnShapeIsRecognizedOnceTheModuleKnowsIt() {
        let oval = ownU()
        XCTAssertNil(oval.problem)
        start([.shape(oval.id, way: way)])
        keys.held.set([.ctrl, .opt])
        drawU()
        lift()
        XCTAssertEqual(fired.value, [], "the module does not know the shape yet")
        module.shapesDidChange(ShapeLibrary(own: [oval]))
        settle()
        drawU()
        lift()
        XCTAssertEqual(fired.value, [.shape(oval.id, way: way)])
    }

    func testAChangeOfShapesDropsTheDrawingUnderWay() {
        let oval = ownU()
        module.shapesDidChange(ShapeLibrary(own: [oval]))
        start([.shape(oval.id, way: way)])
        keys.held.set([.ctrl, .opt])
        drawU(to: 30)
        module.shapesDidChange(ShapeLibrary(own: [oval, OwnShape(name: "Other", onlyAsDrawn: false, samples: oval.samples)]))
        settle()
        drawU(from: 30)
        lift()
        XCTAssertEqual(fired.value, [], "the drawing began before the change")
        drawU()
        lift()
        XCTAssertEqual(fired.value, [.shape(oval.id, way: way)])
    }

    func testRecordingADrawingArmsNoRuleAndReportsEachDrawing() {
        start([.shape("circle", way: way)])
        module.setShapeRecording(true)
        settle()
        drawAndLift()
        XCTAssertEqual(fired.value, [], "no rule runs while a drawing is recorded")
        XCTAssertEqual(recorded.value.count, 1)
        guard case .drawn(let sample)? = recorded.value.first else { return XCTFail("\(recorded.value)") }
        XCTAssertEqual(sample.count, 64)
        // With the keys held, a shape rule would have begun: still only the recording.
        keys.held.set([.ctrl, .opt])
        drawAndLift()
        XCTAssertEqual(fired.value, [])
        XCTAssertEqual(recorded.value.count, 2)
        module.setShapeRecording(false)
        settle()
        recorded.set([])
        drawAndLift()
        XCTAssertEqual(fired.value, [.shape("circle", way: way)], "the rules are armed again")
        XCTAssertEqual(recorded.value.count, 0)
    }

    func testEndingTheRecordingOrStoppingTheModuleDropsADrawingUnderWay() {
        start([])
        module.setShapeRecording(true)
        settle()
        draw(to: 30)
        module.setShapeRecording(false)
        settle()
        draw(from: 30)
        lift()
        XCTAssertEqual(recorded.value.count, 0, "half a drawing is nothing after the end")
        module.setShapeRecording(true)
        settle()
        draw(to: 30)
        module.stop()
        settle()
        XCTAssertEqual(recorded.value.count, 0)
    }

    func testARecordedDrawingNeedsNoKeysAndTwoFingersAreNoDrawing() {
        start([])
        module.setShapeRecording(true)
        settle()
        for step in 0..<49 {
            clock += 0.012
            let one = circle(step)[0]
            send([one, TouchPoint(id: 2, x: one.x + 0.1, y: one.y, size: 0.8, phase: .touching)], at: clock)
        }
        lift()
        XCTAssertEqual(recorded.value.count, 0)
    }
}
