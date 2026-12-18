import XCTest
@testable import DexterityCore

/// Rotations with 2–5 fingers (#59, ADR-0042). There are no real recordings of rotations yet: the frames here
/// are made up, and the fixtures of real taps, swipes, scrolls and resting hands are replayed with every
/// rotation armed.
final class RotateTests: XCTestCase {
    private let settings = GestureSettings()
    static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    static let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
    static let magicMouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 70)
    /// Every device shape a rotation is measured on: two sizes, and none (normalized).
    static let devices: [TouchDevice?] = [nil, magicTrackpad, builtIn]

    /// What a hand does at a moment `f` of the gesture (0 at the landing, 1 at the end): degrees turned
    /// (counterclockwise positive), the fingers' distance from the centre as a factor, and how far the centre
    /// has moved, in millimetres (in hundredths of the trackpad without a device size).
    struct Pose {
        var degrees = 0.0
        var spread = 1.0
        var drift = (x: 0.0, y: 0.0)
    }

    /// `count` fingers evenly around a centre at (x, y), `radius` mm from it (hundredths without a size), all
    /// landing on the first frame, posed by `pose` over `steps` frames 15 ms apart, then lifting. With
    /// `invertY`, y is written as a device that counts it downwards would.
    static func hand(_ count: Int, device: TouchDevice?, radius: Double = 15, x: Double = 0.5, y: Double = 0.5,
                     start: Double = 10, steps: Int = 20, invertY: Bool = false, ids: [Int]? = nil,
                     _ pose: (Double) -> Pose) -> [TouchFrame] {
        let width = device?.width ?? 100, height = device?.height ?? 100
        var frames: [TouchFrame] = []
        for step in 0...steps {
            let f = Double(step) / Double(steps)
            let p = pose(f)
            let touches = (0..<count).map { i -> TouchPoint in
                let angle = (start + Double(i) * 360 / Double(count) + p.degrees) * .pi / 180
                let mx = x * width + p.drift.x + radius * p.spread * cos(angle)
                let my = y * height + p.drift.y + radius * p.spread * sin(angle)
                let ny = my / height
                return TouchPoint(id: ids?[i] ?? i + 1, x: mx / width, y: invertY ? 1 - ny : ny)
            }
            frames.append(TouchFrame(timestamp: Double(step) * 0.015, touches: touches))
        }
        frames.append(TouchFrame(timestamp: Double(steps) * 0.015 + 0.02, touches: []))
        return frames
    }

    /// Turns evenly by `degrees`.
    static func turning(_ count: Int, _ degrees: Double, device: TouchDevice?, radius: Double = 15,
                        invertY: Bool = false) -> [TouchFrame] {
        hand(count, device: device, radius: radius, invertY: invertY) { Pose(degrees: degrees * $0) }
    }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil, settings: GestureSettings? = nil) -> GestureArbiter {
        let s = settings ?? self.settings
        let arbiter = GestureArbiter(settings: s, device: device)
        arbiter.configure(activeTriggers: triggers, settings: s)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        frames.flatMap { arbiter.process($0) }
    }

    /// A recognizer fed the frames directly, for its turn and its miss.
    private func recognizer(_ fingers: Int, directions: Set<RotateDirection> = Set(RotateDirection.allCases),
                            device: TouchDevice? = nil, settings: GestureSettings? = nil, _ frames: [TouchFrame]) -> RotateRecognizer {
        let recognizer = RotateRecognizer(fingers: fingers, directions: directions, device: device, settings: settings ?? self.settings)
        recognizer.begin(at: frames[0])
        for frame in frames.dropFirst() {
            if frame.touches.isEmpty { recognizer.end(at: frame.timestamp) } else { recognizer.update(with: frame) }
        }
        return recognizer
    }

    private static func rotations(_ fingers: ClosedRange<Int> = 2...5) -> Set<Trigger> {
        Set(fingers.flatMap { n in RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: n, direction: $0) } })
    }

    /// Settings under which a rotation never fires, to read the measured turn.
    private var neverFires: GestureSettings {
        var s = settings
        s.rotate.minTurn = 10_000
        return s
    }

    // MARK: - The angle

    func testEachDirectionWithTwoToFiveFingersOnEveryDevice() {
        for device in Self.devices {
            for n in 2...5 {
                let all = Self.rotations(n...n)
                XCTAssertEqual(run(arbiter(all, device: device), Self.turning(n, 40, device: device)),
                               [.trackpadRotate(fingers: n, direction: .counterclockwise)], "\(n) fingers, \(String(describing: device?.kind))")
                XCTAssertEqual(run(arbiter(all, device: device), Self.turning(n, -40, device: device)),
                               [.trackpadRotate(fingers: n, direction: .clockwise)], "\(n) fingers, \(String(describing: device?.kind))")
                XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.turning(n, 40, device: device)),
                               [.trackpadRotate(fingers: n, direction: .counterclockwise)], "every count armed")
            }
        }
    }

    /// The direction follows the trackpad's y axis: 0 at the bottom, after `invertY`. A device that counts y
    /// downwards turns the other way unless `invertY` says so; it can never swap the directions silently.
    func testDirectionFollowsTheYAxisAndInvertY() {
        let ccw = Trigger.trackpadRotate(fingers: 3, direction: .counterclockwise)
        let cw = Trigger.trackpadRotate(fingers: 3, direction: .clockwise)
        let mirrored = Self.turning(3, 40, device: Self.magicTrackpad, invertY: true)
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.magicTrackpad), mirrored), [cw],
                       "y counted downwards, read as up: mirrored")
        var inverted = settings
        inverted.invertY = true
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.magicTrackpad, settings: inverted), mirrored), [ccw])
    }

    func testOnlyArmedDirectionsAndCountsFire() {
        let cw = Trigger.trackpadRotate(fingers: 2, direction: .clockwise)
        XCTAssertEqual(run(arbiter([cw]), Self.turning(2, -40, device: nil)), [cw])
        XCTAssertEqual(run(arbiter([cw]), Self.turning(2, 40, device: nil)), [], "the other way")
        XCTAssertEqual(recognizer(2, directions: [.clockwise], Self.turning(2, 40, device: nil)).miss, .otherDirection)
        XCTAssertEqual(run(arbiter([cw]), Self.turning(3, -40, device: nil)), [], "another finger count")
        XCTAssertTrue(arbiter([.trackpadPinch(fingers: 2, direction: .inward)]).recognizers.allSatisfy { !($0 is RotateRecognizer) },
                      "no rotate rule: no rotate recognizer")
    }

    /// Summed frame by frame, the turn goes on past ±180°: fingers that start pointing near 180° and a turn of
    /// 270° in all.
    func testTheTurnUnwrapsAcrossPlusMinus180Degrees() {
        for device in Self.devices {
            let frames = Self.hand(2, device: device, start: 170, steps: 60) { Pose(degrees: 270 * $0) }
            let r = recognizer(2, device: device, settings: neverFires, Array(frames.dropLast()))
            XCTAssertEqual(r.turn * 180 / .pi, 270, accuracy: 1e-6, "\(String(describing: device?.kind))")
            let back = Self.hand(3, device: device, start: 175, steps: 40) { Pose(degrees: -200 * $0) }
            XCTAssertEqual(recognizer(3, device: device, settings: neverFires, Array(back.dropLast())).turn * 180 / .pi,
                           -200, accuracy: 1e-6)
        }
    }

    /// Fingers are paired by id, not by their place in the frame.
    func testFingersInAnyOrder() {
        let frames = Self.turning(4, 30, device: Self.magicTrackpad)
        let shuffled = frames.enumerated().map { index, frame -> TouchFrame in
            var f = frame
            f.touches = index % 2 == 0 ? f.touches.reversed() : Array(f.touches.dropFirst(1) + f.touches.prefix(1))
            return f
        }
        let a = recognizer(4, device: Self.magicTrackpad, settings: neverFires, Array(frames.dropLast()))
        let b = recognizer(4, device: Self.magicTrackpad, settings: neverFires, Array(shuffled.dropLast()))
        XCTAssertEqual(a.turn, b.turn, accuracy: 1e-12)
        XCTAssertEqual(a.turn * 180 / .pi, 30, accuracy: 1e-9)
    }

    /// A finger at the centre counts nothing; one near it, jittering wildly, hardly counts (it weighs with the
    /// square of its distance).
    func testAFingerAtTheCentreDoesNotDominate() {
        let device = Self.magicTrackpad
        let base = Self.turning(2, 30, device: device, radius: 20)
        // A third finger exactly at the centre of the other two stays the centre of all three.
        let centred = base.map { frame -> TouchFrame in
            guard frame.touches.count == 2 else { return frame }
            var f = frame
            let c = frame.centroid
            f.touches.append(TouchPoint(id: 9, x: c.x, y: c.y))
            return f
        }
        XCTAssertEqual(recognizer(3, device: device, settings: neverFires, Array(centred.dropLast())).turn * 180 / .pi,
                       30, accuracy: 1e-6)
        // Two fingers 20 mm out turning 30°, two fingers 1 mm out spinning 170° back and forth on every frame.
        let jitter = Self.hand(4, device: device, radius: 20) { Pose(degrees: 30 * $0) }.enumerated().map { index, frame -> TouchFrame in
            guard frame.touches.count == 4 else { return frame }
            var f = frame
            let c = frame.centroid
            let spin = (index % 2 == 0 ? 170.0 : -170.0) * .pi / 180
            for k in [1, 3] {
                f.touches[k].x = c.x + cos(spin + Double(k)) * 1 / 160
                f.touches[k].y = c.y + sin(spin + Double(k)) * 1 / 115
            }
            return f
        }
        let turned = recognizer(4, device: device, settings: neverFires, Array(jitter.dropLast())).turn * 180 / .pi
        XCTAssertEqual(turned, 30, accuracy: 2, "the outer fingers decide")
    }

    /// Fingers all close to their centre turn nothing: their angle is mostly jitter.
    func testFingersTooCloseTogetherTurnNothing() {
        let tight = Self.turning(2, 90, device: Self.magicTrackpad, radius: 4.5)
        XCTAssertEqual(recognizer(2, device: Self.magicTrackpad, tight).turn, 0)
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.magicTrackpad), tight), [])
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.magicTrackpad), Self.turning(2, 90, device: Self.magicTrackpad, radius: 5.5)),
                       [.trackpadRotate(fingers: 2, direction: .counterclockwise)])
    }

    /// A circle on a wide trackpad is a circle in millimetres: the same hand turns the same on every device.
    func testTheTurnIsInMillimetres() {
        for device in [Self.magicTrackpad, Self.builtIn] {
            let r = recognizer(2, device: device, settings: neverFires, Array(Self.turning(2, 60, device: device).dropLast()))
            XCTAssertEqual(r.turn * 180 / .pi, 60, accuracy: 1e-6)
        }
    }

    // MARK: - Both sides of every threshold

    func testBothSidesOfTheTurn() {
        for device in Self.devices {
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.turning(3, 24.5, device: device)), [])
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.turning(3, 25.5, device: device)),
                           [.trackpadRotate(fingers: 3, direction: .counterclockwise)])
        }
        let miss = recognizer(3, Self.turning(3, 20, device: nil)).miss
        guard case .rotateTooSmall(let turned, let needed)? = miss else { return XCTFail("\(String(describing: miss))") }
        XCTAssertEqual(turned, 20, accuracy: 1e-6)
        XCTAssertEqual(needed, 25)
    }

    /// The turn must move the fingers around the centre at least 0.7 times as far as the centre moves, with two
    /// fingers 1.2 times (#82). 30° at 15 mm is an arc of 7.85 mm: the centre may move 11.2 mm, with two 6.5 mm.
    func testBothSidesOfTurnAgainstTravel() {
        let device = Self.magicTrackpad
        func drifting(_ count: Int, _ mm: Double) -> [TouchFrame] {
            Self.hand(count, device: device) { Pose(degrees: 30 * $0, drift: (mm * $0, 0)) }
        }
        for count in 3...5 {
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), drifting(count, 10.9)), [.trackpadRotate(fingers: count, direction: .counterclockwise)])
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), drifting(count, 11.6)), [])
        }
        XCTAssertEqual(run(arbiter(Self.rotations(), device: device), drifting(2, 6.3)), [.trackpadRotate(fingers: 2, direction: .counterclockwise)])
        XCTAssertEqual(run(arbiter(Self.rotations(), device: device), drifting(2, 6.8)), [])
        let miss = recognizer(2, device: device, drifting(2, 11.6)).miss
        guard case .rotateCentreMoved(let turned, let moved?)? = miss else { return XCTFail("\(String(describing: miss))") }
        XCTAssertEqual(turned, 30, accuracy: 1e-6)
        XCTAssertEqual(moved, 11.6, accuracy: 1e-6)
    }

    /// Fingers too close to their centre turn nothing, and such a frame is no reference either: two fingers
    /// that jitter closer together and back, again and again, have not turned. (Measured from the jittery frame,
    /// each return would count as a turn the other way and add up to a rotation.)
    func testFramesTooCloseToTheCentreAreNoReferenceForTheNextTurn() {
        let device = Self.magicTrackpad
        let frames = Self.hand(2, device: device, radius: 5.1, steps: 20) { f in
            Int((f * 20).rounded()) % 2 == 1 ? Pose(degrees: 9, spread: 0.87) : Pose()
        }
        XCTAssertEqual(run(arbiter(Self.rotations(), device: device), frames), [], "back where they started: no rotation")
        XCTAssertEqual(recognizer(2, device: device, settings: neverFires, frames).turn, 0, accuracy: 1e-9)
        // Landing too close together and then opening a little: measured from the first frame that counts.
        let opening = Self.hand(2, device: device, radius: 4.6, steps: 20) { f in
            f == 0 ? Pose(degrees: -20) : Pose(spread: 1.15)
        }
        XCTAssertEqual(recognizer(2, device: device, settings: neverFires, opening).turn, 0, accuracy: 1e-9)
    }

    /// A touch usually ends with one finger lifting before the other: the reason is the same as when all lift
    /// at once. A turn that was enough, with a centre that moved too far, is "the centre moved", not "turned
    /// too little".
    func testOneFingerLiftingFirstGivesTheSameReasonAsAllLifting() {
        let device = Self.magicTrackpad
        var frames = Self.hand(2, device: device) { Pose(degrees: 30 * $0, drift: (11.6 * $0, 0)) }
        let last = frames[frames.count - 2]
        XCTAssertEqual(last.touches.count, 2, "the frame before the lift has both fingers")
        frames.insert(TouchFrame(timestamp: last.timestamp + 0.008, touches: [last.touches[0]]), at: frames.count - 1)
        let miss = recognizer(2, device: device, frames).miss
        guard case .rotateCentreMoved(let turned, let moved?)? = miss else { return XCTFail("\(String(describing: miss))") }
        XCTAssertEqual(turned, 30, accuracy: 1e-6)
        XCTAssertEqual(moved, 11.6, accuracy: 1e-6)
    }

    /// The centre moving a swipe's distance (normalized, as the swipe measures it) ends it, however much the
    /// fingers turned.
    func testTheCentreMovingASwipesDistanceEndsIt() {
        let frames = Self.hand(5, device: nil, radius: 30) { Pose(degrees: 10 * $0, drift: (13 * $0, 0)) }
        let r = recognizer(5, frames)
        guard case .rotateCentreMoved(_, nil)? = r.miss else { return XCTFail("\(String(describing: r.miss))") }
        // Moved first, then turned far: 40° at 30 mm would be an arc of 21 mm, more than the 12 % the centre moved;
        // the touch is a swipe's by then, and stays none.
        let wide = Self.hand(5, device: nil, radius: 30) { f in
            f < 0.5 ? Pose(drift: (26 * f, 0)) : Pose(degrees: 80 * (f - 0.5), drift: (13, 0))
        }
        XCTAssertEqual(run(arbiter(Self.rotations(), device: nil), wide), [])
        // Turned first, while the centre had moved less than that: a rotation, as long as the turn dominates.
        let turnedFirst = Self.hand(5, device: nil, radius: 30) { Pose(degrees: 40 * $0, drift: (13 * $0, 0)) }
        XCTAssertEqual(run(arbiter(Self.rotations(), device: nil), turnedFirst), [.trackpadRotate(fingers: 5, direction: .counterclockwise)])
    }

    /// The spread may change by less than 35 % (#82). First the fingers spread, then they turn.
    func testBothSidesOfTheSpread() {
        func spreadThenTurn(_ factor: Double) -> [TouchFrame] {
            Self.hand(3, device: Self.builtIn) { f in
                f < 0.5 ? Pose(spread: 1 + (factor - 1) * f * 2) : Pose(degrees: 40 * (f - 0.5) * 2, spread: factor)
            }
        }
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.builtIn), spreadThenTurn(1.34)),
                       [.trackpadRotate(fingers: 3, direction: .counterclockwise)])
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.builtIn), spreadThenTurn(1.36)), [])
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.builtIn), spreadThenTurn(0.66)),
                       [.trackpadRotate(fingers: 3, direction: .counterclockwise)])
        XCTAssertEqual(run(arbiter(Self.rotations(), device: Self.builtIn), spreadThenTurn(0.64)), [])
        let miss = recognizer(3, device: Self.builtIn, spreadThenTurn(1.36)).miss
        guard case .rotateSpreadChanged(let change, let limit)? = miss else { return XCTFail("\(String(describing: miss))") }
        XCTAssertEqual(change, 0.35, accuracy: 0.011)
        XCTAssertEqual(limit, 0.35)
    }

    /// One finger circling another that rests moves their centre exactly as far as the turn moves the fingers:
    /// what a resting thumb and a pointing index finger do (#82, `rest2-point`: up to 24.6° in one touch), so no
    /// rotation with two fingers. In a real one both fingers move.
    func testAFingerMovingAroundARestingOneIsNoRotation() {
        let device = Self.magicTrackpad
        let frames = (0...20).map { step -> TouchFrame in
            let a = Double(step) / 20 * 35 * .pi / 180
            let pivot = (x: 80.0, y: 57.0)
            let moving = (x: pivot.x + 25 * cos(a), y: pivot.y + 25 * sin(a))
            return TouchFrame(timestamp: Double(step) * 0.015, touches: [
                TouchPoint(id: 1, x: pivot.x / 160, y: pivot.y / 115), TouchPoint(id: 2, x: moving.x / 160, y: moving.y / 115)
            ])
        } + [TouchFrame(timestamp: 0.4, touches: [])]
        XCTAssertEqual(run(arbiter(Self.rotations(), device: device), frames), [])
    }

    // MARK: - Fingers that land or lift

    func testAFingerThatLiftsOrLandsEndsIt() {
        // A third finger lands: too many for a 2-finger rotation.
        var frames = Self.turning(2, 40, device: nil)
        frames[5].touches.append(TouchPoint(id: 7, x: 0.1, y: 0.1))
        XCTAssertEqual(run(arbiter(Self.rotations(2...2)), frames), [])
        XCTAssertEqual(recognizer(2, frames).miss, .tooManyFingers(touched: 3))
        // One of three lifts before the turn is enough.
        var lifted = Self.turning(3, 40, device: nil)
        lifted[8].touches.removeLast()
        XCTAssertEqual(run(arbiter(Self.rotations(3...3)), lifted), [])
        guard case .rotateTooSmall? = recognizer(3, lifted).miss else { return XCTFail() }
        // One finger replaced by another between two frames.
        var replaced = Self.turning(2, 40, device: nil)
        for index in 8..<(replaced.count - 1) { replaced[index].touches[1].id = 42 }
        XCTAssertEqual(run(arbiter(Self.rotations(2...2)), replaced), [])
        // Fingers landing one after another: measured from the frame with all of them.
        var landing = Self.turning(3, 40, device: nil)
        landing.insert(TouchFrame(timestamp: -0.015, touches: [landing[0].touches[0]]), at: 0)
        XCTAssertEqual(run(arbiter(Self.rotations(3...3)), landing), [.trackpadRotate(fingers: 3, direction: .counterclockwise)])
    }

    // MARK: - Against the other gestures

    private static func pinch(_ count: Int, to factor: Double, turning degrees: Double = 0, device: TouchDevice?) -> [TouchFrame] {
        hand(count, device: device) { Pose(degrees: degrees * $0, spread: 1 + (factor - 1) * $0) }
    }

    func testAPinchStaysAPinch() {
        for device in Self.devices {
            for n in 2...5 {
                let armed = Self.rotations().union([.trackpadPinch(fingers: n, direction: .inward), .trackpadPinch(fingers: n, direction: .outward)])
                XCTAssertEqual(run(arbiter(armed, device: device), Self.pinch(n, to: 1.6, device: device)),
                               [.trackpadPinch(fingers: n, direction: .outward)])
                XCTAssertEqual(run(arbiter(armed, device: device), Self.pinch(n, to: 0.5, device: device)),
                               [.trackpadPinch(fingers: n, direction: .inward)])
                // A pinch that turns as hands do: still a pinch.
                XCTAssertEqual(run(arbiter(armed, device: device), Self.pinch(n, to: 1.6, turning: 15, device: device)),
                               [.trackpadPinch(fingers: n, direction: .outward)], "\(n) fingers, \(String(describing: device?.kind))")
                // A pinch to zoom never fires a rotation alone.
                XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.pinch(n, to: 1.6, turning: 20, device: device)), [])
            }
        }
    }

    /// A turn that also spreads a little, but not as much as a pinch needs: the rotation fires first.
    func testATurnThatSpreadsALittleIsARotation() {
        let armed = Self.rotations().union([.trackpadPinch(fingers: 2, direction: .outward)])
        XCTAssertEqual(run(arbiter(armed, device: Self.magicTrackpad), Self.pinch(2, to: 1.15, turning: 40, device: Self.magicTrackpad)),
                       [.trackpadRotate(fingers: 2, direction: .counterclockwise)])
    }

    /// Where both would be recognized on one frame (here: two fingers turning 90° in one frame on a wide
    /// trackpad, so their normalized distance grows 39 % while it stays the same in millimetres), the pinch
    /// wins by its priority and the rotation never fires as well.
    func testOnTheSameFrameThePinchWins() {
        let device = Self.magicTrackpad
        let flat = [TouchPoint(id: 1, x: 70 / 160.0, y: 0.5), TouchPoint(id: 2, x: 90 / 160.0, y: 0.5)]
        let upright = [TouchPoint(id: 1, x: 0.5, y: (57.5 + 10) / 115), TouchPoint(id: 2, x: 0.5, y: (57.5 - 10) / 115)]
        let frames = [TouchFrame(timestamp: 0, touches: flat), TouchFrame(timestamp: 0.015, touches: upright),
                      TouchFrame(timestamp: 0.03, touches: upright), TouchFrame(timestamp: 0.05, touches: [])]
        let rotate = recognizer(2, device: device, frames)
        XCTAssertEqual(rotate.state, .recognized(.trackpadRotate(fingers: 2, direction: .clockwise)), "alone, a rotation")
        let armed = Self.rotations().union([.trackpadPinch(fingers: 2, direction: .outward)])
        XCTAssertEqual(run(arbiter(armed, device: device), frames), [.trackpadPinch(fingers: 2, direction: .outward)])
    }

    private static func swipe(_ count: Int, dx: Double, dy: Double, turning degrees: Double = 0, device: TouchDevice?) -> [TouchFrame] {
        let width = device?.width ?? 100, height = device?.height ?? 100
        return hand(count, device: device, radius: 12) { Pose(degrees: degrees * $0, drift: (dx * width * $0, dy * height * $0)) }
    }

    func testSwipesStaySwipes() {
        for device in Self.devices {
            for n in 3...5 {
                let armed = Self.rotations().union(SwipeDirection.everyDirection.map { .trackpadSwipe(fingers: n, direction: $0) })
                XCTAssertEqual(run(arbiter(armed, device: device), Self.swipe(n, dx: 0, dy: 0.25, device: device)),
                               [.trackpadSwipe(fingers: n, direction: .up)])
                // A swipe that turns as a real one may (real ones turn 5° at most).
                XCTAssertEqual(run(arbiter(armed, device: device), Self.swipe(n, dx: -0.25, dy: 0, turning: 15, device: device)),
                               [.trackpadSwipe(fingers: n, direction: .left)], "\(n), \(String(describing: device?.kind))")
                // Diagonal (#58).
                XCTAssertEqual(run(arbiter(armed, device: device), Self.swipe(n, dx: 0.2, dy: -0.2 * 160 / 115, turning: 10, device: device)).count, 1)
                XCTAssertFalse(run(arbiter(armed, device: device), Self.swipe(n, dx: 0.2, dy: -0.2, turning: 10, device: device))
                    .contains { $0.isRotate })
                // Only rotations armed: a swipe fires nothing.
                XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.swipe(n, dx: 0, dy: -0.25, turning: 20, device: device)), [])
            }
        }
    }

    func testAnEdgeSwipeStaysAnEdgeSwipe() {
        for device in Self.devices {
            let width = device?.width ?? 100
            let frames = Self.hand(2, device: device, radius: 8, x: 0.04, start: 90) { Pose(degrees: 8 * $0, drift: (0.25 * width * $0, 0)) }
            let armed = Self.rotations().union(SwipeEdge.allCases.map { .trackpadEdgeSwipe(edge: $0) })
            XCTAssertEqual(run(arbiter(armed, device: device), frames), [.trackpadEdgeSwipe(edge: .left)], "\(String(describing: device?.kind))")
        }
    }

    /// Two fingers scrolling, straight or along an arc (the wrist as the pivot, like `noise-scroll-03`, which
    /// turns 19° in the first 12 % of the trackpad): never a rotation.
    func testTwoFingerScrollsAreNoRotation() {
        for device in Self.devices {
            let width = device?.width ?? 100, height = device?.height ?? 100
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.swipe(2, dx: 0, dy: 0.3, device: device)), [])
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), Self.swipe(2, dx: 0.3, dy: 0, device: device)), [])
            // Fingers 19 mm apart, sweeping 40° around a pivot 60 mm below them.
            let arc = (0...30).map { step -> TouchFrame in
                let a = (90 - 40 * Double(step) / 30) * .pi / 180
                let pivot = (x: 0.5 * width, y: 0.1 * height)
                let c = (x: pivot.x + 60 * cos(a), y: pivot.y + 60 * sin(a))
                let along = (x: -sin(a) * 9.5, y: cos(a) * 9.5)
                return TouchFrame(timestamp: Double(step) * 0.015, touches: [
                    TouchPoint(id: 1, x: (c.x + along.x) / width, y: (c.y + along.y) / height),
                    TouchPoint(id: 2, x: (c.x - along.x) / width, y: (c.y - along.y) / height)
                ])
            } + [TouchFrame(timestamp: 0.5, touches: [])]
            XCTAssertEqual(run(arbiter(Self.rotations(), device: device), arc), [], "\(String(describing: device?.kind))")
        }
    }

    func testTapsStayTaps() {
        for n in 2...5 {
            let still = (0..<n).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.06, y: 0.5, phase: .touching) }
            let frames = [TouchFrame(timestamp: 0, touches: still, pressed: false), TouchFrame(timestamp: 0.05, touches: still, pressed: false),
                          TouchFrame(timestamp: 0.1, touches: [])]
            let armed = Self.rotations().union([.trackpadTap(fingers: n)])
            for device in Self.devices {
                XCTAssertEqual(run(arbiter(armed, device: device), frames), [.trackpadTap(fingers: n)])
            }
        }
    }

    /// A click of the trackpad during the touch (the mouse tap's `noteClick`, ADR-0040) makes it no rotation.
    func testAClickFailsIt() {
        for device in Self.devices {
            let frames = Self.turning(2, 40, device: device)
            let arbiter = self.arbiter(Self.rotations(), device: device)
            var fired: [Trigger] = []
            for (index, frame) in frames.enumerated() {
                fired += arbiter.process(frame)
                if index == 3 { arbiter.noteClick() }
            }
            XCTAssertEqual(fired, [], "\(String(describing: device?.kind))")
        }
        let frames = Self.turning(2, 40, device: nil)
        let r = RotateRecognizer(fingers: 2, directions: Set(RotateDirection.allCases), settings: settings)
        r.begin(at: frames[0])
        r.clicked()
        XCTAssertEqual(r.miss, .rotateClicked)
    }

    func testNeverOnAMagicMouse() {
        let arbiter = self.arbiter(Self.rotations(), device: Self.magicMouse)
        XCTAssertTrue(arbiter.recognizers.isEmpty)
        XCTAssertEqual(run(arbiter, Self.turning(2, 60, device: Self.magicMouse)), [])
    }

    /// A rotation fires once per touch, however far the fingers turn on.
    func testFiresOnce() {
        XCTAssertEqual(run(arbiter(Self.rotations()), Self.turning(3, 170, device: nil)), [.trackpadRotate(fingers: 3, direction: .counterclockwise)])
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

    /// #82: two rotations of the first real run, whose fingers drew together while turning, were read as a pinch
    /// in at the 25 % spread. A rotation and a pinch both armed, on the device the recording names: the rotation.
    func testARotationThatDrawsTheFingersTogetherIsARotationNotAPinch() throws {
        let pinches = Set(PinchDirection.allCases.map { Trigger.trackpadPinch(fingers: 2, direction: $0) })
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        for (name, direction) in [("rotate2-cw-05", RotateDirection.clockwise), ("rotate2-ccw-05", .counterclockwise)] {
            let recording = try TouchRecording.decode(String(contentsOf: dir.appendingPathComponent("\(name).dexterity-touches.jsonl"), encoding: .utf8))
            XCTAssertEqual(recording.replay(activeTriggers: Self.rotations(2...2).union(pinches), settings: settings),
                           [.trackpadRotate(fingers: 2, direction: direction)], name)
        }
    }

    /// Every real recording with rotations of every count armed on top of everything else: exactly what it
    /// fires today, on its own device and as each size. With only rotations armed, nothing fires but the real
    /// rotations (#82): none of the others is one.
    func testFixturesFireTheSameWithEveryRotationArmed() throws {
        let rotations = Self.rotations()
        let edges = Set(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) })
        var newer = Set(SwipeEdge.allCases.map { Trigger.trackpadEdgeSwipe(edge: $0) })
        for n in 3...5 { for d in SwipeDirection.diagonals { newer.insert(.trackpadSwipe(fingers: n, direction: d)) } }
        let pinches2 = Set(PinchDirection.allCases.map { Trigger.trackpadPinch(fingers: 2, direction: $0) })
        for (name, recording) in try fixtures() {
            let expected = recording.header.expected.map { [$0] } ?? []
            let onlyRotations = expected.filter { if case .trackpadRotate = $0 { return true }; return false }
            let precision: TapZone.Precision = recording.header.expected?.tapZone?.precision ?? .none
            let broad = TouchRecordingTests.broadTriggers(zonePrecision: precision, own: recording.header.expected).union(edges).union(pinches2)
            XCTAssertEqual(recording.replay(activeTriggers: rotations.union(expected), settings: settings), expected, "\(name), expected and rotations")
            XCTAssertEqual(recording.replay(activeTriggers: broad.union(rotations), settings: settings), expected, "\(name), everything armed")
            XCTAssertEqual(recording.replay(activeTriggers: broad.union(rotations).union(newer), settings: settings), expected,
                           "\(name), everything and #58's armed")
            XCTAssertEqual(recording.replay(activeTriggers: rotations, settings: settings), onlyRotations, "\(name), only rotations")
            for device in [Self.magicTrackpad, Self.builtIn]
            where !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                var tagged = recording
                tagged.header.devices = [device]
                tagged.frames = tagged.frames.map { var f = $0; f.device = 1; return f }
                XCTAssertEqual(tagged.replay(activeTriggers: broad.union(rotations), settings: settings), expected,
                               "\(name) as a \(device.kind), everything armed")
                XCTAssertEqual(tagged.replay(activeTriggers: rotations, settings: settings), onlyRotations, "\(name) as a \(device.kind), only rotations")
            }
        }
    }

    /// The numbers ADR-0042 quotes: how far the real fixtures turn while a rotation could still fire, measured
    /// as the recognizer measures them. The thresholds keep a margin from these; if a new fixture turns more,
    /// this test says so before the replay above fails.
    func testHowMuchTheRealFixturesTurn() throws {
        var loose = settings
        loose.rotate.minTurn = 10_000
        var largest = 0.0
        for (_, recording) in try fixtures() {
            // The real rotations (#82) turn as far as they like; this is about everything else.
            if case .trackpadRotate? = recording.header.expected { continue }
            for device in [Self.magicTrackpad, nil] {
                for n in 2...5 {
                    let frames = recording.frames
                    guard frames.contains(where: { $0.touches.count >= n }) else { continue }
                    let r = RotateRecognizer(fingers: n, directions: Set(RotateDirection.allCases), device: device, settings: loose)
                    r.begin(at: frames[0])
                    for frame in frames.dropFirst() where !frame.touches.isEmpty { r.update(with: frame) }
                    // The turn when it stopped being possible, or at the end: never more than its largest.
                    largest = max(largest, abs(r.turn) * 180 / .pi)
                }
            }
        }
        // `noise-scroll-03`: two fingers scrolling along an arc, measured without a size (normalized).
        XCTAssertLessThan(largest, 26)
        XCTAssertGreaterThan(largest, 15, "the arc scroll is still among the fixtures")
    }
}

