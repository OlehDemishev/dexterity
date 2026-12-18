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
            for var frame in recording.frames {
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
                for frame in recording.frames {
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
