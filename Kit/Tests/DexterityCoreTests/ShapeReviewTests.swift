import XCTest
@testable import DexterityCore

/// The review of the first drawn-shape step (#61): a drag is never a drawing, the clock of a drawing, the best of every
/// known shape, ways a file may hold that no rule can use, numbers that are none, and what the visualizer shows.
final class ShapeReviewTests: XCTestCase {
    private let settings = GestureSettings()
    private let device = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private let keysWay = ShapeWay(fingers: 1, keys: [.ctrl, .opt])
    private let everyShape = Set(ReadyMadeShape.allCases.map(\.rawValue))

    private func calm(_ shape: ReadyMadeShape, seed: Int, speed: Double = 200) -> DrawnShape {
        var rng = SeededRandom(seed: UInt64(seed) &* 7919 &+ 13)
        var drawn = DrawnShape(shape: shape)
        drawn.size = rng.between(40, 80)
        drawn.tilt = rng.between(-15, 15)
        drawn.reversed = rng.unit() < 0.5
        drawn.start = rng.unit()
        drawn.speed = speed
        drawn.wobble = 0.012
        drawn.jitter = 0.003
        drawn.seed = UInt64(seed)
        return drawn
    }

    private func recognizer(_ way: ShapeWay, armed: Set<String>? = nil, settings custom: GestureSettings? = nil) -> ShapeRecognizer {
        ShapeRecognizer(way: way, shapes: armed ?? everyShape, device: device, settings: custom ?? settings)
    }

    /// Feeds frames to a recognizer as the arbiter does: begin on the first, update on each, end on the lift.
    private func run(_ recognizer: ShapeRecognizer, _ frames: [TouchFrame]) {
        guard let first = frames.first else { return }
        recognizer.begin(at: first)
        for frame in frames {
            if frame.touches.isEmpty { recognizer.end(at: frame.timestamp) } else { recognizer.update(with: frame) }
        }
    }

    private func fires(_ recognizer: ShapeRecognizer) -> Bool {
        if case .recognized = recognizer.state { return true }
        return false
    }

    // MARK: - 1. A drag is never a drawing

    func testAPressedButtonAnywhereInTheTouchIsNoDrawing() {
        let frames = calm(.circle, seed: 1).frames(device: device, keys: [.ctrl, .opt])
        let clean = recognizer(keysWay)
        run(clean, frames)
        XCTAssertTrue(fires(clean), "the same drawing with the button up fires")

        var midway = frames
        midway[frames.count / 2].pressed = true
        let dragged = recognizer(keysWay)
        run(dragged, midway)
        XCTAssertFalse(fires(dragged))
        XCTAssertEqual(dragged.miss, .shapeClicked)

        var before = frames
        before[0].pressed = true
        let held = recognizer(keysWay)
        run(held, before)
        XCTAssertFalse(fires(held), "a button that went down before the touch began")
        XCTAssertEqual(held.miss, .shapeClicked)
    }

    func testAFrameThatDoesNotSayIfTheButtonIsDownIsNoDrawing() {
        var frames = calm(.circle, seed: 2).frames(device: device, keys: [.ctrl, .opt])
        for i in frames.indices { frames[i].pressed = nil }
        let unknown = recognizer(keysWay)
        run(unknown, frames)
        XCTAssertFalse(fires(unknown))
        XCTAssertEqual(unknown.miss, .shapeButtonUnknown)
        let five = ShapeWay(fingers: 5)
        let fingers = recognizer(five)
        var more = calm(.circle, seed: 2).frames(device: device, fingers: 5)
        for i in more.indices { more[i].pressed = nil }
        run(fingers, more)
        XCTAssertFalse(fires(fingers))
    }

    func testADragThroughTheArbiterFiresNothing() {
        let sessions = TouchSessions(settings: settings)
        sessions.setDevices([device])
        sessions.configure(activeTriggers: [.shape("circle", way: keysWay)], settings: settings)
        var frames = calm(.circle, seed: 3).frames(device: device, keys: [.ctrl, .opt])
        for i in frames.indices where !frames[i].touches.isEmpty { frames[i].pressed = true }
        var fired: [Trigger] = []
        for frame in frames { fired += sessions.process(frame) }
        XCTAssertEqual(fired, [])
    }

    // MARK: - 3. The clock