/// The rule editor, the rules file, approvals and macOS's own Rotate (#59).
final class RotateEditorTests: XCTestCase {
    func testTheListOffersRotationsWithTwoToFiveFingers() {
        let listed = TriggerCatalog.listedTrackpadTriggers
        for n in 2...5 {
            for direction in RotateDirection.allCases {
                XCTAssertTrue(listed.contains(.trackpadRotate(fingers: n, direction: direction)))
            }
        }
        XCTAssertFalse(listed.contains(.trackpadRotate(fingers: 1, direction: .clockwise)))
        XCTAssertEqual(TriggerCatalog.group(of: .trackpadRotate(fingers: 2, direction: .clockwise)), .rotate)
        XCTAssertEqual(TriggerCatalog.Group.rotate.title, "Rotate")
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadRotate(fingers: 2, direction: .clockwise)), "arrow.clockwise")
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadRotate(fingers: 3, direction: .counterclockwise)), "arrow.counterclockwise")
        // The turns with 2-5 fingers (#86) sit in the same section, so a search for it finds them too.
        XCTAssertEqual(Set(TriggerCatalog.search("rotate").map(\.trigger)),
                       Set((2...5).flatMap { n in RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: n, direction: $0) } })
                        .union(TriggerCatalog.turnTriggers))
        XCTAssertEqual(Set(TriggerCatalog.search("2 rotate clockwise").map(\.trigger)),
                       [.trackpadRotate(fingers: 2, direction: .clockwise), .trackpadTurn(fingers: 2)])
        XCTAssertEqual(Set(TriggerCatalog.search("rotate left").map(\.trigger)),
                       Set((2...5).map { Trigger.trackpadRotate(fingers: $0, direction: .counterclockwise) }))
        XCTAssertEqual(Set(TriggerCatalog.search("3 twist").map(\.trigger)),
                       Set(RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: 3, direction: $0) }))
        let groups = TriggerCatalog.entries.map(\.group)
        XCTAssertLessThan(groups.firstIndex(of: .pinch)!, groups.firstIndex(of: .rotate)!)
        XCTAssertLessThan(groups.firstIndex(of: .rotate)!, groups.firstIndex(of: .edge)!)
    }

    func testTitlesAreWholeTexts() {
        XCTAssertEqual(Trigger.trackpadRotate(fingers: 2, direction: .clockwise).title, "2-finger rotate clockwise")
        XCTAssertEqual(Trigger.trackpadRotate(fingers: 3, direction: .counterclockwise).title, "3-finger rotate counterclockwise")
        XCTAssertEqual(Loc.$override.withValue("de") { Trigger.trackpadRotate(fingers: 2, direction: .clockwise).title },
                       "Drehen mit 2 Fingern im Uhrzeigersinn")
        XCTAssertEqual(Loc.$override.withValue("ru") { Trigger.trackpadRotate(fingers: 2, direction: .counterclockwise).title },
                       "Поворот против часовой стрелки 2 пальцами")
        XCTAssertEqual(Loc.$override.withValue("uk") { Trigger.trackpadRotate(fingers: 5, direction: .clockwise).title },
                       "Обертання 5 пальцями за годинниковою стрілкою")
        XCTAssertEqual(GestureKind.rotate(fingers: 4).title, "4-finger rotate")
        XCTAssertEqual(GestureKind(.trackpadRotate(fingers: 4, direction: .clockwise)), .rotate(fingers: 4))
        XCTAssertEqual(GestureKind.rotate(fingers: 4).fingers, 4)
    }

    func testJSONAndOldFilesAreUnchanged() throws {
        let json = #"{"trackpadRotate":{"fingers":2,"direction":"clockwise"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), .trackpadRotate(fingers: 2, direction: .clockwise))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadRotate(fingers: 3, direction: .counterclockwise)), as: UTF8.self),
                       #"{"trackpadRotate":{"direction":"counterclockwise","fingers":3}}"#)
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadPinch(fingers: 2, direction: .inward)), as: UTF8.self),
                       #"{"trackpadPinch":{"direction":"in","fingers":2}}"#, "a pinch is written as before")
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadRotate":{"fingers":2,"direction":"left"}}"#.utf8)))
        XCTAssertEqual(ConfigSchema.currentVersion, 1, "no schema change: only a new value")
    }

    /// The canonical encoding v1 is pinned (ADR-0034): old rules encode as before; a rotation encodes to atoms
    /// no older rule had.
    func testFingerprintsOfOldTriggersAreUnchanged() {
        let old = Rule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Zoom",
                       trigger: .trackpadPinch(fingers: 2, direction: .outward), actions: [.minimizeFrontWindow])
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: old), as: UTF8.self).contains("13:trackpadPinch1:23:out"))
        var rotate = old
        rotate.trigger = .trackpadRotate(fingers: 2, direction: .clockwise)
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: rotate), as: UTF8.self).contains("14:trackpadRotate1:29:clockwise"))
        var other = rotate
        other.trigger = .trackpadRotate(fingers: 2, direction: .counterclockwise)
        XCTAssertEqual(Set([old.fingerprint, rotate.fingerprint, other.fingerprint]).count, 3)
    }

    private func uses(builtIn: [String: PreferenceValue]? = nil) -> [SystemGestureUse] {
        SystemGestureMap.uses(TrackpadPreferences(builtIn: builtIn))
    }

    func testMacOSRotateMeetsTwoFingerRotations() {
        for direction in RotateDirection.allCases {
            XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadRotate(fingers: 2, direction: direction), in: uses()), [.rotate])
            XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadRotate(fingers: 3, direction: direction), in: uses()), [],
                           "macOS rotates with two fingers only")
        }
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadRotate(fingers: 2, direction: .clockwise),
                                                 in: uses(builtIn: ["TrackpadRotate": .number(0)])), [])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadRotate(fingers: 2, direction: .clockwise),
                                                 in: uses(builtIn: ["TrackpadRotate": .number(5)])), [], "unknown values never warn")
        XCTAssertTrue(SystemGestureMap.trackpadKeys.contains("TrackpadRotate"))
        XCTAssertEqual(SystemGesture.rotate.settingsPane, .trackpad)
        XCTAssertEqual(RuleWarning.systemGesture(.rotate).message,
                       "macOS uses this gesture for Rotate. Both will happen: the app under the pointer turns what it shows, and this rule runs.")
        XCTAssertEqual(Loc.$override.withValue("fr") { SystemGesture.rotate.title }, "Faire pivoter")
    }

    func testTriggerRecordingArmsRotations() {
        for n in 2...5 {
            for direction in RotateDirection.allCases {
                XCTAssertTrue(TriggerRecording.recordableTrackpadTriggers.contains(.trackpadRotate(fingers: n, direction: direction)))
            }
        }
    }
}

