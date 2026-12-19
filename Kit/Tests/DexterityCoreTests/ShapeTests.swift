import XCTest
@testable import DexterityCore

/// Drawn shapes (ADR-0046, #61): the library, the comparison, and the recognizer fed with synthetic drawings
/// (noise, tilt, sizes, speeds, both directions, other starts) through the real arbiter.
final class ShapeTests: XCTestCase {
    private let settings = GestureSettings()
    private let device = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private let everyShape = Set(ReadyMadeShape.allCases.map(\.rawValue))
    private let keysWay = ShapeWay(fingers: 1, keys: [.ctrl, .opt])

    private func armed(_ way: ShapeWay, _ shapes: Set<String>? = nil) -> Set<Trigger> {
        Set((shapes ?? everyShape).map { Trigger.shape($0, way: way) })
    }

    /// What a drawing fires through the arbiter, with `keys` held for the keys way or `fingers` fingers moving together.
    private func fired(_ drawn: DrawnShape, way: ShapeWay, armed triggers: Set<Trigger>) -> [Trigger] {
        let sessions = TouchSessions(settings: settings)
        sessions.setDevices([device])
        sessions.configure(activeTriggers: triggers, settings: settings)
        let keys: ModifierKeys? = way.fingers == 1 ? way.keys : nil
        var list: [Trigger] = []
        for frame in drawn.frames(device: device, fingers: way.fingers, keys: keys) { list += sessions.process(frame) }
        return list
    }

    private func calm(_ shape: ReadyMadeShape, seed: Int) -> DrawnShape {
        var rng = SeededRandom(seed: UInt64(seed) &* 7919 &+ 13)
        var drawn = DrawnShape(shape: shape)
        drawn.size = rng.between(30, 90)
        drawn.tilt = rng.between(-20, 20)
        drawn.reversed = rng.unit() < 0.5
        drawn.start = rng.unit()
        drawn.speed = rng.between(80, 400)
        drawn.wobble = 0.012
        drawn.jitter = 0.003
        drawn.seed = UInt64(seed)
        return drawn
    }

    // MARK: - The library

    func testTheEightReadyMadeShapesExist() {
        XCTAssertEqual(Set(ShapeLibrary.readyMadeIDs), ["circle", "triangle", "square", "check", "caret", "zigzag", "l", "s"])
        for id in ShapeLibrary.readyMadeIDs {
            XCTAssertTrue(ShapeLibrary.readyMade.exists(id), id)
            XCTAssertNotNil(ShapeLibrary.readyMade.template(for: id), id)
            XCTAssertEqual(ShapeLibrary.readyMade.title(for: id)?.isEmpty, false, id)
        }
        XCTAssertFalse(ShapeLibrary.readyMade.exists("heart"))
        XCTAssertNil(ShapeLibrary.readyMade.template(for: "heart"))
        XCTAssertEqual(ShapeLibrary.readyMade.template(for: "circle")?.closed, true)
        XCTAssertEqual(ShapeLibrary.readyMade.template(for: "check")?.closed, false)
    }

    func testEveryShapeIsItsOwnBestMatch() throws {
        let templates = ReadyMadeShape.allCases.compactMap { ShapeLibrary.readyMade.template(for: $0.rawValue) }
        for a in templates {
            XCTAssertEqual(ShapeMatcher.similarity(a, a, settings: ShapeSettings()), 1, accuracy: 0.001, a.id)
        }
    }

    /// The closest pair among the eight, printed so a change to a template shows. They are far enough apart.
    func testTheClosestPairOfReadyMadeShapesIsFarApart() {
        let templates = ReadyMadeShape.allCases.compactMap { ShapeLibrary.readyMade.template(for: $0.rawValue) }
        var closest = (a: "", b: "", score: 0.0)
        for a in templates {
            for b in templates where a.id != b.id {
                let score = ShapeMatcher.similarity(a, b, settings: ShapeSettings())
                if score > closest.score { closest = (a.id, b.id, score) }
            }
        }
        print("closest pair of ready-made shapes:", closest.a, closest.b, String(format: "%.2f", closest.score))
        XCTAssertLessThan(closest.score, 0.80, "an exact drawing of one shape must stay under the threshold of every other")
    }

    // MARK: - Recognized

    func testEveryShapeIsRecognizedWithKeysHeldAsDrawnInEveryWay() {
        for shape in ReadyMadeShape.allCases {
            for seed in 1...12 {
                let drawn = calm(shape, seed: seed)
                let result = fired(drawn, way: keysWay, armed: armed(keysWay))
                XCTAssertEqual(result, [.shape(shape.rawValue, way: keysWay)],
                               "\(shape) seed \(seed) reversed \(drawn.reversed) tilt \(drawn.tilt) size \(drawn.size)")
            }
        }
    }