    /// A drawing with `still` seconds of keys held and a resting finger before it moves, and `rest` seconds after.
    private func timed(_ drawn: DrawnShape, still: Double, rest: Double) -> [TouchFrame] {
        let moving = drawn.frames(device: device, keys: [.ctrl, .opt], startTime: still)
        guard let first = moving.first, let last = moving.dropLast().last else { return moving }
        var frames: [TouchFrame] = []
        var t = 0.0
        while t < still {
            frames.append(TouchFrame(timestamp: t, touches: first.touches, device: device.id, pressed: false, keys: [.ctrl, .opt]))
            t += 0.01
        }
        frames += moving.dropLast()
        t = last.timestamp + 0.01
        while t < last.timestamp + rest {
            frames.append(TouchFrame(timestamp: t, touches: last.touches, device: device.id, pressed: false, keys: [.ctrl, .opt]))
            t += 0.01
        }
        let end = (frames.last?.timestamp ?? 0) + 0.01
        frames.append(TouchFrame(timestamp: end, touches: [], device: device.id, pressed: false, keys: []))
        return frames
    }

    func testTheClockRunsFromTheFirstMovementNotFromTheKeys() {
        let drawn = calm(.circle, seed: 4, speed: 200)
        let thinking = recognizer(keysWay)
        run(thinking, timed(drawn, still: 6, rest: 0))
        XCTAssertTrue(fires(thinking), "six seconds of holding the keys and thinking do not count")
    }

    func testTheClockRunsToTheEndOfTheDrawingNotToTheLastPoint() {
        let drawn = calm(.circle, seed: 4, speed: 200)
        let lingering = recognizer(keysWay)
        run(lingering, timed(drawn, still: 0, rest: 5))
        XCTAssertFalse(fires(lingering), "a finger resting five seconds at the end is still the drawing")
        if case .shapeTooSlow? = lingering.miss {} else { XCTFail("\(String(describing: lingering.miss))") }
    }

    func testThePathCountsTimeFromTheLastFrameAtTheFirstPoint() {
        var path = ShapePath(capacity: 100, minStep: 1)
        path.add(x: 0, y: 0, at: 0)
        path.add(x: 0.1, y: 0, at: 1)
        path.add(x: 0.2, y: 0, at: 2)
        XCTAssertEqual(path.duration(until: 5), 0, "it has not moved")
        path.add(x: 10, y: 0, at: 3)
        XCTAssertEqual(path.duration(until: 5), 3, accuracy: 1e-9, "from the last frame it was still, to the end given")
    }

    // MARK: - 4. The best of every known shape

    func testASloppySquareNeverRunsACircleRule() {
        var notArmed = 0
        for seed in 1...20 {
            let only = recognizer(keysWay, armed: ["circle"])
            run(only, calm(.square, seed: seed).frames(device: device, keys: [.ctrl, .opt]))
            XCTAssertFalse(fires(only), "a square, seed \(seed)")
            if case .shapeNotArmed("square", _)? = only.miss { notArmed += 1 }
        }
        XCTAssertGreaterThan(notArmed, 10, "the visualizer says what it looked like")
        // The same drawings with a square rule armed too: the square runs, the circle does not.
        for seed in 1...5 {
            let both = recognizer(keysWay, armed: ["circle", "square"])
            run(both, calm(.square, seed: seed).frames(device: device, keys: [.ctrl, .opt]))
            XCTAssertEqual(both.state, .recognized(.shape("square", way: keysWay)))
        }
    }

    func testTheMarginIsOnlyToTheNextArmedShape() {
        // Circle and square are near each other; with only the circle armed a circle has no armed neighbour.
        for seed in 1...5 {
            let only = recognizer(keysWay, armed: ["circle"])
            run(only, calm(.circle, seed: seed).frames(device: device, keys: [.ctrl, .opt]))
            XCTAssertTrue(fires(only), "seed \(seed)")
        }
    }

    // MARK: - 5. Ways a file may hold

    func testAWayNoRuleCanUseIsNotDescribedAsWorking() {
        let broken: [Trigger] = [
            .trackpadShape(shape: "circle", fingers: 1, modifiers: nil), .trackpadShape(shape: "circle", fingers: 2, modifiers: nil),
            .trackpadShape(shape: "circle", fingers: 4, modifiers: ModifierKeys([.ctrl])), .trackpadShape(shape: "circle", fingers: 6, modifiers: nil),
        ]
        for trigger in broken {
            XCTAssertEqual(trigger.title, "Drawing: Circle", "\(trigger)")
            XCTAssertFalse(trigger.hasUsableWay)
        }
        XCTAssertNotEqual(Trigger.shape("circle", way: keysWay).title, "Drawing: Circle")
    }

    // MARK: - 6. Numbers that are none