/// The touch visualizer and rotations (#59).
final class RotateDiagnosticsTests: XCTestCase {
    private let settings = GestureSettings()

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for frame in frames { last = diagnostics.observe(frame, real: .none) }
        return last
    }

    func testTheCheckArmsRotationsOnlyForTheCountsARuleHas() {
        XCTAssertFalse(TouchDiagnostics.checkedTriggers.contains { $0.isRotate }, "no rotate rule: no rotation in the check")
        // Only the directions the rules have: armed the other way too, the check would take a turn the real
        // session lets go (`otherDirection`) and miss the pinch or the swipe that follows it there.
        let with3 = TouchDiagnostics.checkedTriggers(for: [.trackpadRotate(fingers: 3, direction: .clockwise)])
        XCTAssertEqual(with3.filter(\.isRotate), [.trackpadRotate(fingers: 3, direction: .clockwise)])
    }

    /// A rule for one direction only: a turn the other way is let go by the real session, and the pinch that
    /// follows fires there. The check must see the same.
    func testATurnTheOtherWayThenAPinchIsThePinchInTheCheckToo() {
        let turnThenPinch = RotateTests.hand(2, device: nil) { f in
            f < 0.5 ? RotateTests.Pose(degrees: 40 * f * 2) : RotateTests.Pose(degrees: 40, spread: 1 + 0.8 * (f - 0.5) * 2)
        }
        let real: Set<Trigger> = [.trackpadRotate(fingers: 2, direction: .clockwise), .trackpadPinch(fingers: 2, direction: .outward)]
        XCTAssertEqual(TouchRecording(expected: nil, frames: turnThenPinch).replay(activeTriggers: real, settings: settings),
                       [.trackpadPinch(fingers: 2, direction: .outward)], "the real session")
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: real, settings: settings)
        XCTAssertEqual(run(diagnostics, turnThenPinch)?.latest?.verdict, .unarmed(.trackpadPinch(fingers: 2, direction: .outward), nil))
    }

    /// Turning first, then pinching or swiping: without a rotate rule the real session fires the pinch or the
    /// swipe, so the check must explain it as that, not as a rotation. With a rule for that count it is a
    /// rotation in both.
    func testWithoutARotateRuleTheCheckSeesPinchesAndSwipesAsTheRealSessionDoes() {
        let turnThenPinch = RotateTests.hand(2, device: nil) { f in
            f < 0.5 ? RotateTests.Pose(degrees: 40 * f * 2) : RotateTests.Pose(degrees: 40, spread: 1 + 0.8 * (f - 0.5) * 2)
        }
        let turnThenSwipe = RotateTests.hand(3, device: nil, radius: 12) { f in
            f < 0.5 ? RotateTests.Pose(degrees: 40 * f * 2) : RotateTests.Pose(degrees: 40, drift: (0, 30 * (f - 0.5) * 2))
        }
        // The real sessions, for the record.
        let realPinch = TouchRecording(expected: nil, frames: turnThenPinch)
        XCTAssertEqual(realPinch.replay(activeTriggers: [.trackpadPinch(fingers: 2, direction: .outward)], settings: settings),
                       [.trackpadPinch(fingers: 2, direction: .outward)])
        XCTAssertEqual(realPinch.replay(activeTriggers: [.trackpadPinch(fingers: 2, direction: .outward),
                                                          .trackpadRotate(fingers: 2, direction: .counterclockwise)], settings: settings),
                       [.trackpadRotate(fingers: 2, direction: .counterclockwise)])

        let without = TouchDiagnostics(settings: settings)
        without.configure(realTriggers: [.trackpadPinch(fingers: 2, direction: .outward), .trackpadSwipe(fingers: 3, direction: .up)], settings: settings)
        XCTAssertEqual(run(without, turnThenPinch)?.latest?.verdict, .unarmed(.trackpadPinch(fingers: 2, direction: .outward), nil))
        XCTAssertEqual(run(without, turnThenSwipe)?.latest?.verdict, .unarmed(.trackpadSwipe(fingers: 3, direction: .up), nil))
        // A rotate rule for another count changes nothing for these.
        let other = TouchDiagnostics(settings: settings)
        other.configure(realTriggers: [.trackpadRotate(fingers: 4, direction: .clockwise)], settings: settings)
        XCTAssertEqual(run(other, turnThenPinch)?.latest?.verdict, .unarmed(.trackpadPinch(fingers: 2, direction: .outward), nil))
        XCTAssertEqual(run(other, turnThenSwipe)?.latest?.verdict, .unarmed(.trackpadSwipe(fingers: 3, direction: .up), nil))

        // A rule for the way these turn: the rotation, as in the real session.
        let with = TouchDiagnostics(settings: settings)
        with.configure(realTriggers: [.trackpadRotate(fingers: 2, direction: .counterclockwise),
                                      .trackpadRotate(fingers: 3, direction: .counterclockwise)], settings: settings)
        XCTAssertEqual(run(with, turnThenPinch)?.latest?.verdict, .unarmed(.trackpadRotate(fingers: 2, direction: .counterclockwise), nil))
        XCTAssertEqual(run(with, turnThenSwipe)?.latest?.verdict, .unarmed(.trackpadRotate(fingers: 3, direction: .counterclockwise), nil))
        // A rule for the other way only: the real session lets this turn go, so what follows decides.
        let otherWay = TouchDiagnostics(settings: settings)
        otherWay.configure(realTriggers: [.trackpadRotate(fingers: 2, direction: .clockwise),
                                          .trackpadRotate(fingers: 3, direction: .clockwise)], settings: settings)
        XCTAssertEqual(run(otherWay, turnThenPinch)?.latest?.verdict, .unarmed(.trackpadPinch(fingers: 2, direction: .outward), nil))
        XCTAssertEqual(run(otherWay, turnThenSwipe)?.latest?.verdict, .unarmed(.trackpadSwipe(fingers: 3, direction: .up), nil))
    }

    func testATooSmallTurnSaysHowMuch() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadRotate(fingers: 3, direction: .clockwise)], settings: settings)
        let update = run(diagnostics, RotateTests.turning(3, -15, device: nil))
        guard case .nothing(3, let misses)? = update?.latest?.verdict else { return XCTFail("\(String(describing: update?.latest))") }
        XCTAssertEqual(misses.first?.kind, .rotate(fingers: 3), "the armed gesture's reason first")
        guard case .rotateTooSmall(let turned, 25)? = misses.first?.miss else { return XCTFail("\(misses)") }
        XCTAssertEqual(turned, 15, accuracy: 1e-6)
    }

    func testMessages() {
        XCTAssertEqual(GestureMiss.rotateTooSmall(turned: 14.6, needed: 25).message, "The fingers turned 15°; a rotation needs 25°.")
        XCTAssertEqual(GestureMiss.rotateCentreMoved(turned: 31, movedMM: 12.4).message,
                       "The fingers turned 31°, but their centre moved 12 mm, as in a scroll or a swipe: a rotation turns in place.")
        XCTAssertEqual(GestureMiss.rotateCentreMoved(turned: 31, movedMM: nil).message,
                       "The fingers turned 31°, but their centre moved too far, as in a scroll or a swipe: a rotation turns in place.")
        XCTAssertEqual(GestureMiss.rotateSpreadChanged(change: 0.3, limit: 0.25).message,
                       "The distance between the fingers changed by 30%, as in a pinch; a rotation allows 25%.")
        XCTAssertEqual(GestureMiss.rotateClicked.message, "The trackpad was clicked, so it was not a rotation.")
        XCTAssertEqual(Loc.$override.withValue("es") { GestureMiss.rotateTooSmall(turned: 10, needed: 25).message },
                       "Los dedos giraron 10°; un giro necesita 25°.")
        XCTAssertEqual(Loc.$override.withValue("pl") { GestureMiss.rotateClicked.message },
                       "Gładzik został kliknięty, więc to nie było obracanie.")
    }
}
