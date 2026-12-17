import XCTest
@testable import DexterityCore

/// #53: a session per device, a device lost mid-touch, and what frames and recordings carry.
final class TouchSessionTests: XCTestCase {
    private let settings = GestureSettings()
    private let trackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 156, height: 110.4)
    private let builtIn = TouchDevice(id: 2, kind: .builtInTrackpad, width: 120, height: 80)

    private func fingers(_ count: Int, x: Double, y: Double, firstID: Int = 0) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: firstID + $0, x: x + Double($0) * 0.05, y: y) }
    }

    private func sessions(_ triggers: Set<Trigger>, devices: [TouchDevice]) -> TouchSessions {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: triggers, settings: settings)
        sessions.setDevices(devices)
        return sessions
    }

    /// A 3-finger tap on one trackpad and a 3-finger swipe on the other at the same time: each is
    /// recognized. Mixed in one session they would be six fingers that do neither.
    func testTwoDevicesAtOnceNeverMixTheirFingers() {
        let s = sessions([.trackpadTap(fingers: 3), .trackpadSwipe(fingers: 3, direction: .up)],
                         devices: [trackpad, builtIn])
        var fired: [Trigger] = []
        for step in 0..<10 {
            let t = Double(step) * 0.015
            // Device 1 rests for a tap and lifts at step 8; device 2 moves up the whole time.
            let tapFingers = step < 8 ? fingers(3, x: 0.3, y: 0.5) : []
            fired += s.process(TouchFrame(timestamp: t, touches: tapFingers, device: 1))
            fired += s.process(TouchFrame(timestamp: t + 0.001,
                                          touches: fingers(3, x: 0.4, y: 0.2 + Double(step) * 0.06, firstID: 10),
                                          device: 2))
        }
        fired += s.process(TouchFrame(timestamp: 0.2, touches: [], device: 2))
        XCTAssertEqual(Set(fired), [.trackpadTap(fingers: 3), .trackpadSwipe(fingers: 3, direction: .up)])
        XCTAssertEqual(fired.count, 2)
    }

    /// The same frames in one session (what happened before #53) fire nothing: the test above really
    /// depends on the sessions being separate.
    func testTheSameFramesInOneSessionWouldMix() {
        let s = sessions([.trackpadTap(fingers: 3), .trackpadSwipe(fingers: 3, direction: .up)], devices: [])
        var fired: [Trigger] = []
        for step in 0..<10 {
            let t = Double(step) * 0.015
            let tapFingers = step < 8 ? fingers(3, x: 0.3, y: 0.5) : []
            fired += s.process(TouchFrame(timestamp: t, touches: tapFingers))
            fired += s.process(TouchFrame(timestamp: t + 0.001,
                                          touches: fingers(3, x: 0.4, y: 0.2 + Double(step) * 0.06, firstID: 10)))
        }
        XCTAssertNotEqual(Set(fired), [.trackpadTap(fingers: 3), .trackpadSwipe(fingers: 3, direction: .up)])
    }

    /// A trackpad that disconnects with four fingers down: its lift arrives late, or never. Neither may
    /// fire the tap, and the other device's touch goes on as if nothing happened.
    func testDeviceLostMidTouchNeverFires() {
        let s = sessions([.trackpadTap(fingers: 4), .trackpadTap(fingers: 3)], devices: [trackpad, builtIn])
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0, touches: fingers(4, x: 0.3, y: 0.5), device: 1)), [])
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0, touches: fingers(3, x: 0.3, y: 0.5), device: 2)), [])

        s.setDevices([builtIn])
        XCTAssertNil(s.device(1))
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.05, touches: fingers(4, x: 0.3, y: 0.5), device: 1)), [],
                       "a late frame of a gone device starts nothing")
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [], device: 1)), [], "nor does its late lift")

        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [], device: 2)), [.trackpadTap(fingers: 3)])

        // The trackpad comes back under a new number, with a fresh session that works.
        let back = TouchDevice(id: 3, kind: .magicTrackpad)
        s.setDevices([builtIn, back])
        XCTAssertEqual(s.process(TouchFrame(timestamp: 1, touches: fingers(4, x: 0.3, y: 0.5), device: 3)), [])
        XCTAssertEqual(s.process(TouchFrame(timestamp: 1.1, touches: [], device: 3)), [.trackpadTap(fingers: 4)])
    }

    func testDeviceListedAgainKeepsItsTouch() {
        let s = sessions([.trackpadTap(fingers: 4)], devices: [trackpad])
        _ = s.process(TouchFrame(timestamp: 0, touches: fingers(4, x: 0.3, y: 0.5), device: 1))
        s.setDevices([trackpad, builtIn])
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [], device: 1)), [.trackpadTap(fingers: 4)])
    }

    /// Reconfiguring while one device has fingers down silences only that device's touch (rule 4).
    func testReconfigureMidTouchIsPerDevice() {
        let s = sessions([.trackpadTap(fingers: 4)], devices: [trackpad, builtIn])
        _ = s.process(TouchFrame(timestamp: 0, touches: fingers(4, x: 0.3, y: 0.5), device: 1))
        s.configure(activeTriggers: [.trackpadTap(fingers: 4)], settings: settings)
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [], device: 1)), [])
        _ = s.process(TouchFrame(timestamp: 0.2, touches: fingers(4, x: 0.3, y: 0.5), device: 2))
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.3, touches: [], device: 2)), [.trackpadTap(fingers: 4)])
    }

    func testDeviceAddedLaterIsArmed() {
        let s = sessions([.trackpadTap(fingers: 4)], devices: [])
        s.setDevices([builtIn])
        _ = s.process(TouchFrame(timestamp: 0, touches: fingers(4, x: 0.3, y: 0.5), device: 2))
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [], device: 2)), [.trackpadTap(fingers: 4)])
    }

    func testResetForgetsEveryDevicesTouch() {
        let s = sessions([.trackpadTap(fingers: 4)], devices: [trackpad])
        _ = s.process(TouchFrame(timestamp: 0, touches: fingers(4, x: 0.3, y: 0.5), device: 1))
        _ = s.process(TouchFrame(timestamp: 0, touches: fingers(4, x: 0.3, y: 0.5)))
        s.reset()
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [], device: 1)), [])
        XCTAssertEqual(s.process(TouchFrame(timestamp: 0.1, touches: [])), [])
    }
}

