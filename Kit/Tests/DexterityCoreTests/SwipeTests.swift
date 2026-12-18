import XCTest
@testable import DexterityCore

/// Diagonal swipes and two-finger swipes in from an edge (#58, ADR-0041). There are no real recordings of
/// either yet: the frames here are made up, and the fixtures of real straight swipes and noise are replayed
/// with the new triggers armed.
final class DiagonalSwipeTests: XCTestCase {
    private let settings = GestureSettings()
    private static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private static let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)

    /// `count` fingers in a row around (x, y) that move by (dx, dy) in normalized units over 10 frames, then lift.
    private func swipe(_ count: Int, dx: Double, dy: Double, x: Double = 0.45, y: Double = 0.5) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        for step in 0...10 {
            let f = Double(step) / 10
            let touches = (0..<count).map { TouchPoint(id: $0, x: x + Double($0) * 0.04 - 0.06 + dx * f, y: y + dy * f) }
            frames.append(TouchFrame(timestamp: Double(step) * 0.015, touches: touches))
        }
        frames.append(TouchFrame(timestamp: 0.2, touches: []))
        return frames
    }

    /// A movement at `degrees` (0 right, 90 up), `length` millimetres on `device` (or normalized units of
    /// length / 100 without one), as a normalized (dx, dy).
    private func movement(degrees: Double, device: TouchDevice?, length: Double = 25) -> (dx: Double, dy: Double) {
        let radians = degrees * .pi / 180
        guard let device, let width = device.width, let height = device.height else {
            return (cos(radians) * length / 100, sin(radians) * length / 100)
        }
        return (cos(radians) * length / width, sin(radians) * length / height)
    }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil) -> GestureArbiter {
        let arbiter = GestureArbiter(settings: settings, device: device)
        arbiter.configure(activeTriggers: triggers, settings: settings)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        frames.flatMap { arbiter.process($0) }
    }

    /// The swipe recognizer's decision before #58, copied here as the oracle: the first frame with all
    /// fingers down is the start, the first frame with as many fingers whose centroid moved
    /// `swipeMinDistance` decides, by the larger of the normalized x and y movement.
    private func before58(_ frames: [TouchFrame], fingers: Int) -> SwipeDirection? {
        var start: (x: Double, y: Double)?
        var most = 0
        for frame in frames where !frame.touches.isEmpty {
            if frame.touches.count > most {
                most = frame.touches.count
                start = frame.centroid
            }
            guard most == fingers, frame.touches.count == fingers, let start else { continue }
            let dx = frame.centroid.x - start.x, dy = frame.centroid.y - start.y
            guard (dx * dx + dy * dy).squareRoot() >= settings.swipeMinDistance else { continue }
            if abs(dx) > abs(dy) { return dx > 0 ? .right : .left }
            return dy > 0 ? .up : .down
        }
        return nil
    }

    /// The hard requirement: with no diagonal armed for a finger count, every angle on a fine grid (and on
    /// both sides of each 45° line by a hair) is recognized exactly as before #58, on every kind of device,
    /// with every straight direction armed, with one at a time, and with diagonals armed for other counts.
    func testWithoutADiagonalEveryAngleIsAsBefore() {
        var angles = stride(from: 0.0, to: 360, by: 0.5).map { $0 }
        for corner in [45.0, 135, 225, 315] { angles += [corner - 1e-9, corner, corner + 1e-9] }
        for device in [nil, Self.magicTrackpad, Self.builtIn] {
            for fingers in 3...5 {
                let straight = Set(SwipeDirection.allCases.map { Trigger.trackpadSwipe(fingers: fingers, direction: $0) })
                let otherCount = fingers == 3 ? 4 : 3
                let elsewhere = Set(SwipeDirection.diagonals.map { Trigger.trackpadSwipe(fingers: otherCount, direction: $0) })
                for degrees in angles {
                    let move = movement(degrees: degrees, device: device)
                    let frames = swipe(fingers, dx: move.dx, dy: move.dy)
                    let expected = before58(frames, fingers: fingers).map { [Trigger.trackpadSwipe(fingers: fingers, direction: $0)] } ?? []
                    XCTAssertFalse(expected.isEmpty, "\(degrees)°: the test's movement is long enough")
                    XCTAssertEqual(run(arbiter(straight, device: device), frames), expected, "\(degrees)° \(fingers) fingers")
                    XCTAssertEqual(run(arbiter(straight.union(elsewhere), device: device), frames), expected,
                                   "\(degrees)°, diagonals armed for \(otherCount) fingers only")
                    for direction in SwipeDirection.allCases {
                        let one = Trigger.trackpadSwipe(fingers: fingers, direction: direction)
                        XCTAssertEqual(run(arbiter([one], device: device), frames), expected == [one] ? [one] : [],
                                       "\(degrees)°, only \(direction) armed")
                    }
                }
            }
        }
    }

    /// With a diagonal armed, the circle has eight sectors: straight within 18° of an axis, diagonal from 20°
    /// off every axis, nothing between. Angles in millimetres on a device that reports its size. A swipe
    /// fires at most one trigger.
    func testWithADiagonalTheCircleHasEightSectorsAndDeadBands() {
        let s = settings.swipes
        for device in [nil, Self.magicTrackpad, Self.builtIn] {
            let every = Set(SwipeDirection.everyDirection.map { Trigger.trackpadSwipe(fingers: 4, direction: $0) })
            for degrees in stride(from: 0.0, to: 360, by: 0.5) {
                // Degrees away from the nearest axis, 0…45.
                let fromAxis = degrees.truncatingRemainder(dividingBy: 90)
                let off = min(fromAxis, 90 - fromAxis)
                if abs(off - s.straightMaxAngle) < 0.01 || abs(off - s.diagonalMinAngle) < 0.01 { continue }
                let move = movement(degrees: degrees, device: device)
                let fired = run(arbiter(every, device: device), swipe(4, dx: move.dx, dy: move.dy))
                XCTAssertLessThanOrEqual(fired.count, 1)
                guard case .trackpadSwipe(_, let direction)? = fired.first else {
                    XCTAssertTrue(off > s.straightMaxAngle && off < s.diagonalMinAngle, "\(degrees)°: nothing only in a dead band")
                    continue
                }
                XCTAssertEqual(direction.isDiagonal, off >= s.diagonalMinAngle, "\(degrees)° is \(direction)")
                let expected = Self.direction(atDegrees: degrees, diagonal: direction.isDiagonal)
                XCTAssertEqual(direction, expected, "\(degrees)°")
            }
        }
    }

    private static func direction(atDegrees degrees: Double, diagonal: Bool) -> SwipeDirection {
        if diagonal {
            switch degrees {
            case ..<90: return .upRight
            case ..<180: return .upLeft
            case ..<270: return .downLeft
            default: return .downRight
            }
        }
        switch degrees {
        case ..<45, 315...: return .right
        case ..<135: return .up
        case ..<225: return .left
        default: return .down
        }
    }

    /// Both sides of each border, a tenth of a degree away.
    func testBothSidesOfEachSectorBorder() {
        let every = Set(SwipeDirection.everyDirection.map { Trigger.trackpadSwipe(fingers: 3, direction: $0) })
        func fired(_ degrees: Double) -> [Trigger] {
            let move = movement(degrees: degrees, device: Self.magicTrackpad)
            return run(arbiter(every, device: Self.magicTrackpad), swipe(3, dx: move.dx, dy: move.dy))
        }
        XCTAssertEqual(fired(17.9), [.trackpadSwipe(fingers: 3, direction: .right)])
        XCTAssertEqual(fired(18.1), [], "dead band")
        XCTAssertEqual(fired(19.9), [], "dead band")
        XCTAssertEqual(fired(20.1), [.trackpadSwipe(fingers: 3, direction: .upRight)])
        XCTAssertEqual(fired(69.9), [.trackpadSwipe(fingers: 3, direction: .upRight)])
        XCTAssertEqual(fired(70.1), [], "dead band")
        XCTAssertEqual(fired(71.9), [], "dead band")
        XCTAssertEqual(fired(72.1), [.trackpadSwipe(fingers: 3, direction: .up)])
        XCTAssertEqual(fired(225), [.trackpadSwipe(fingers: 3, direction: .downLeft)])
        XCTAssertEqual(fired(315), [.trackpadSwipe(fingers: 3, direction: .downRight)])
        XCTAssertEqual(fired(135), [.trackpadSwipe(fingers: 3, direction: .upLeft)])
    }

    func testTheSectorFunction() {
        let s = SwipeSettings()
        XCTAssertEqual(s.sector(dx: 1, dy: 0), .direction(.right))
        XCTAssertEqual(s.sector(dx: 0, dy: -1), .direction(.down))
        XCTAssertEqual(s.sector(dx: -1, dy: 1), .direction(.upLeft))
        XCTAssertEqual(s.sector(dx: 1, dy: -1), .direction(.downRight))
        let border = tan(18 * Double.pi / 180)
        XCTAssertEqual(s.sector(dx: 1, dy: border * 0.999), .direction(.right), "on the straight side")
        guard case .between(let off) = s.sector(dx: -1, dy: tan(19 * Double.pi / 180)) else { return XCTFail("not between") }
        XCTAssertEqual(off, 19, accuracy: 1e-9)
    }

    /// Angles of diagonals are in millimetres: a hand moving 22° off the horizontal on a wide trackpad is in
    /// the dead band there, though its normalized movement is 29° off and would be diagonal.
    func testDiagonalAnglesAreInMillimetresWhereTheDeviceSaysItsSize() {
        let every = Set(SwipeDirection.everyDirection.map { Trigger.trackpadSwipe(fingers: 3, direction: $0) })
        let move = movement(degrees: 19, device: Self.magicTrackpad)
        let frames = swipe(3, dx: move.dx, dy: move.dy)
        XCTAssertEqual(run(arbiter(every, device: Self.magicTrackpad), frames), [])
        XCTAssertEqual(run(arbiter(every), frames), [.trackpadSwipe(fingers: 3, direction: .upRight)], "no size: normalized")
    }

    func testOnlyArmedDirectionsFire() {
        let upRight = Trigger.trackpadSwipe(fingers: 4, direction: .upRight)
        XCTAssertEqual(run(arbiter([upRight]), swipe(4, dx: 0.15, dy: 0.15)), [upRight])
        XCTAssertEqual(run(arbiter([upRight]), swipe(4, dx: -0.15, dy: 0.15)), [], "another diagonal")
        XCTAssertEqual(run(arbiter([upRight]), swipe(4, dx: 0, dy: 0.2)), [], "straight up, not armed")
        XCTAssertEqual(run(arbiter([upRight]), swipe(3, dx: 0.15, dy: 0.15)), [], "another finger count")
        // Straight up and a diagonal armed: up is up, as long as it is within 18°.
        let up = Trigger.trackpadSwipe(fingers: 4, direction: .up)
        XCTAssertEqual(run(arbiter([upRight, up]), swipe(4, dx: 0.03, dy: 0.2)), [up])
    }

    func testDeadBandMissSaysWhy() {
        let recognizer = SwipeRecognizer(fingers: 3, directions: [.up, .upRight], settings: settings)
        let frames = swipe(3, dx: 0.2, dy: 0.2 * tan(19 * Double.pi / 180))
        recognizer.begin(at: frames[0])
        for frame in frames.dropFirst() where !frame.touches.isEmpty { recognizer.update(with: frame) }
        XCTAssertEqual(recognizer.state, .failed)
        guard case .swipeBetweenDirections(let off, let straight, let diagonal)? = recognizer.miss else {
            return XCTFail("\(String(describing: recognizer.miss))")
        }
        XCTAssertEqual(off, 19, accuracy: 0.01)
        XCTAssertEqual(straight, 18)
        XCTAssertEqual(diagonal, 20)
        XCTAssertEqual(recognizer.miss?.message,
                       "The swipe went 19° off straight: between a straight swipe (up to 18°) and a diagonal one (from 20°), so neither counts.")
    }

    /// #82: real diagonals aimed at a corner of the trackpad go 21° and 25° off straight at the moment of the
    /// decision. The shallow ones to the bottom right were in the dead band of the first guess (20°-25°).
    func testShallowRealDiagonalsAreDiagonals() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let downRight = Trigger.trackpadSwipe(fingers: 3, direction: .downRight)
        let straight = Set([SwipeDirection.up, .down, .left, .right].map { Trigger.trackpadSwipe(fingers: 3, direction: $0) })
        for name in ["swipe3-down-right-03", "swipe3-down-right-04"] {
            let recording = try TouchRecording.decode(String(contentsOf: dir.appendingPathComponent("\(name).dexterity-touches.jsonl"), encoding: .utf8))
            XCTAssertEqual(recording.replay(activeTriggers: [downRight], settings: settings), [downRight], name)
            XCTAssertEqual(recording.replay(activeTriggers: straight.union([downRight]), settings: settings), [downRight], name)
        }
    }

    /// A diagonal wins nothing against a pinch or a tap: they are decided as before.
    func testPinchAndTapStayWhatTheyWere() {
        let every = Set(SwipeDirection.everyDirection.map { Trigger.trackpadSwipe(fingers: 3, direction: $0) })
            .union([.trackpadTap(fingers: 3), .trackpadPinch(fingers: 3, direction: .outward)])
        let still = (0..<3).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.5) }
        XCTAssertEqual(run(arbiter(every), [TouchFrame(timestamp: 0, touches: still), TouchFrame(timestamp: 0.05, touches: still),
                                             TouchFrame(timestamp: 0.1, touches: [])]), [.trackpadTap(fingers: 3)])
        let narrow = (0..<3).map { TouchPoint(id: $0, x: 0.45 + Double($0) * 0.03, y: 0.5 + Double($0) * 0.03) }
        let wide = (0..<3).map { TouchPoint(id: $0, x: 0.39 + Double($0) * 0.09, y: 0.44 + Double($0) * 0.09) }
        XCTAssertEqual(run(arbiter(every), [TouchFrame(timestamp: 0, touches: narrow), TouchFrame(timestamp: 0.1, touches: wide),
                                             TouchFrame(timestamp: 0.2, touches: [])]), [.trackpadPinch(fingers: 3, direction: .outward)])
    }

    func testJSONOfDiagonalsAndOldFilesAreUnchanged() throws {
        let json = #"{"trackpadSwipe":{"fingers":3,"direction":"upLeft"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), .trackpadSwipe(fingers: 3, direction: .upLeft))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for direction in SwipeDirection.everyDirection {
            let trigger = Trigger.trackpadSwipe(fingers: 4, direction: direction)
            let data = try encoder.encode(trigger)
            XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: data), trigger)
        }
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadSwipe(fingers: 4, direction: .down)), as: UTF8.self),
                       #"{"trackpadSwipe":{"direction":"down","fingers":4}}"#, "a straight swipe is written as before")
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadSwipe":{"fingers":3,"direction":"sideways"}}"#.utf8)))
    }

    /// The canonical encoding v1 is pinned (ADR-0034): what existing rules encode to never changes; a
    /// diagonal and an edge swipe encode to values no older rule had.
    func testFingerprintsOfOldTriggersAreUnchanged() {
        let old = Rule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Minimize",
                       trigger: .trackpadSwipe(fingers: 4, direction: .down), actions: [.minimizeFrontWindow])
        let canonical = String(decoding: RuleFingerprint.canonicalEncoding(of: old), as: UTF8.self)
        XCTAssertTrue(canonical.contains("13:trackpadSwipe1:44:down"), canonical)
        var diagonal = old
        diagonal.trigger = .trackpadSwipe(fingers: 4, direction: .downLeft)
        var edge = old
        edge.trigger = .trackpadEdgeSwipe(edge: .right)
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: diagonal), as: UTF8.self).contains("13:trackpadSwipe1:48:downLeft"))
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: edge), as: UTF8.self).contains("17:trackpadEdgeSwipe5:right"))
        XCTAssertEqual(Set([old.fingerprint, diagonal.fingerprint, edge.fingerprint]).count, 3)
    }

    func testTitlesAreWholeTexts() {
        XCTAssertEqual(Trigger.trackpadSwipe(fingers: 3, direction: .upLeft).title, "3-finger swipe to the top left")
        XCTAssertEqual(Trigger.trackpadSwipe(fingers: 4, direction: .downRight).title, "4-finger swipe to the bottom right")
        XCTAssertEqual(Loc.$override.withValue("de") { Trigger.trackpadSwipe(fingers: 3, direction: .upRight).title },
                       "Streichen mit 3 Fingern zur Ecke oben rechts")
        XCTAssertEqual(Loc.$override.withValue("ru") { Trigger.trackpadSwipe(fingers: 3, direction: .downLeft).title },
                       "Смахивание к левому нижнему углу 3 пальцами")
    }

    // MARK: - Real recordings

    private func fixtures() throws -> [(name: String, recording: TouchRecording)] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(files.count, 100)
        return try files.map { ($0.lastPathComponent, try TouchRecording.decode(String(contentsOf: $0, encoding: .utf8))) }
    }

    /// Every real recording with diagonals and edge swipes armed on top of everything a 3–5 finger rule could
    /// use: exactly what it fires today. The real straight swipes are at most 15° off straight, inside the 18°.
    /// With only diagonals and edge swipes armed, nothing fires but the real diagonals and edge swipes (#82).
    func testFixturesFireTheSameWithDiagonalsAndEdgeSwipesArmed() throws {
        var added = Set<Trigger>()
        for fingers in 3...5 {
            for direction in SwipeDirection.diagonals { added.insert(.trackpadSwipe(fingers: fingers, direction: direction)) }
        }
        for edge in SwipeEdge.allCases { added.insert(.trackpadEdgeSwipe(edge: edge)) }
        let edges = Set(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) })
        for (name, recording) in try fixtures() {
            let expected = recording.header.expected.map { [$0] } ?? []
            // A real rotation moves its centre: with no rotation armed, 3 or 5 fingers turning are a swipe as well.
            let isRotation = expected.contains { if case .trackpadRotate = $0 { return true }; return false }
            let onlyAdded = expected.filter { added.contains($0) }
            let precision: TapZone.Precision = recording.header.expected?.tapZone?.precision ?? .none
            let broad = TouchRecordingTests.broadTriggers(zonePrecision: precision, own: recording.header.expected).union(edges)
            XCTAssertEqual(recording.replay(activeTriggers: broad.union(added), settings: settings), expected, "\(name), everything armed")
            if !isRotation {
                XCTAssertEqual(recording.replay(activeTriggers: added, settings: settings), onlyAdded, "\(name), only diagonals and edge swipes")
            }
            for device in [Self.magicTrackpad, Self.builtIn]
            where !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                var tagged = recording
                tagged.header.devices = [device]
                tagged.frames = tagged.frames.map { var f = $0; f.device = 1; return f }
                XCTAssertEqual(tagged.replay(activeTriggers: broad.union(added), settings: settings), expected,
                               "\(name) as a \(device.kind), everything armed")
            }
        }
    }
}