    func testAPathIgnoresWhatIsNoNumberAndAnEmptyBuffer() {
        var path = ShapePath(capacity: 10, minStep: 0.1)
        path.add(x: .nan, y: 0, at: 0)
        path.add(x: 0, y: .infinity, at: 0)
        path.add(x: 0, y: 0, at: .nan)
        XCTAssertTrue(path.isEmpty)
        path.add(x: 0, y: 0, at: 0)
        path.add(x: 5, y: .nan, at: 1)
        XCTAssertEqual(path.count, 1)
        XCTAssertTrue(path.length.isFinite)
        var none = ShapePath(capacity: 0, minStep: 0.1)
        none.add(x: 1, y: 1, at: 0)
        XCTAssertTrue(none.isEmpty, "a buffer of no room takes not even a first point")
    }

    func testAScoreIsNeverMadeOfNothing() throws {
        let template = try XCTUnwrap(ShapeLibrary.readyMade.template(for: "circle"))
        let nan = [Double](repeating: .nan, count: 128)
        XCTAssertEqual(ShapeMatcher.score(of: nan, against: template, settings: ShapeSettings()), 0)
        let good = try XCTUnwrap(template.variants.first)
        XCTAssertEqual(ShapeMatcher.score(of: good, against: template, settings: ShapeSettings(zeroDistance: 0)), 0)
        XCTAssertEqual(ShapeMatcher.score(of: good, against: template, settings: ShapeSettings(zeroDistance: -1)), 0)
        XCTAssertEqual(ShapeMatcher.score(of: good, against: template, settings: ShapeSettings()), 1, accuracy: 0.001)
    }

    // MARK: - 7. The visualizer's drawing

    func testTheReadoutPrefersTheRecognizedDrawingToAShortOneOfAnotherWay() {
        let control = ShapeWay(fingers: 1, keys: [.ctrl])
        let both = keysWay
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.shape("circle", way: control), .shape("circle", way: both)], settings: settings)
        _ = diagnostics.setDevices([device])
        var frames = calm(.circle, seed: 5).frames(device: device, keys: [.ctrl, .opt])
        // Control comes down a frame before Option: the Control-only way draws one point.
        frames[0].keys = [.ctrl]
        var last: TouchVisualizerUpdate?
        for frame in frames { last = diagnostics.observe(frame, real: .none) }
        let readout = last?.shape
        XCTAssertGreaterThan(readout?.points.count ?? 0, 10)
        if case .matched(let best, _)? = readout?.outcome { XCTAssertEqual(best.id, "circle") } else { XCTFail("\(String(describing: readout?.outcome))") }
    }

    // MARK: - 8. The point cap

    func testADrawingThatHitsThePointCapSaysSo() {
        var custom = GestureSettings()
        custom.shapes.maxPoints = 40
        let slow = recognizer(keysWay, settings: custom)
        run(slow, calm(.circle, seed: 6).frames(device: device, keys: [.ctrl, .opt]))
        XCTAssertEqual(slow.miss, .shapeTooManyPoints(limit: 40))
        XCTAssertEqual(GestureMiss.shapeTooManyPoints(limit: 40).message, "The drawing had more points than a shape may have.")
    }

    // MARK: - 9. Small things

    func testTheTitleOfTheKindIsSingularForOneFinger() {
        XCTAssertEqual(GestureKind.shape(fingers: 1).title, "Drawn shape with 1 finger")
        XCTAssertEqual(GestureKind.shape(fingers: 4).title, "Drawn shape with 4 fingers")
    }

    func testNoTakenFirstWarningForAShapeThatDoesNotExist() {
        let swipe = Rule(name: "Swipe", trigger: .trackpadSwipe(fingers: 4, direction: .up), actions: [.hideFrontApp])
        var draft = RuleDraft(rule: Rule(name: "Heart", trigger: .shape("heart", way: ShapeWay(fingers: 4)), actions: [.hideFrontApp]))
        draft.id = UUID()
        let found = RuleWarnings.check(draft, against: [swipe])
        XCTAssertFalse(found.contains { if case .shapeTakenFirst = $0 { return true } else { return false } })
        XCTAssertTrue(found.contains(.shapeDoesNotExist(id: "heart")))
        // And the swipe is not warned about a shape rule that never runs.
        var other = RuleDraft(rule: swipe)
        other.id = UUID()
        let back = RuleWarnings.check(other, against: [Rule(name: "Heart", trigger: .shape("heart", way: ShapeWay(fingers: 4)), actions: [.hideFrontApp])])
        XCTAssertFalse(back.contains { if case .shapeTakenFirst = $0 { return true } else { return false } })
    }
}