final class TouchDeviceFormatTests: XCTestCase {
    func testKindFromWhatTheDeviceSays() {
        typealias Kind = TouchDevice.Kind
        // This Mac's Magic Trackpad (probe, December 2026): family 129, not built in.
        XCTAssertEqual(Kind(builtIn: false, familyID: 129, driverClass: "AppleMultitouchTrackpadHIDEventDriver"), .magicTrackpad)
        XCTAssertEqual(Kind(builtIn: nil, familyID: 128, driverClass: nil), .magicTrackpad)
        XCTAssertEqual(Kind(builtIn: false, familyID: 999, driverClass: "AppleMultitouchTrackpadHIDEventDriver"), .magicTrackpad,
                       "a newer model with an unknown family is still a trackpad")
        XCTAssertEqual(Kind(builtIn: true, familyID: 105, driverClass: "AppleMultitouchTrackpadHIDEventDriver"), .builtInTrackpad)
        XCTAssertEqual(Kind(builtIn: true, familyID: nil, driverClass: nil), .builtInTrackpad)
        XCTAssertEqual(Kind(builtIn: false, familyID: 112, driverClass: nil), .magicMouse)
        XCTAssertEqual(Kind(builtIn: false, familyID: 999, driverClass: "AppleMultitouchMouseHIDEventDriver"), .magicMouse)
        XCTAssertEqual(Kind(builtIn: nil, familyID: nil, driverClass: nil), .unknown, "every symbol missing")
        XCTAssertEqual(Kind(builtIn: false, familyID: 999, driverClass: "SomethingElse"), .unknown)
    }

    func testPhaseFromTheDeviceState() {
        XCTAssertEqual((0...7).map { TouchPhase(rawState: $0) },
                       [.notTracking, .starting, .hovering, .making, .touching, .breaking, .lingering, .leaving])
        XCTAssertEqual(TouchPhase(rawState: 42), .unknown)
        XCTAssertEqual(TouchPhase(rawState: -1), .unknown)
    }

