import XCTest
@testable import DexterityCore

/// Every real touch recording against drawn shapes (ADR-0046, #61): with every ready-made shape armed for 3, 4 and 5
/// fingers beside the usual triggers, every recording fires exactly what it fired; with only the shapes armed, no real
/// scroll, rest, tap, swipe, rotation or pinch is a shape.
final class ShapeFixtureTests: XCTestCase {
    private let settings = GestureSettings()

    private func fixtures() throws -> [(name: String, recording: TouchRecording)] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(files.count, 100)
        return try files.map { ($0.lastPathComponent, try TouchRecording.decode(String(contentsOf: $0, encoding: .utf8))) }
    }

    /// Every ready-made shape, drawn with 3, 4 and 5 fingers.
    static let everyShapeWithFingers: Set<Trigger> = Set(ReadyMadeShape.allCases.flatMap { shape in
        (3...5).map { Trigger.shape(shape.rawValue, way: ShapeWay(fingers: $0)) }
    })

    private static let devices: [TouchDevice?] = [
        nil,
        TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115),
        TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
    ]

    private func tagged(_ recording: TouchRecording, as device: TouchDevice?) -> TouchRecording {
        guard let device else { return recording }
        var copy = recording
        copy.header.devices = [device]
        copy.frames = copy.frames.map { var f = $0; f.device = device.id; return f }
        return copy
    }

    /// Recordings from before #55 do not say whether the trackpad was pressed, and a shape refuses such a touch at once:
    /// replayed as they are they would prove nothing. Here they count as not pressed, which is harder on the shapes.
    /// `keys`: the modifier keys held during the whole touch.
    private func sayingNotPressed(_ recording: TouchRecording, keys: ModifierKeys? = nil) -> TouchRecording {
        var copy = recording
        for index in copy.frames.indices {
            if copy.frames[index].pressed == nil { copy.frames[index].pressed = false }
            if let keys { copy.frames[index].keys = keys }
        }
        return copy
    }

    /// With the button known, every real touch decides the same with and without every shape armed beside the rest, and
    /// is no shape when only the shapes are armed.
    func testTouchesKnownNotToBePressedDecideTheSameWithEveryShapeArmed() throws {
        var checked = 0, filled = 0
        for (name, recording) in try fixtures() {
            if recording.frames.contains(where: { $0.pressed == nil }) { filled += 1 }
            let usual = TouchRecordingTests.broadTriggers(zonePrecision: .none, own: recording.header.expected)
            for device in Self.devices where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let replay = sayingNotPressed(tagged(recording, as: device))
                let label = "\(name) \(device.map { "\($0.kind)" } ?? "as recorded")"
                let before = replay.replay(activeTriggers: usual, settings: settings)
                let after = replay.replay(activeTriggers: usual.union(Self.everyShapeWithFingers), settings: settings)
                XCTAssertEqual(after, before, "\(label): beside the usual triggers")
                let alone = replay.replay(activeTriggers: Self.everyShapeWithFingers, settings: settings)
                XCTAssertEqual(alone, [], "\(label): only the shapes armed")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 500)
        XCTAssertGreaterThan(filled, 100, "the old recordings are the reason for this test")
    }

    /// With shapes of one's own armed too (ADR-0046, step 2), every real touch still decides the same and is no shape: own
    /// shapes are compared the same way and need the same drawing, so a scroll, a rest or a swipe is none of them.
    func testTouchesKnownNotToBePressedAreNoShapeWithOwnShapesArmedToo() throws {
        let library = OwnTestShapes.library
        XCTAssertEqual(library.own.count, 4)
        let own = Set(library.own.flatMap { shape in (3...5).map { Trigger.shape(shape.id, way: ShapeWay(fingers: $0)) } })
        let every = Self.everyShapeWithFingers.union(own)
        var checked = 0
        for (name, recording) in try fixtures() {
            let usual = TouchRecordingTests.broadTriggers(zonePrecision: .none, own: recording.header.expected)
            for device in Self.devices where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let replay = sayingNotPressed(tagged(recording, as: device))
                let label = "\(name) \(device.map { "\($0.kind)" } ?? "as recorded")"
                let before = replay.replay(activeTriggers: usual, settings: settings)
                XCTAssertEqual(replay.replay(activeTriggers: usual.union(every), settings: settings, shapes: library), before,
                               "\(label): beside the usual triggers")
                XCTAssertEqual(replay.replay(activeTriggers: every, settings: settings, shapes: library), [], "\(label): only the shapes")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 500)
    }

    /// One finger with the drawing keys held, own shapes armed beside the ready-made ones: still no shape.
    func testRealOneFingerTouchesWithTheKeysHeldAreNoOwnShapeEither() throws {
        let keys: ModifierKeys = [.ctrl, .opt]
        let way = ShapeWay(fingers: 1, keys: keys)
        let library = OwnTestShapes.library
        let armed = Set(library.ids.map { Trigger.shape($0, way: way) })
        for (name, recording) in try fixtures() {
            let replay = sayingNotPressed(recording, keys: keys)
            XCTAssertEqual(replay.replay(activeTriggers: armed, settings: settings, shapes: library), [], name)
        }
    }

    /// Pointing, tapping and clicking with one finger while the drawing keys happen to be held is no shape.
    func testRealOneFingerTouchesWithTheKeysHeldAreNoShape() throws {
        let keys: ModifierKeys = [.ctrl, .opt]
        let way = ShapeWay(fingers: 1, keys: keys)
        let armed = Set(ReadyMadeShape.allCases.map { Trigger.shape($0.rawValue, way: way) })
        var oneFinger = 0
        for (name, recording) in try fixtures() {
            let most = recording.frames.map(\.touches.count).max() ?? 0
            if most == 1 { oneFinger += 1 }
            let replay = sayingNotPressed(recording, keys: keys)
            XCTAssertEqual(replay.replay(activeTriggers: armed, settings: settings), [], name)
        }
        XCTAssertGreaterThan(oneFinger, 5)
        print("one-finger recordings replayed with keys held: \(oneFinger)")
    }

    func testEveryRecordingFiresWhatItFiredWithEveryShapeArmedBesideTheUsualTriggers() throws {
        var checked = 0
        for (name, recording) in try fixtures() {
            let expected = recording.header.expected
            let precision: TapZone.Precision = { if case .trackpadTap(_, let zone?)? = expected { return zone.precision }; return .none }()
            let usual = TouchRecordingTests.broadTriggers(zonePrecision: precision, own: expected)
            let wanted = expected.map { [$0] } ?? []
            for device in Self.devices where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let label = "\(name) \(device.map { "\($0.kind)" } ?? "as recorded")"
                let replay = tagged(recording, as: device)
                XCTAssertEqual(replay.replay(activeTriggers: usual.union(Self.everyShapeWithFingers), settings: settings), wanted,
                               "\(label): the usual triggers and every shape armed")
                XCTAssertEqual(replay.replay(activeTriggers: Set(wanted).union(Self.everyShapeWithFingers), settings: settings), wanted,
                               "\(label): the expected trigger and every shape armed")
                XCTAssertEqual(replay.replay(activeTriggers: Self.everyShapeWithFingers, settings: settings).filter { $0.isShape }, [],
                               "\(label): with only the shapes armed, no real touch is a shape")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 500)
    }

    /// The same touches, one after another through one arbiter, as live input has them.
    func testRecordingsInARowThroughOneArbiterWithShapesArmed() throws {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: Self.everyShapeWithFingers, settings: settings)
        var fired: [Trigger] = []
        var clock = 0.0
        for (_, recording) in try fixtures() {
            for var frame in sayingNotPressed(recording).frames {
                frame.timestamp += clock
                fired += sessions.process(frame)
            }
            clock += (recording.frames.last?.timestamp ?? 0) + 5
            fired += sessions.process(TouchFrame(timestamp: clock, touches: []))
        }
        XCTAssertEqual(fired, [])
    }

    /// Driven straight into a recognizer for every finger count: no real touch is ever matched as a shape. Almost all
    /// stop at a validity check (too short, too small, a straight line, too many fingers, too slow) before any score.
    func testNoRealTouchIsMatchedByAShapeRecognizerOfAnyFingerCount() throws {
        let shapes = Set(ReadyMadeShape.allCases.map(\.rawValue))
        var examined = 0
        for (name, recording) in try fixtures() {
            for fingers in 3...5 {
                let recognizer = ShapeRecognizer(way: ShapeWay(fingers: fingers), shapes: shapes,
                                                 device: recording.header.devices?.first, settings: settings)
                var started = false
                for frame in sayingNotPressed(recording).frames {
                    if !started { recognizer.begin(at: frame); started = true }
                    recognizer.update(with: frame)
                }
                recognizer.end(at: (recording.frames.last?.timestamp ?? 0) + 0.01)
                if case .matched? = recognizer.outcome { XCTFail("\(name) with \(fingers) fingers was taken for a shape") }
                examined += 1
            }
        }
        XCTAssertGreaterThan(examined, 300)
    }
}