final class EdgeSwipeTests: XCTestCase {
    private let settings = GestureSettings()
    private static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private let all = Set(SwipeEdge.allCases.map { Trigger.trackpadEdgeSwipe(edge: $0) })

    /// Two fingers side by side landing at (x, y), the second `lag` seconds after the first, resting `rest`
    /// seconds, then moving by (dx, dy) over 10 frames, then lifting. Fingers are 0.04 apart across the
    /// movement for left and right edges, along it for top and bottom (`vertical`).
    private func two(x: Double, y: Double, dx: Double, dy: Double, lag: Double = 0.015, rest: Double = 0,
                     vertical: Bool = false, spreadTo: Double? = nil, live: Bool = false) -> [TouchFrame] {
        func points(_ f: Double, gap: Double) -> [TouchPoint] {
            let a = TouchPoint(id: 1, x: x + dx * f, y: y + dy * f, phase: live ? .touching : nil)
            let b = vertical ? TouchPoint(id: 2, x: x + dx * f, y: y + gap + dy * f, phase: live ? .touching : nil)
                             : TouchPoint(id: 2, x: x + gap + dx * f, y: y + dy * f, phase: live ? .touching : nil)
            return [a, b]
        }
        var frames = [TouchFrame(timestamp: 0, touches: [points(0, gap: 0.04)[0]], pressed: live ? false : nil)]
        var t = lag
        frames.append(TouchFrame(timestamp: t, touches: points(0, gap: 0.04), pressed: live ? false : nil))
        if rest > 0 {
            t += rest
            frames.append(TouchFrame(timestamp: t, touches: points(0, gap: 0.04), pressed: live ? false : nil))
        }
        for step in 1...10 {
            let f = Double(step) / 10
            let gap = spreadTo.map { 0.04 + ($0 - 0.04) * f } ?? 0.04
            t += 0.015
            frames.append(TouchFrame(timestamp: t, touches: points(f, gap: gap), pressed: live ? false : nil))
        }
        frames.append(TouchFrame(timestamp: t + 0.02, touches: []))
        return frames
    }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil) -> GestureArbiter {
        let arbiter = GestureArbiter(settings: settings, device: device)
        arbiter.configure(activeTriggers: triggers, settings: settings)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        frames.flatMap { arbiter.process($0) }
    }

    private func recognizer(_ edges: Set<SwipeEdge>, device: TouchDevice? = nil, _ frames: [TouchFrame]) -> EdgeSwipeRecognizer {
        let recognizer = EdgeSwipeRecognizer(edges: edges, device: device, settings: settings)
        recognizer.begin(at: frames[0])
        for frame in frames.dropFirst() {
            if frame.touches.isEmpty { recognizer.end(at: frame.timestamp) } else { recognizer.update(with: frame) }
        }
        return recognizer
    }

    func testFromEachEdgeInwards() {
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all), two(x: 0.97, y: 0.5, dx: -0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .right)])
        XCTAssertEqual(run(arbiter(all), two(x: 0.45, y: 0.97, dx: 0, dy: -0.2)), [.trackpadEdgeSwipe(edge: .top)])
        XCTAssertEqual(run(arbiter(all), two(x: 0.45, y: 0.03, dx: 0, dy: 0.2)), [.trackpadEdgeSwipe(edge: .bottom)])
    }

    /// The outer finger is enough: a hand swiping in from the right has its fingers side by side across the
    /// strip, and only the one nearer the edge lies in it.
    func testOneFingerInTheStripIsEnough() {
        XCTAssertEqual(run(arbiter(all), two(x: 0.93, y: 0.5, dx: -0.2, dy: 0, vertical: false).map { frame in
            var f = frame
            f.touches = f.touches.map { var t = $0; if t.id == 2 { t.x -= 0.1 }; return t }
            return f
        }), [.trackpadEdgeSwipe(edge: .right)])
    }

    func testOnlyArmedEdges() {
        XCTAssertEqual(run(arbiter([.trackpadEdgeSwipe(edge: .right)]), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [])
        XCTAssertTrue(arbiter([]).recognizers.isEmpty, "nothing waits for an edge swipe without a rule")
    }

    /// Where the fingers landed decides, never where they pass.
    func testLandingDecidesNotPassing() {
        // Landed in the middle, moved into the left strip and back out: no edge swipe.
        var frames = two(x: 0.3, y: 0.5, dx: -0.27, dy: 0, vertical: true)
        frames.removeLast()
        let last = frames.last!
        frames += (1...10).map { i in
            TouchFrame(timestamp: last.timestamp + Double(i) * 0.015,
                       touches: last.touches.map { var t = $0; t.x += Double(i) * 0.03; return t })
        }
        frames.append(TouchFrame(timestamp: 1, touches: []))
        XCTAssertEqual(run(arbiter(all), frames), [])
        // Landed just outside the strip (no size: 10% of the width) and moving in: no edge swipe either.
        XCTAssertEqual(run(arbiter(all), two(x: 0.11, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [])
        XCTAssertEqual(run(arbiter(all), two(x: 0.1, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .left)],
                       "exactly on the inner border counts as inside")
        let miss = recognizer([.left], two(x: 0.11, y: 0.5, dx: 0.2, dy: 0, vertical: true)).miss
        XCTAssertEqual(miss, .edgeSwipeOutsideStrip(distanceMM: nil, stripMM: nil))
    }

    /// The strips are the tap zones' (ADR-0039): 12 mm where the device reports its size.
    func testTheStripIsTheTapZonesStripInMillimetres() {
        let device = Self.magicTrackpad // 12 mm of 160: 0.075
        XCTAssertEqual(run(arbiter(all, device: device), two(x: 0.07, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all, device: device), two(x: 0.08, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [])
        let miss = recognizer([.left], device: device, two(x: 0.2, y: 0.5, dx: 0.2, dy: 0, vertical: true)).miss
        guard case .edgeSwipeOutsideStrip(let distance?, let strip?)? = miss else { return XCTFail("\(String(describing: miss))") }
        XCTAssertEqual(distance, 32, accuracy: 1e-9)
        XCTAssertEqual(strip, 12, accuracy: 1e-9)
        XCTAssertEqual(settings.taps.zones.border(for: device).x * 160, strip, accuracy: 1e-9)
    }

    func testFingersLandingApartAreNoFreshTouch() {
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, lag: 0.14, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, lag: 0.16, vertical: true)), [])
        XCTAssertEqual(recognizer([.left], two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, lag: 0.3, vertical: true)).miss,
                       .edgeSwipeLandedApart(limit: 0.15))
    }

    func testRestingFirstIsNoEdgeSwipe() {
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, rest: 0.3, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, rest: 0.6, vertical: true)), [])
        XCTAssertEqual(recognizer([.left], two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, rest: 0.6, vertical: true)).miss,
                       .edgeSwipeTooSlow(limit: 0.5))
    }

    func testInwardsWithinThirtyDegrees() {
        func at(_ degrees: Double) -> [TouchFrame] {
            let r = degrees * .pi / 180
            return two(x: 0.03, y: 0.4, dx: 0.2 * cos(r), dy: 0.2 * sin(r), vertical: true)
        }
        XCTAssertEqual(run(arbiter(all), at(29)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all), at(-29)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all), at(31)), [])
        XCTAssertEqual(run(arbiter(all), at(90)), [], "along the edge")
        guard case .edgeSwipeNotInward(let angle, let limit)? = recognizer([.left], at(31)).miss else { return XCTFail() }
        XCTAssertEqual(angle, 31, accuracy: 0.01)
        XCTAssertEqual(limit, 30)
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.5, dx: -0.02, dy: 0.2, vertical: true)), [], "along and a little out")
    }

    /// In a corner both strips hold the fingers: the direction picks the edge.
    func testInACornerTheDirectionPicksTheEdge() {
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.94, dx: 0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(all), two(x: 0.03, y: 0.97, dx: 0, dy: -0.2)), [.trackpadEdgeSwipe(edge: .top)])
        XCTAssertEqual(run(arbiter([.trackpadEdgeSwipe(edge: .top)]), two(x: 0.03, y: 0.94, dx: 0.2, dy: 0, vertical: true)), [],
                       "into the trackpad from the left, not from the top")
    }

    func testOneOrThreeFingersAreNoEdgeSwipe() {
        let one = (0...10).map { i in TouchFrame(timestamp: Double(i) * 0.015, touches: [TouchPoint(id: 1, x: 0.03 + Double(i) * 0.02, y: 0.5)]) }
            + [TouchFrame(timestamp: 0.2, touches: [])]
        XCTAssertEqual(run(arbiter(all), one), [])
        XCTAssertEqual(recognizer([.left], one).miss, .tooFewFingers(touched: 1))
        var three = two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true)
        three[1].touches.append(TouchPoint(id: 3, x: 0.03, y: 0.6))
        XCTAssertEqual(run(arbiter(all), three), [])
        XCTAssertEqual(recognizer([.left], three).miss, .tooManyFingers(touched: 3))
    }

    func testFingersSpreadingIsNoEdgeSwipe() {
        let frames = two(x: 0.03, y: 0.4, dx: 0.2, dy: 0, vertical: true, spreadTo: 0.2)
        XCTAssertEqual(run(arbiter(all), frames), [])
        XCTAssertEqual(recognizer([.left], frames).miss, .swipeSpreadChanged)
    }

    func testAClickMakesItNone() {
        let a = arbiter(all)
        let frames = two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true)
        var fired = a.process(frames[0]) + a.process(frames[1])
        a.noteClick()
        for frame in frames.dropFirst(2) { fired += a.process(frame) }
        XCTAssertEqual(fired, [])
        let r = EdgeSwipeRecognizer(edges: [.left], device: nil, settings: settings)
        r.begin(at: frames[0])
        r.clicked()
        XCTAssertEqual(r.miss, .edgeSwipeClicked)
    }

    func testInvertY() {
        var inverted = settings
        inverted.invertY = true
        let a = GestureArbiter(settings: inverted)
        a.configure(activeTriggers: all, settings: inverted)
        // The device's y grows downwards: y = 0.03 is the top.
        XCTAssertEqual(run(a, two(x: 0.45, y: 0.03, dx: 0, dy: 0.2)), [.trackpadEdgeSwipe(edge: .top)])
    }

    func testAMagicMouseNeverArmsThem() {
        let mouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 90)
        XCTAssertTrue(arbiter(all, device: mouse).recognizers.isEmpty)
        XCTAssertFalse(arbiter(all, device: Self.magicTrackpad).recognizers.isEmpty)
    }

    // MARK: - Against the other gestures (GestureArbiter rule 10)

    /// An ordinary two-finger swipe of the same fingers: the landing decides, and one fires, never both.
    func testAgainstASwipeOfTwoFingers() {
        let triggers: Set<Trigger> = [.trackpadEdgeSwipe(edge: .left), .trackpadSwipe(fingers: 2, direction: .right)]
        XCTAssertEqual(run(arbiter(triggers), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
        XCTAssertEqual(run(arbiter(triggers), two(x: 0.3, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [.trackpadSwipe(fingers: 2, direction: .right)])
        // Landed on the strip but too slow for an edge swipe: the ordinary swipe it still is.
        XCTAssertEqual(run(arbiter(triggers), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, rest: 0.6, vertical: true)),
                       [.trackpadSwipe(fingers: 2, direction: .right)])
        let a = arbiter(triggers)
        XCTAssertEqual(a.recognizers.map(\.id), ["edgeSwipe", "swipe.2"], "the edge swipe is asked first on a tie")
    }

    func testAgainstPinchesAndTwoFingerTaps() {
        let triggers = all.union([.trackpadPinch(fingers: 2, direction: .inward), .trackpadPinch(fingers: 2, direction: .outward),
                                  .trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2, zone: .leftEdge)])
        XCTAssertEqual(run(arbiter(triggers), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true, live: true)),
                       [.trackpadEdgeSwipe(edge: .left)])
        // A still two-finger tap on the strip stays a tap.
        let still = [TouchPoint(id: 1, x: 0.03, y: 0.5, phase: .touching), TouchPoint(id: 2, x: 0.03, y: 0.54, phase: .touching)]
        let tap = [TouchFrame(timestamp: 0, touches: still, pressed: false), TouchFrame(timestamp: 0.05, touches: still, pressed: false),
                   TouchFrame(timestamp: 0.1, touches: [])]
        let a = arbiter(all.union([.trackpadTap(fingers: 2)]))
        XCTAssertEqual(run(a, tap), [.trackpadTap(fingers: 2, zone: nil)])
        // A pinch that begins on the strip stays a pinch: its centre does not move a swipe's distance.
        let narrow = [TouchPoint(id: 1, x: 0.05, y: 0.45), TouchPoint(id: 2, x: 0.05, y: 0.55)]
        let wide = [TouchPoint(id: 1, x: 0.05, y: 0.3), TouchPoint(id: 2, x: 0.05, y: 0.7)]
        XCTAssertEqual(run(arbiter(triggers), [TouchFrame(timestamp: 0, touches: narrow), TouchFrame(timestamp: 0.1, touches: wide),
                                                TouchFrame(timestamp: 0.2, touches: [])]),
                       [.trackpadPinch(fingers: 2, direction: .outward)])
    }

    /// One finger sliding along the edge is an edge slide (ADR-0036), two fingers swiping in an edge swipe.
    func testAgainstEdgeSlides() {
        let triggers = all.union(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) })
        let slide = (0...20).map { i in TouchFrame(timestamp: Double(i) * 0.01, touches: [TouchPoint(id: 1, x: 0.02, y: 0.2 + Double(i) * 0.01)]) }
        let a = arbiter(triggers)
        let events = slide.flatMap { a.processEvents($0) } + a.processEvents(TouchFrame(timestamp: 0.3, touches: []))
        XCTAssertEqual(events.first, .began(.trackpadEdgeSlide(edge: .left)))
        XCTAssertFalse(events.contains { $0.firedTrigger == .trackpadEdgeSwipe(edge: .left) })
        XCTAssertEqual(run(arbiter(triggers), two(x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true)), [.trackpadEdgeSwipe(edge: .left)])
    }

    func testJSONFormat() throws {
        let json = #"{"trackpadEdgeSwipe":{"edge":"right"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), .trackpadEdgeSwipe(edge: .right))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadEdgeSwipe(edge: .top)), as: UTF8.self),
                       #"{"trackpadEdgeSwipe":{"edge":"top"}}"#)
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadEdgeSwipe":{"edge":"middle"}}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(TrackpadEdge.self, from: Data(#""top""#.utf8)),
                             "an edge slide along the top stays unreadable")
        let rule = Rule(name: "Notifications", trigger: .trackpadEdgeSwipe(edge: .left), actions: [.minimizeFrontWindow])
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule)), rule)
        XCTAssertEqual(rule.trigger.sourceModuleID, "trackpad")
        XCTAssertTrue(rule.isWellFormed)
        XCTAssertFalse(rule.trigger.isContinuous)
    }

    func testTitlesAndKind() {
        XCTAssertEqual(Trigger.trackpadEdgeSwipe(edge: .right).title, "Two-finger swipe in from the right edge")
        XCTAssertEqual(Loc.$override.withValue("uk") { Trigger.trackpadEdgeSwipe(edge: .top).title },
                       "Проведення двома пальцями від верхнього краю")
        XCTAssertEqual(GestureKind(.trackpadEdgeSwipe(edge: .left)), .edgeSwipe)
        XCTAssertEqual(GestureKind.edgeSwipe.fingers, 2)
        XCTAssertEqual(GestureKind.edgeSwipe.title, "Two-finger swipe in from an edge")
    }
}