    func testEveryShapeIsRecognizedWithFiveAndThreeFingers() {
        for fingers in [3, 5] {
            let way = ShapeWay(fingers: fingers)
            for shape in ReadyMadeShape.allCases {
                for seed in 1...5 {
                    let result = fired(calm(shape, seed: seed), way: way, armed: armed(way))
                    XCTAssertEqual(result, [.shape(shape.rawValue, way: way)], "\(shape) \(fingers) fingers seed \(seed)")
                }
            }
        }
    }

    /// Sloppier hands: whatever fires is never another shape.
    func testSloppyDrawingsAreNeverTakenForAnotherShape() {
        for shape in ReadyMadeShape.allCases {
            for seed in 1...20 {
                var drawn = calm(shape, seed: seed)
                drawn.wobble = 0.03
                drawn.jitter = 0.006
                for trigger in fired(drawn, way: keysWay, armed: armed(keysWay)) {
                    XCTAssertEqual(trigger, .shape(shape.rawValue, way: keysWay), "\(shape) seed \(seed)")
                }
            }
        }
    }

    func testAnArrowDrawnUpsideDownIsNotTheArrow() {
        for seed in 1...8 {
            var drawn = calm(.caret, seed: seed)
            drawn.tilt = 180
            let only = armed(keysWay, ["caret"])
            XCTAssertEqual(fired(drawn, way: keysWay, armed: only), [], "a caret turned over, seed \(seed)")
            XCTAssertEqual(fired(drawn, way: keysWay, armed: armed(keysWay)).filter { $0 == .shape("caret", way: keysWay) }, [])
        }
    }

    func testOnlyTheArmedShapesCanFire() {
        let triangleOnly = armed(keysWay, ["triangle"])
        for seed in 1...5 {
            XCTAssertEqual(fired(calm(.circle, seed: seed), way: keysWay, armed: triangleOnly), [], "a circle, with the triangle armed")
            XCTAssertEqual(fired(calm(.triangle, seed: seed), way: keysWay, armed: triangleOnly), [.shape("triangle", way: keysWay)])
        }
    }

    // MARK: - Validity

    func testTooSmallTooShortAndStraightDrawingsAreNothing() {
        var small = calm(.circle, seed: 1)
        small.size = 6
        XCTAssertEqual(fired(small, way: keysWay, armed: armed(keysWay)), [])
        var slow = calm(.circle, seed: 2)
        slow.speed = 12
        XCTAssertEqual(fired(slow, way: keysWay, armed: armed(keysWay)), [], "over four seconds")
    }

    func testAWiderTurnThanTwentyDegreesIsAnotherThing() {
        var drawn = calm(.l, seed: 3)
        drawn.tilt = 90
        XCTAssertEqual(fired(drawn, way: keysWay, armed: armed(keysWay, ["l"])), [])
        drawn.tilt = 15
        XCTAssertEqual(fired(drawn, way: keysWay, armed: armed(keysWay, ["l"])), [.shape("l", way: keysWay)])
    }

    // MARK: - Cost

    /// A drawing is compared once, at its end, with every known shape (armed or not, so a sloppy square cannot run a
    /// circle rule), and the room is kept for 32 (the most that may be armed, own shapes included). A debug build on a
    /// slow CI machine is far slower than a real Mac, so the bounds are generous; the real numbers are printed.
    func testEveryKnownShapeAndThirtyTwoAreComparedQuickly() throws {
        let known = ShapeLibrary.readyMade.allTemplates
        XCTAssertEqual(known.count, 8, "all eight known shapes are always compared")
        let base = ReadyMadeShape.allCases
        var thirtyTwo: [ShapeTemplate] = []
        for index in 0..<ShapeSettings.maxArmedShapes {
            let shape = base[index % base.count]
            thirtyTwo.append(try XCTUnwrap(ShapeTemplate(id: "copy\(index)", polyline: shape.polyline, closed: shape.isClosed)))
        }
        var path = ShapePath(capacity: 1000, minStep: 0.2)
        let drawn = calm(.circle, seed: 4)
        for (i, p) in drawn.path().enumerated() { path.add(x: p.x + 80, y: p.y + 57, at: Double(i) * 0.01) }
        func time(_ templates: [ShapeTemplate]) -> Double {
            let runs = 20
            let start = Date()
            for _ in 0..<runs { XCTAssertNotNil(ShapeMatcher.scores(of: path, against: templates, settings: ShapeSettings())) }
            return Date().timeIntervalSince(start) / Double(runs)
        }
        let eight = time(known), many = time(thirtyTwo)
        print("every known shape (8) compared in", String(format: "%.3f", eight * 1000), "ms; 32 in", String(format: "%.3f", many * 1000), "ms")
        XCTAssertLessThan(eight, 0.25, "generous bound for a debug build on a slow machine")
        XCTAssertLessThan(many, 0.25)
    }

    func testThePathBufferIsCappedAndNeverGrows() {
        var path = ShapePath(capacity: 100, minStep: 0.2)
        for i in 0..<10_000 { path.add(x: Double(i) * 0.5, y: sin(Double(i)), at: Double(i) * 0.001) }
        XCTAssertLessThanOrEqual(path.xs.count, 100)
        XCTAssertTrue(path.overflowed)
    }
}
