import XCTest
@testable import DexterityCore

/// Palm rejection (#62, ADR-0047). There is no recorded palm: the largest real finger has a size of 2.6, so every case here
/// is made up, and the real recordings only have to fire the same with palm rejection on.
final class PalmRejectionTests: XCTestCase {
    private static let device = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)

    /// One contact: where it is at a time, how big, and when it is down.
    private struct Contact {
        var id: Int
        var x: (Double) -> Double
        var y: (Double) -> Double
        var size: (Double) -> Double?
        var down = 0.0
        var up: Double
    }

    private func finger(_ id: Int, x: Double, y: Double = 0.5, dx: Double = 0, dy: Double = 0, size: Double? = 1.2,
                        down: Double = 0, up: Double) -> Contact {
        Contact(id: id, x: { t in x + dx * (t - down) }, y: { t in y + dy * (t - down) }, size: { _ in size }, down: down, up: up)
    }

    private func frames(_ contacts: [Contact], step: Double = 0.015) -> [TouchFrame] {
        let start = contacts.map(\.down).min() ?? 0, end = contacts.map(\.up).max() ?? 0
        var list: [TouchFrame] = []
        var i = 0
        while true {
            let t = start + Double(i) * step
            guard t < end - 1e-9 else { break }
            let touches = contacts.filter { $0.down <= t + 1e-9 && t < $0.up - 1e-9 }.map {
                TouchPoint(id: $0.id, x: $0.x(t), y: $0.y(t), size: $0.size(t), phase: .touching)
            }
            list.append(TouchFrame(timestamp: t, touches: touches, device: 1, pressed: false))
            i += 1
        }
        list.append(TouchFrame(timestamp: end, touches: [], device: 1))
        return list
    }

    private func sessions(_ triggers: Set<Trigger>, _ mode: PalmRejection, device: TouchDevice = PalmRejectionTests.device) -> TouchSessions {
        var settings = GestureSettings()
        settings.palmRejection = mode
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: triggers, settings: settings)
        sessions.setDevices([device])
        return sessions
    }

    private func events(_ sessions: TouchSessions, _ list: [TouchFrame], accept: Bool = true) -> [GestureEvent] {
        list.flatMap { sessions.processEvents($0, shouldBegin: { _ in accept }) }
    }

    private func fired(_ list: [GestureEvent]) -> [Trigger] { list.compactMap(\.firedTrigger) }

    private let swipe3 = Trigger.trackpadSwipe(fingers: 3, direction: .up)
    private let swipe4 = Trigger.trackpadSwipe(fingers: 4, direction: .up)
    private let slide3 = Trigger.trackpadSlide(fingers: 3, axis: .vertical)

    /// Three fingers swiping up, 0.3 s; a palm beside them (size `palm`) all the time.
    private func swipeBesideAPalm(palm: Double? = 5.0) -> [TouchFrame] {
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, up: 0.3) }
        contacts.append(finger(9, x: 0.8, y: 0.2, size: palm, up: 0.3))
        return frames(contacts)
    }

    // MARK: - The limits

    func testTheLimitsAreAboveEveryRecordedFinger() {
        XCTAssertNil(PalmRejection.off.sizeLimit)
        XCTAssertEqual(PalmRejection.normal.sizeLimit, 4.0)
        XCTAssertEqual(PalmRejection.strong.sizeLimit, 3.0)
        XCTAssertGreaterThan(PalmRejection.strong.sizeLimit!, 2.6)
    }

    func testAPalmBesideThreeSwipingFingersIsLeftOut() {
        let armed: Set<Trigger> = [swipe3, swipe4]
        // Off: four contacts swipe, a 4-finger swipe.
        XCTAssertEqual(fired(events(sessions(armed, .off), swipeBesideAPalm())), [swipe4])
        // On: the three fingers swipe as if the palm were not there.
        XCTAssertEqual(fired(events(sessions(armed, .normal), swipeBesideAPalm())), [swipe3])
        XCTAssertEqual(fired(events(sessions(armed, .strong), swipeBesideAPalm())), [swipe3])
    }

    func testTheLimitIsReachedNotExceeded() {
        let armed: Set<Trigger> = [swipe3, swipe4]
        XCTAssertEqual(fired(events(sessions(armed, .normal), swipeBesideAPalm(palm: 3.99))), [swipe4])
        XCTAssertEqual(fired(events(sessions(armed, .normal), swipeBesideAPalm(palm: 4.0))), [swipe3])
        // A contact of 3.5 is a palm for strong and a finger for normal.
        XCTAssertEqual(fired(events(sessions(armed, .normal), swipeBesideAPalm(palm: 3.5))), [swipe4])
        XCTAssertEqual(fired(events(sessions(armed, .strong), swipeBesideAPalm(palm: 3.5))), [swipe3])
    }

    func testNoSizeNothingIsRejected() {
        let armed: Set<Trigger> = [swipe3, swipe4]
        XCTAssertEqual(fired(events(sessions(armed, .strong), swipeBesideAPalm(palm: nil))), [swipe4])
    }

    func testAMagicMouseIsNotJudgedBySize() {
        let mouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 70)
        XCTAssertEqual(fired(events(sessions([swipe3, swipe4], .strong, device: mouse), swipeBesideAPalm())), [swipe4])
    }

    // MARK: - A palm that appears later

    func testAPalmThatShrinksStaysAPalm() {
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, up: 0.3) }
        var palm = finger(9, x: 0.8, y: 0.2, up: 0.3)
        palm.size = { t in t < 0.06 ? 5.0 : 1.0 }
        contacts.append(palm)
        XCTAssertEqual(fired(events(sessions([swipe3, swipe4], .normal), frames(contacts))), [swipe3])
    }

    func testAPalmThatLandsALittleLateIsLeftOutUntilTheTouchIsDecided() {
        // Within 0.1 s of its own landing and before anything was decided: left out. The fingers landed 0.03 s before.
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, up: 0.3) }
        contacts.append(finger(9, x: 0.8, y: 0.2, size: 5, down: 0.03, up: 0.3))
        XCTAssertEqual(fired(events(sessions([swipe3, swipe4], .normal), frames(contacts))), [swipe3])
    }

    func testAFingerThatGrowsIntoAPalmDuringASwipeEndsTheTouch() {
        // Three fingers swipe up and a fourth finger rests, then grows to a palm's size at 0.12 s, after its landing window:
        // nothing fires, however the rest of the touch goes.
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.5, up: 0.5) }
        var growing = finger(9, x: 0.8, y: 0.2, up: 0.5)
        growing.size = { t in t < 0.12 ? 1.2 : 5.0 }
        contacts.append(growing)
        let session = sessions([swipe3, swipe4], .normal)
        let list = frames(contacts)
        XCTAssertEqual(fired(events(session, list)), [])
        // The same touch with no palm rejection fires the 4-finger swipe: the growing contact is why nothing did.
        XCTAssertEqual(fired(events(sessions([swipe3, swipe4], .off), list)), [swipe4])
        // And the next touch is judged afresh.
        XCTAssertEqual(fired(events(session, swipeBesideAPalm().map { var f = $0; f.timestamp += 5; return f })), [swipe3])
    }

    func testAFingerBecomingAPalmEndsASlideInterruptedNeverCompleted() {
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.5, up: 0.6) }
        var growing = finger(2, x: 0.36, dy: 0.5, up: 0.6)
        growing.size = { t in t < 0.3 ? 1.2 : 5.0 }
        contacts[1] = growing
        let list = events(sessions([slide3, swipe3], .normal), frames(contacts))
        let began = list.contains { if case .began(let trigger) = $0 { return trigger == slide3 }; return false }
        XCTAssertTrue(began, "the slide began before the finger grew")
        let ends = list.compactMap { event -> GestureEndReason? in
            if case .ended(_, let reason) = event { return reason }
            return nil
        }
        XCTAssertEqual(ends, [.interrupted], "interrupted exactly once, not lifted")
        // Nothing went on after it ended.
        var afterEnd = false
        for event in list {
            if case .ended = event { afterEnd = true; continue }
            if afterEnd { XCTFail("\(event) after the end") }
        }
    }

    func testAWaitingDoubleTapFiresItsSingleTapWhenTheSecondTouchBecomesAPalm() {
        let tap = Trigger.trackpadTap(fingers: 3)
        let double = Trigger.trackpadDoubleTap(fingers: 3)
        let session = sessions([tap, double], .normal)
        // The first tap: three fingers 0.08 s.
        let first = frames((0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), up: 0.08) })
        let afterFirst = events(session, first)
        XCTAssertTrue(afterFirst.contains { if case .waiting = $0 { return true }; return false }, "the tap waits for a second one")
        // 0.1 s later three fingers land again, and one of them grows into a palm.
        var second = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), down: 0.18, up: 0.4) }
        second[0].size = { t in t < 0.3 ? 1.2 : 5.0 }
        let afterSecond = events(session, frames(second))
        XCTAssertEqual(fired(afterSecond), [tap], "the first tap fires as the single tap it was, and no double tap")
        XCTAssertTrue(session.expireWaitingTaps().isEmpty, "nothing waits any more")
    }

    func testAPalmThatLandsAfterTheSwipeFiredEndsNothingMoreAndFiresNothingMore() {
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, up: 0.6) }
        contacts.append(finger(9, x: 0.8, y: 0.2, size: 5, down: 0.4, up: 0.6))
        XCTAssertEqual(fired(events(sessions([swipe3, swipe4], .normal), frames(contacts))), [swipe3])
    }

    // MARK: - Lifting

    func testAPalmThatLiftsFirstOrLastChangesNothingForTheFingers() {
        let tap = Trigger.trackpadTap(fingers: 3)
        let fingers = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), down: 0.1, up: 0.18) }
        // Lasts beyond the tap, and lifts last.
        var last = fingers
        last.append(finger(9, x: 0.8, y: 0.2, size: 5, up: 0.5))
        let lastFrames = frames(last)
        XCTAssertEqual(fired(events(sessions([tap], .normal), lastFrames)), [tap], "the tap fires when the fingers lift")
        // Lifts first.
        var first = fingers
        first.append(finger(9, x: 0.8, y: 0.2, size: 5, down: 0.0, up: 0.1))
        XCTAssertEqual(fired(events(sessions([tap], .normal), frames(first))), [tap])
        // Without rejection the four contacts are a 4-finger touch: no 3-finger tap.
        XCTAssertEqual(fired(events(sessions([tap], .off), lastFrames)), [])
    }

    func testAPalmThatLiftsInTheMiddleOfASwipeChangesNothing() {
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, up: 0.4) }
        contacts.append(finger(9, x: 0.8, y: 0.2, size: 5, up: 0.1))
        XCTAssertEqual(fired(events(sessions([swipe3, swipe4], .normal), frames(contacts))), [swipe3])
    }

    func testADeviceThatGoesWithAPalmDownEndsItsSlideAndTakesTheFilterWithIt() {
        let session = sessions([slide3], .normal)
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.5, up: 1) }
        contacts.append(finger(9, x: 0.8, y: 0.2, size: 5, up: 1))
        let list = frames(contacts)
        var seen: [GestureEvent] = []
        for frame in list.prefix(30) { seen += session.processEvents(frame, shouldBegin: { _ in true }) }
        XCTAssertTrue(seen.contains { if case .began = $0 { return true }; return false })
        XCTAssertNotNil(session.palmReadout(device: 1))
        let gone = session.setDevices([])
        XCTAssertEqual(gone.count, 1)
        if case .ended(_, let reason) = gone[0].event { XCTAssertEqual(reason, .interrupted) } else { XCTFail("no end") }
        XCTAssertNil(session.palmReadout(device: 1))
        // A frame of the gone device is dropped, and a device that comes back starts with a clean filter.
        XCTAssertEqual(events(session, Array(list.suffix(5))), [])
        session.setDevices([PalmRejectionTests.device])
        XCTAssertNil(session.palmReadout(device: 1))
    }

    func testReconfiguringWithAPalmDownDoesNotKeepItsMemory() {
        var settings = GestureSettings()
        settings.palmRejection = .normal
        let session = TouchSessions(settings: settings)
        session.configure(activeTriggers: [swipe3, swipe4], settings: settings)
        session.setDevices([PalmRejectionTests.device])
        for frame in swipeBesideAPalm().prefix(5) { _ = session.processEvents(frame, shouldBegin: { _ in true }) }
        XCTAssertEqual(session.palmReadout(device: 1)?.ids, [9])
        settings.palmRejection = .off
        session.configure(activeTriggers: [swipe3, swipe4], settings: settings)
        XCTAssertNil(session.palmReadout(device: 1))
    }

    // MARK: - With it off, nothing

    func testOffNothingIsLookedAtAndTheFramesAreTheSame() {
        let filter = PalmFilter(mode: .off)
        XCTAssertFalse(filter.isOn)
        for frame in swipeBesideAPalm() {
            let result = filter.filter(frame, decided: false)
            XCTAssertEqual(result.frame, frame)
            XCTAssertFalse(result.turned)
        }
        XCTAssertNil(filter.readout)
    }

    func testAFrameWithNoPalmIsHandedOnAsItIs() {
        let filter = PalmFilter(mode: .normal)
        for frame in frames((0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, size: 2.6, up: 0.3) }) {
            let result = filter.filter(frame, decided: false)
            XCTAssertEqual(result.frame, frame)
            XCTAssertFalse(result.turned)
        }
        XCTAssertNil(filter.readout)
    }

    func testTheFilterForgetsContactsThatLift() {
        let filter = PalmFilter(mode: .normal)
        // A long session with contacts that come and go: nothing is kept for contacts that are gone.
        for round in 0..<200 {
            var contacts = (0..<5).map { finger(round * 10 + $0, x: 0.2 + 0.1 * Double($0), up: 0.1) }
            contacts.append(finger(round * 10 + 9, x: 0.9, size: 5, up: 0.1))
            for frame in frames(contacts) { _ = filter.filter(frame, decided: false) }
            XCTAssertTrue(filter.palms.isEmpty, "after the lift of round \(round)")
        }
    }

    // MARK: - Settings

    func testTheSettingIsLenientAndWrittenOnlyWhenItIsNotTheDefault() throws {
        let decoder = JSONDecoder()
        func decode(_ json: String) throws -> GestureSettings { try decoder.decode(GestureSettings.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode("{}").palmRejection, .off)
        XCTAssertEqual(try decode(#"{"palmRejection":"strong"}"#).palmRejection, .strong)
        XCTAssertEqual(try decode(#"{"palmRejection":"very strong"}"#).palmRejection, .off)
        XCTAssertEqual(try decode(#"{"palmRejection":3}"#).palmRejection, .off)
        XCTAssertEqual(try decode(#"{"haptics":"rulesAndSteps"}"#).haptics, .rulesAndSteps)
        XCTAssertEqual(try decode(#"{"haptics":"loud"}"#).haptics, .off)
        let plain = String(decoding: try JSONEncoder().encode(GestureSettings()), as: UTF8.self)
        XCTAssertFalse(plain.contains("palmRejection") || plain.contains("haptics") || plain.contains("sensitivity"), plain)
        var changed = GestureSettings()
        changed.palmRejection = .normal
        changed.haptics = .rules
        let round = try decode(String(decoding: try JSONEncoder().encode(changed), as: UTF8.self))
        XCTAssertEqual(round, changed)
    }

    // MARK: - Real recordings

    /// Every real recording fires exactly what it fires with palm rejection off, with it normal and strong: the largest real
    /// contact is 2.6.
    func testEveryRecordingFiresTheSameWithNormalAndStrong() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(files.count, 200)
        var largest = 0.0
        for file in files {
            let recording = try TouchRecording.decode(String(contentsOf: file, encoding: .utf8))
            largest = max(largest, recording.frames.flatMap(\.touches).compactMap(\.size).max() ?? 0)
            var live = recording
            live.frames = live.frames.map { frame in
                var f = frame
                f.touches = f.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t }
                if !f.touches.isEmpty { f.pressed = f.pressed ?? false }
                return f
            }
            let armed = SensitivityFixtureTests.withContinuous(for: recording.header.expected)
            let off = live.replay(activeTriggers: armed, settings: GestureSettings())
            let offRecorded = recording.replay(activeTriggers: armed, settings: GestureSettings())
            for mode in [PalmRejection.normal, .strong] {
                var settings = GestureSettings()
                settings.palmRejection = mode
                XCTAssertEqual(live.replay(activeTriggers: armed, settings: settings), off, "\(file.lastPathComponent) with \(mode)")
                XCTAssertEqual(recording.replay(activeTriggers: armed, settings: settings), offRecorded,
                               "\(file.lastPathComponent) as recorded with \(mode)")
            }
        }
        XCTAssertLessThan(largest, PalmRejection.strong.sizeLimit!, "the largest recorded contact is below both limits")
    }

    // MARK: - The touch visualizer

    func testTheVisualizerMarksAPalmAndSaysItWasLeftOut() {
        var settings = GestureSettings()
        settings.palmRejection = .normal
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [swipe3], settings: settings)
        diagnostics.setDevices([PalmRejectionTests.device])
        var update: TouchVisualizerUpdate?
        var during: TouchVisualizerUpdate?
        for (index, frame) in swipeBesideAPalm().enumerated() {
            update = diagnostics.observe(frame, real: .none)
            if index == 5 { during = update }
        }
        XCTAssertEqual(during?.palm?.ids, [9], "the palm is marked while it is down")
        XCTAssertEqual(during?.frame.touches.count, 4, "the drawing still has every contact")
        // The lift's update has no palm now, but what was said stays for the touch.
        XCTAssertEqual(update?.palm?.ids, [])
        XCTAssertEqual(update?.palm?.leftOut, true)
        XCTAssertEqual(update?.palm?.endedTheTouch, false)
        XCTAssertNotNil(update?.palm?.sentence)
    }

    func testTheVisualizerSaysAFingerBecameAPalmAndEndedTheGesture() {
        var settings = GestureSettings()
        settings.palmRejection = .normal
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [swipe3, swipe4], settings: settings)
        diagnostics.setDevices([PalmRejectionTests.device])
        var contacts = (0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.5, up: 0.5) }
        var growing = finger(9, x: 0.8, y: 0.2, up: 0.5)
        growing.size = { t in t < 0.12 ? 1.2 : 5.0 }
        contacts.append(growing)
        var update: TouchVisualizerUpdate?
        for frame in frames(contacts) { update = diagnostics.observe(frame, real: .none) }
        XCTAssertEqual(update?.palm?.endedTheTouch, true)
        XCTAssertEqual(update?.palm?.sentence, PalmReadout(endedTheTouch: true).sentence)
    }

    func testAnArbiterAbandoningATouchIgnoresItsFramesUntilAllFingersLift() {
        let arbiter = GestureArbiter(settings: GestureSettings())
        arbiter.configure(activeTriggers: [swipe3], settings: GestureSettings())
        let list = frames((0..<3).map { finger($0 + 1, x: 0.3 + 0.06 * Double($0), dy: 0.9, up: 0.5) })
        XCTAssertEqual(arbiter.processEvents(list[0]), [])
        XCTAssertFalse(arbiter.touchIsDecided)
        XCTAssertEqual(arbiter.abandonTouch(), [])
        for frame in list.dropFirst() { XCTAssertEqual(arbiter.processEvents(frame), [], "ignored until the lift") }
        // The next touch is a fresh one.
        let next = list.map { var f = $0; f.timestamp += 3; return f }
        XCTAssertEqual(next.flatMap { arbiter.processEvents($0) }.compactMap(\.firedTrigger), [swipe3])
    }
}