/// The touch visualizer (#54) on the new swipes: its check arms diagonals like every recordable trigger, edge
/// swipes only as the rules have them, and it says why nothing fired in the recognizers' own words.
final class SwipeDiagnosticsTests: XCTestCase {
    private let settings = GestureSettings()

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for frame in frames { last = diagnostics.observe(frame, real: .none) }
        return last
    }

    private func move(_ count: Int, x: Double, y: Double, dx: Double, dy: Double, vertical: Bool = false) -> [TouchFrame] {
        (0...10).map { i in
            let f = Double(i) / 10
            return TouchFrame(timestamp: Double(i) * 0.015, touches: (0..<count).map {
                TouchPoint(id: $0, x: x + (vertical ? 0 : Double($0) * 0.04) + dx * f, y: y + (vertical ? Double($0) * 0.04 : 0) + dy * f)
            })
        } + [TouchFrame(timestamp: 0.2, touches: [])]
    }

    func testTheCheckArmsDiagonalsOnlyWhereARuleDoesAndOnlyTheRulesEdgeSwipes() {
        let checked = TouchDiagnostics.checkedTriggers
        // A diagonal armed for a finger count changes how its straight swipes are told apart (eight sectors):
        // the check must split the circle exactly as the real session does, per finger count.
        XCTAssertFalse(checked.contains { if case .trackpadSwipe(_, let d) = $0 { return d.isDiagonal }; return false },
                       "no diagonal rule: four sectors, as the real session")
        let with3 = TouchDiagnostics.checkedTriggers(for: [.trackpadSwipe(fingers: 3, direction: .upLeft)])
        XCTAssertEqual(Set(with3.compactMap { trigger -> SwipeDirection? in
            if case .trackpadSwipe(3, let direction) = trigger { return direction }
            return nil
        }), Set(SwipeDirection.everyDirection), "every direction for the count that has a diagonal rule")
        XCTAssertFalse(with3.contains { if case .trackpadSwipe(4, let d) = $0 { return d.isDiagonal }; return false },
                       "and none for the other counts")
        XCTAssertFalse(checked.contains { $0.isEdgeSwipe }, "a two-finger scroll from an edge is no news without a rule")
        XCTAssertEqual(TouchDiagnostics.checkedTriggers(for: [.trackpadEdgeSwipe(edge: .right)]).filter(\.isEdgeSwipe),
                       [.trackpadEdgeSwipe(edge: .right)])
    }

    /// Without a diagonal rule the real session knows four sectors: a swipe 22.5° off straight is that straight
    /// swipe there, so the check may not call it "between" or a diagonal.
    func testWithoutADiagonalRuleTheCheckSeesAStraightSwipeAsTheRealSessionDoes() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadSwipe(fingers: 3, direction: .right)], settings: settings)
        let between = run(diagnostics, move(3, x: 0.4, y: 0.3, dx: 0.2, dy: 0.2 * tan(19 * Double.pi / 180)))
        XCTAssertEqual(between?.latest?.verdict, .unarmed(.trackpadSwipe(fingers: 3, direction: .right), nil))
        let steep = run(diagnostics, move(3, x: 0.4, y: 0.3, dx: 0.2, dy: 0.2 * tan(35 * Double.pi / 180)))
        XCTAssertEqual(steep?.latest?.verdict, .unarmed(.trackpadSwipe(fingers: 3, direction: .right), nil))
    }

    func testADeadBandSwipeSaysItWentBetween() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadSwipe(fingers: 3, direction: .upRight)], settings: settings)
        let off = tan(19 * Double.pi / 180)
        let update = run(diagnostics, move(3, x: 0.4, y: 0.3, dx: 0.2, dy: 0.2 * off))
        guard case .nothing(3, let misses)? = update?.latest?.verdict else { return XCTFail("\(String(describing: update?.latest))") }
        XCTAssertEqual(misses.first?.kind, .swipe(fingers: 3))
        guard case .swipeBetweenDirections? = misses.first?.miss else { return XCTFail("\(misses)") }
    }

    func testAnEdgeSwipeWithoutARuleThatRanAndOneFromAnotherEdge() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadEdgeSwipe(edge: .left)], settings: settings)
        // The real session fired nothing (the rule is off, say): the check names the gesture.
        let found = run(diagnostics, move(2, x: 0.03, y: 0.5, dx: 0.2, dy: 0, vertical: true))
        XCTAssertEqual(found?.latest?.verdict, .unarmed(.trackpadEdgeSwipe(edge: .left), nil))
        // From the right edge, which no rule uses: no edge swipe, and the reason is the strip.
        let other = run(diagnostics, move(2, x: 0.97, y: 0.5, dx: -0.2, dy: 0, vertical: true))
        guard case .nothing(2, let misses)? = other?.latest?.verdict else { return XCTFail("\(String(describing: other?.latest))") }
        XCTAssertTrue(misses.contains(RecognizerMiss(kind: .edgeSwipe, miss: .edgeSwipeOutsideStrip(distanceMM: nil, stripMM: nil))), "\(misses)")
        XCTAssertTrue(other?.latest?.verdict.isPassing == true, "two fingers that did nothing: most likely scrolling")
    }

    func testMessages() {
        XCTAssertEqual(GestureMiss.edgeSwipeOutsideStrip(distanceMM: 31.6, stripMM: 12).message,
                       "The nearest finger landed 32 mm from an edge a rule uses; a swipe in from the edge starts within 12 mm of it.")
        XCTAssertEqual(GestureMiss.edgeSwipeNotInward(angle: 41, limit: 30).message,
                       "The fingers moved 41° away from straight in from the edge; a swipe in from the edge allows 30°.")
        XCTAssertEqual(Loc.$override.withValue("pl") { GestureMiss.edgeSwipeClicked.message },
                       "Gładzik został kliknięty, więc to nie było przesunięcie od krawędzi.")
        XCTAssertEqual(Loc.$override.withValue("es") { GestureMiss.edgeSwipeLandedApart(limit: 0.15).message },
                       "Los dedos se apoyaron con más de 0,15 s de diferencia; deslizar desde el borde empieza con los dos dedos a la vez.")
    }
}