    /// A frame line of a recording made before #53 loads, and writes back exactly as it was.
    func testOldFrameLoadsAndWritesBackUnchanged() throws {
        let line = #"{"timestamp":0.015,"touches":[{"id":3,"x":0.25,"y":0.5}]}"#
        let frame = try JSONDecoder().decode(TouchFrame.self, from: Data(line.utf8))
        XCTAssertNil(frame.device)
        XCTAssertNil(frame.touches[0].size)
        XCTAssertNil(frame.touches[0].phase)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(frame), as: UTF8.self), line)
    }

    func testNewFieldsRoundTrip() throws {
        let devices = [TouchDevice(id: 1, kind: .magicTrackpad, width: 156, height: 110.4),
                       TouchDevice(id: 2, kind: .magicMouse)]
        let recording = TouchRecording(expected: .trackpadTap(fingers: 4), note: "two devices", devices: devices, frames: [
            TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5, size: 0.75, phase: .touching)], device: 1),
            TouchFrame(timestamp: 0.01, touches: [TouchPoint(id: 7, x: 0.2, y: 0.4, size: 0.3, phase: .making)], device: 2),
            TouchFrame(timestamp: 0.02, touches: [], device: 1),
        ])
        let text = try recording.encoded()
        XCTAssertEqual(try TouchRecording.decode(text), recording)
        XCTAssertTrue(text.contains(#""devices":[{"height":110.4,"id":1,"kind":"magicTrackpad","width":156}"#), text)
        XCTAssertTrue(text.contains(#""phase":"touching""#))
        XCTAssertTrue(text.contains(#""device":2"#))
    }

    /// A recording from a newer Dexterity with values this one does not know still loads.
    func testUnknownKindAndPhaseLoadLeniently() throws {
        let text = """
        {"devices":[{"id":1,"kind":"visionTrackpad","futureField":true}],"expected":null,"format":"dexterity-touches","version":1}
        {"device":1,"timestamp":0,"touches":[{"id":1,"phase":"levitating","pressure":3,"x":0.5,"y":0.5}]}
        """
        let recording = try TouchRecording.decode(text)
        XCTAssertEqual(recording.header.devices, [TouchDevice(id: 1, kind: .unknown)])
        XCTAssertEqual(recording.frames[0].touches[0].phase, .unknown)
    }

    /// A header made before #53 has no `devices`, and writing one without devices adds none.
    func testHeaderWithoutDevices() throws {
        let old = #"{"expected":null,"format":"dexterity-touches","note":"n","version":1}"#
        let recording = try TouchRecording.decode(old + "\n")
        XCTAssertNil(recording.header.devices)
        XCTAssertFalse(try recording.encoded().contains("devices"))
    }

    /// Nothing that could identify a device or its owner ends up in a recording (ADR-0015).
    func testDeviceInRecordingHasNoIdentifyingFields() throws {
        let data = try JSONEncoder().encode(TouchDevice(id: 4, kind: .builtInTrackpad, width: 1, height: 2))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["id", "kind", "width", "height"])
    }

    func testRecorderKeepsTheDevicesThatSentFrames() {
        let recorder = TouchRecorder(label: "two")
        let one = TouchDevice(id: 1, kind: .magicTrackpad)
        let two = TouchDevice(id: 2, kind: .builtInTrackpad)
        recorder.append(TouchFrame(timestamp: 100, touches: [TouchPoint(id: 1, x: 0, y: 0)], device: 2), device: two)
        recorder.append(TouchFrame(timestamp: 100.5, touches: [], device: 1), device: one)
        recorder.append(TouchFrame(timestamp: 101, touches: [], device: 2), device: two)
        let recording = recorder.finish(expected: nil)
        XCTAssertEqual(recording.header.devices, [one, two])
        XCTAssertEqual(recording.frames.map(\.timestamp), [0, 0.5, 1])
        XCTAssertEqual(recording.frames.map(\.device), [2, 1, 2])
    }

    func testRecorderWithoutDevicesWritesNone() {
        let recorder = TouchRecorder(label: nil)
        recorder.append(TouchFrame(timestamp: 1, touches: []))
        XCTAssertNil(recorder.finish(expected: nil).header.devices)
    }

    /// Replay gives every device its own session, and a lift to each that ends with fingers down.
    func testReplayKeepsDevicesApart() {
        let down = (0..<4).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) }
        let recording = TouchRecording(expected: nil, devices: [TouchDevice(id: 1, kind: .magicTrackpad)], frames: [
            TouchFrame(timestamp: 0, touches: down, device: 1),
            TouchFrame(timestamp: 0.01, touches: down, device: 2), // not in the header: still its own session
            TouchFrame(timestamp: 0.05, touches: down, device: 1),
            TouchFrame(timestamp: 0.06, touches: down, device: 2),
        ])
        XCTAssertEqual(recording.replay(activeTriggers: [.trackpadTap(fingers: 4)], settings: GestureSettings()),
                       [.trackpadTap(fingers: 4), .trackpadTap(fingers: 4)])
    }
}