/// The rule editor and macOS's own gestures (#58).
final class SwipeEditorTests: XCTestCase {
    func testTheListOffersDiagonalsAndEdgeSwipes() {
        let listed = TriggerCatalog.listedTrackpadTriggers
        for fingers in 3...5 {
            for direction in SwipeDirection.diagonals {
                XCTAssertTrue(listed.contains(.trackpadSwipe(fingers: fingers, direction: direction)))
            }
        }
        for edge in SwipeEdge.allCases { XCTAssertTrue(listed.contains(.trackpadEdgeSwipe(edge: edge))) }
        XCTAssertFalse(listed.contains(.trackpadSwipe(fingers: 2, direction: .upLeft)), "two fingers moving is a scroll")
        XCTAssertEqual(TriggerCatalog.group(of: .trackpadEdgeSwipe(edge: .top)), .swipe)
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadSwipe(fingers: 3, direction: .downLeft)), "arrow.down.left")
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadEdgeSwipe(edge: .right)), "arrow.left.circle")
        XCTAssertEqual(Set(TriggerCatalog.search("3 swipe diagonal").map(\.trigger)),
                       Set(SwipeDirection.diagonals.map { Trigger.trackpadSwipe(fingers: 3, direction: $0) }))
        XCTAssertEqual(TriggerCatalog.search("3 swipe top left").map(\.trigger), [.trackpadSwipe(fingers: 3, direction: .upLeft)])
        XCTAssertEqual(Set(TriggerCatalog.search("edge swipe").map(\.trigger)), Set(SwipeEdge.allCases.map { Trigger.trackpadEdgeSwipe(edge: $0) }))
        XCTAssertEqual(TriggerCatalog.search("notification").map(\.trigger).count, 4)
    }

    private func uses(builtIn: [String: PreferenceValue]? = nil, global: [String: PreferenceValue] = [:]) -> [SystemGestureUse] {
        SystemGestureMap.uses(TrackpadPreferences(builtIn: builtIn, global: global))
    }

    func testNotificationCenterAndPageSwipesMeetEdgeSwipes() {
        let defaults = uses()
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadEdgeSwipe(edge: .right), in: defaults), [.notificationCenter, .pageSwipe])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadEdgeSwipe(edge: .left), in: defaults), [.pageSwipe])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadEdgeSwipe(edge: .top), in: defaults), [])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadEdgeSwipe(edge: .bottom), in: defaults), [])
        let off = uses(builtIn: ["TrackpadTwoFingerFromRightEdgeSwipeGesture": .number(0)],
                       global: ["AppleEnableSwipeNavigateWithScrolls": .number(0)])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadEdgeSwipe(edge: .right), in: off), [])
        let unknown = uses(builtIn: ["TrackpadTwoFingerFromRightEdgeSwipeGesture": .number(7)],
                           global: ["AppleEnableSwipeNavigateWithScrolls": .other])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadEdgeSwipe(edge: .right), in: unknown), [], "unknown values never warn")
        XCTAssertTrue(SystemGestureMap.trackpadKeys.contains("TrackpadTwoFingerFromRightEdgeSwipeGesture"))
        XCTAssertTrue(SystemGestureMap.globalKeys.contains("AppleEnableSwipeNavigateWithScrolls"))
        XCTAssertEqual(SystemGesture.notificationCenter.settingsPane, .trackpad)
        XCTAssertEqual(RuleWarning.systemGesture(.notificationCenter).message,
                       "macOS uses this gesture for Notification Center. Both will happen: Notification Center opens, and this rule runs.")
    }

    /// macOS has no diagonals: it takes one as its vertical or its horizontal swipe, so a diagonal meets both.
    func testDiagonalsMeetTheGesturesOfBothStraightParts() {
        let defaults = uses() // Mission Control up, spaces left and right, with 3 and 4 fingers
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 3, direction: .upLeft), in: defaults),
                       [.missionControl, .switchSpaces])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 4, direction: .downRight), in: defaults),
                       [.switchSpaces], "App Exposé is off on a new Mac")
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 5, direction: .upLeft), in: defaults), [])
        let drag = uses(builtIn: ["TrackpadThreeFingerDrag": .number(1)])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 3, direction: .downLeft), in: drag), [.threeFingerDrag])
        XCTAssertFalse(defaults.contains { if case .trackpadSwipe(_, let d) = $0.trigger { return d.isDiagonal }; return false },
                       "the list of uses holds straight swipes only, as before")
    }
}
