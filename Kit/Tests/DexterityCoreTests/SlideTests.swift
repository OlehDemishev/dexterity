import XCTest
@testable import DexterityCore

/// Slides with 3-5 fingers (#84, ADR-0044): the recognizer, its place in the arbiter, the format and the real
/// recordings replayed with slides armed.
final class SlideTests: XCTestCase {
    private let settings = GestureSettings()
    private static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private static let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
    private static let mouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 100)

    private func slide(_ fingers: Int, _ axis: SlideAxis) -> Trigger { .trackpadSlide(fingers: fingers, axis: axis) }
    private func swipe(_ fingers: Int, _ direction: SwipeDirection) -> Trigger { .trackpadSwipe(fingers: fingers, direction: direction) }

    /// `count` fingers in a row that move by (dx, dy) in normalized units over 10 frames; then, if `lift`,
    /// the lift. Returns the frames.
    private func moving(_ count: Int, dx: Double, dy: Double, x: Double = 0.45, y: Double = 0.5, lift: Bool = true) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        for step in 0...10 {
            let f = Double(step) / 10
            let touches = (0..<count).map { TouchPoint(id: $0, x: x + Double($0) * 0.04 - 0.06 + dx * f, y: y + dy * f) }
            frames.append(TouchFrame(timestamp: Double(step) * 0.015, touches: touches))
        }
        if lift { frames.append(TouchFrame(timestamp: 0.2, touches: [])) }
        return frames
    }

    private func movement(degrees: Double, device: TouchDevice?, length: Double = 25) -> (dx: Double, dy: Double) {
        let radians = degrees * .pi / 180
        guard let device, let width = device.width, let height = device.height else {
            return (cos(radians) * length / 100, sin(radians) * length / 100)
        }
        return (cos(radians) * length / width, sin(radians) * length / height)
    }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil, settings: GestureSettings? = nil) -> GestureArbiter {
        let settings = settings ?? self.settings
        let arbiter = GestureArbiter(settings: settings, device: device)
        arbiter.configure(activeTriggers: triggers, settings: settings)
        return arbiter
    }

    /// Every event with the index of the frame it came with.
    private func events(_ arbiter: GestureArbiter, _ frames: [TouchFrame], accept: Bool = true) -> [(index: Int, event: GestureEvent)] {
        var list: [(Int, GestureEvent)] = []
        for (index, frame) in frames.enumerated() {
            for event in arbiter.processEvents(frame, shouldBegin: { _ in accept }) { list.append((index, event)) }
        }
        return list
    }

    private func firstFired(_ list: [(index: Int, event: GestureEvent)]) -> (index: Int, trigger: Trigger)? {
        for (index, event) in list { if case .fired(let t) = event { return (index, t) } }
        return nil
    }

    private func firstBegan(_ list: [(index: Int, event: GestureEvent)]) -> (index: Int, trigger: Trigger)? {
        for (index, event) in list { if case .began(let t) = event { return (index, t) } }
        return nil
    }

    // MARK: - Begins where the swipe is recognized

    /// The slide of a finger count and axis begins on exactly the frame the swipe of that count is recognized
    /// (same measurement), whenever the swipe goes along the axis; otherwise it never begins. With and without a
    /// diagonal armed for the count (eight sectors), on every kind of device, on a grid of angles.
    func testBeginsOnTheFrameItsSwipeIsRecognized() {
        for device in [nil, Self.magicTrackpad, Self.builtIn] {
            for fingers in 3...5 {
                for diagonals in [false, true] {
                    let swipes = Set((diagonals ? SwipeDirection.everyDirection : SwipeDirection.allCases).map { swipe(fingers, $0) })
                    for degrees in stride(from: 0.0, to: 360, by: 1.5) {
                        let move = movement(degrees: degrees, device: device)
                        let frames = moving(fingers, dx: move.dx, dy: move.dy)
                        let swiped = firstFired(events(arbiter(swipes, device: device), frames))
                        for axis in SlideAxis.allCases {
                            let list = events(arbiter(Set([slide(fingers, axis)]).union(diagonals ? [swipe(fingers, .upLeft)] : []), device: device), frames)
                            let began = firstBegan(list)
                            let along: Bool
                            if case .trackpadSwipe(_, let direction)? = swiped?.trigger { along = axis.directions.contains(direction) } else { along = false }
                            if along {
                                XCTAssertEqual(began?.index, swiped?.index, "\(degrees)° \(fingers) fingers \(axis) diagonals: \(diagonals)")
                                XCTAssertEqual(began?.trigger, slide(fingers, axis))
                            } else {
                                XCTAssertNil(began, "\(degrees)° \(fingers) fingers \(axis) diagonals: \(diagonals): not along the axis")
                            }
                        }
                    }
                }
            }
        }
    }

    /// Refused (`shouldBegin` says no) the slide fails for the touch and its swipe fires on the very frame the
    /// slide would have begun; accepted, the swipe never fires, not even at the lift.
    func testRefusedItsSwipeFiresOnTheSameFrame() {
        for fingers in 3...5 {
            for (axis, direction, dx, dy) in [(SlideAxis.vertical, SwipeDirection.up, 0.0, 0.4), (.vertical, .down, 0, -0.4),
                                              (.horizontal, .left, -0.4, 0), (.horizontal, .right, 0.4, 0)] {
                let both: Set<Trigger> = [slide(fingers, axis), swipe(fingers, direction)]
                let frames = moving(fingers, dx: dx, dy: dy)
                let accepted = events(arbiter(both), frames, accept: true)
                let refused = events(arbiter(both), frames, accept: false)
                let began = firstBegan(accepted)
                XCTAssertNotNil(began)
                XCTAssertNil(firstFired(accepted), "a slide that began takes its swipe")
                XCTAssertNil(firstBegan(refused))
                XCTAssertEqual(firstFired(refused)?.trigger, swipe(fingers, direction))
                XCTAssertEqual(firstFired(refused)?.index, began?.index, "the swipe fires on the frame the slide would have begun")
                XCTAssertEqual(refused.filter { if case .fired = $0.event { return true } else { return false } }.count, 1)
            }
        }
    }

    /// A slide on one axis does not touch the swipes on the other.
    func testOtherAxisIsLeftToItsSwipes() {
        let rules: Set<Trigger> = [slide(3, .vertical), swipe(3, .left), swipe(3, .up)]
        let sideways = events(arbiter(rules), moving(3, dx: -0.4, dy: 0.0))
        XCTAssertNil(firstBegan(sideways))
        XCTAssertEqual(firstFired(sideways)?.trigger, swipe(3, .left))
        let upwards = events(arbiter(rules), moving(3, dx: 0, dy: 0.4))
        XCTAssertEqual(firstBegan(upwards)?.trigger, slide(3, .vertical))
        XCTAssertNil(firstFired(upwards))
    }

    /// With a diagonal swipe of the count armed, a slide begins only within `straightMaxAngle` of its axis: a
    /// slide at 19° off straight is in the dead band and begins nothing, and says so.
    func testADiagonalArmedForTheCountNarrowsTheSlide() {
        let device = Self.magicTrackpad
        let both: Set<Trigger> = [slide(3, .vertical), swipe(3, .upLeft)]
        var move = movement(degrees: 90 - 19, device: device)
        XCTAssertNil(firstBegan(events(arbiter(both, device: device), moving(3, dx: move.dx, dy: move.dy))))
        let recognizer = SlideRecognizer(fingers: 3, axis: .vertical, diagonalArmed: true, device: device, settings: settings)
        for frame in moving(3, dx: move.dx, dy: move.dy) {
            if frame.touches.isEmpty { recognizer.end(at: frame.timestamp) } else if frame.timestamp == 0 { recognizer.begin(at: frame) } else { recognizer.update(with: frame) }
        }
        guard case .swipeBetweenDirections(let off, _, _)? = recognizer.miss else { return XCTFail("\(String(describing: recognizer.miss))") }
        XCTAssertEqual(off, 19, accuracy: 0.5)
        move = movement(degrees: 90 - 10, device: device)
        XCTAssertNotNil(firstBegan(events(arbiter(both, device: device), moving(3, dx: move.dx, dy: move.dy))))
        // Without a diagonal armed the same 19° slide is a vertical slide (four sectors, as the swipe).
        move = movement(degrees: 90 - 19, device: device)
        XCTAssertNotNil(firstBegan(events(arbiter([slide(3, .vertical)], device: device), moving(3, dx: move.dx, dy: move.dy))))
    }

    func testTwoFingersNeverSlideAndAMagicMouseNeverArmsOne() {
        XCTAssertTrue(arbiter([slide(2, .vertical)]).recognizers.isEmpty, "two fingers scroll")
        XCTAssertTrue(arbiter([slide(6, .vertical)]).recognizers.isEmpty)
        XCTAssertTrue(arbiter([slide(3, .vertical)], device: Self.mouse).recognizers.isEmpty)
        XCTAssertEqual(arbiter([slide(3, .vertical)], device: Self.magicTrackpad).recognizers.count, 1)
        XCTAssertEqual(arbiter([slide(3, .vertical), slide(3, .horizontal), slide(5, .vertical)]).recognizers.map(\.priority), [19, 19, 19])
    }

    // MARK: - Following

    /// Progress is the centre's travel along the axis since the start, in units of 60 mm, up and right positive,
    /// the travel before the start not counted; sideways drift and a changing spread are ignored after it.
    func testProgressIsTheTravelSinceTheStartInUnitsOf60mm() {
        let device = Self.magicTrackpad
        let frames = moving(3, dx: 0, dy: 0.5, lift: false)
        let list = events(arbiter([slide(3, .vertical)], device: device), frames)
        let began = firstBegan(list)
        XCTAssertNotNil(began)
        guard let beganAt = began?.index else { return }
        let origin = frames[beganAt].centroid.y
        for (index, event) in list {
            if case .changed(_, let progress) = event {
                XCTAssertEqual(progress, (frames[index].centroid.y - origin) * 115 / 60, accuracy: 1e-9, "frame \(index)")
            }
        }
        guard case .changed(_, let last)? = list.last?.event else { return XCTFail("no changed") }
        XCTAssertEqual(last, (frames.last!.centroid.y - origin) * 115 / 60, accuracy: 1e-9)
        XCTAssertGreaterThan(last, 0.5)

        // Down is negative; horizontal counts x, right positive, in the device's width.
        let down = events(arbiter([slide(4, .vertical)], device: device), moving(4, dx: 0, dy: -0.5, lift: false))
        XCTAssertLessThan(down.compactMap { if case .changed(_, let p) = $0.event { return p } else { return nil } }.last ?? 0, -0.5)
        let right = moving(4, dx: 0.5, dy: 0, lift: false)
        let sideways = events(arbiter([slide(4, .horizontal)], device: device), right)
        guard let start = firstBegan(sideways)?.index, case .changed(_, let progress)? = sideways.last?.event else { return XCTFail() }
        XCTAssertEqual(progress, (right.last!.centroid.x - right[start].centroid.x) * 160 / 60, accuracy: 1e-9)

        // After the start: sideways drift and a spread that changes are ignored.
        var drift: [TouchFrame] = moving(3, dx: 0, dy: 0.3, lift: false)
        for step in 1...10 {
            let f = Double(step) / 10
            // The fingers spread out by half and drift sideways while the centre goes on up.
            let touches = (0..<3).map { TouchPoint(id: $0, x: 0.45 + Double($0) * 0.04 * (1 + f) - 0.06 + 0.2 * f, y: 0.8 + 0.2 * f) }
            drift.append(TouchFrame(timestamp: 0.2 + Double(step) * 0.015, touches: touches))
        }
        let drifted = events(arbiter([slide(3, .vertical)], device: device), drift)
        XCTAssertEqual(drifted.filter { if case .ended = $0.event { return true } else { return false } }.count, 0, "still going")
        guard case .changed(_, let end)? = drifted.last?.event, let driftStart = firstBegan(drifted)?.index else { return XCTFail() }
        XCTAssertEqual(end, (drift.last!.centroid.y - drift[driftStart].centroid.y) * 115 / 60, accuracy: 1e-9,
                       "the centre's y alone counts: not the sideways drift, not the spread")

        // invertY: y grows downwards on such a device.
        var flipped = settings
        flipped.invertY = true
        let inverted = events(arbiter([slide(3, .vertical)], device: device, settings: flipped), moving(3, dx: 0, dy: -0.5, lift: false))
        guard case .changed(_, let up)? = inverted.last?.event else { return XCTFail() }
        XCTAssertGreaterThan(up, 0.5)
    }

    // MARK: - Every way it ends, and why

    private func under(_ fingers: Int = 3) -> (GestureArbiter, [TouchFrame]) {
        let a = arbiter([slide(fingers, .vertical)], device: Self.magicTrackpad)
        let frames = moving(fingers, dx: 0, dy: 0.4, lift: false)
        _ = events(a, frames)
        XCTAssertTrue(a.isContinuing)
        return (a, frames)
    }

    func testTheLastFingersLeavingEndsItLifted() {
        let (a, _) = under()
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: [])), [.ended(slide(3, .vertical), reason: .lifted)])
        XCTAssertFalse(a.isContinuing)
    }

    func testTheFirstFingerLeavingEndsItLiftedOnce() {
        let (a, frames) = under()
        let two = Array(frames.last!.touches.prefix(2))
        let ended = a.processEvents(TouchFrame(timestamp: 1, touches: two))
        XCTAssertEqual(ended, [.ended(slide(3, .vertical), reason: .lifted)], "fingers rarely leave together: the first lift ends it")
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: Array(two.prefix(1)))), [], "nothing more")
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.02, touches: [])), [], "not even at the last lift")
    }

    func testAFingerLandingInterruptsIt() {
        let (a, frames) = under()
        let more = frames.last!.touches + [TouchPoint(id: 9, x: 0.9, y: 0.2)]
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: more)), [.ended(slide(3, .vertical), reason: .interrupted)])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: more)), [])
    }

    /// One finger lifts and another lands between two frames: the count is the same, but the centre jumps, and the
    /// level would jump with it. Over, like the edge slide whose finger is another one.
    func testAFingerReplacedBetweenTwoFramesInterruptsIt() {
        let (a, frames) = under()
        var other = frames.last!.touches
        other[0] = TouchPoint(id: 9, x: 0.9, y: 0.9)
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: other)), [.ended(slide(3, .vertical), reason: .interrupted)])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: other)), [])
    }

    func testResetReconfigureAndCloseInterruptIt() {
        var (a, _) = under()
        XCTAssertEqual(a.reset(), [.ended(slide(3, .vertical), reason: .interrupted)])
        XCTAssertEqual(a.reset(), [])
        (a, _) = under()
        XCTAssertEqual(a.configure(activeTriggers: [slide(3, .vertical)], settings: settings), [.ended(slide(3, .vertical), reason: .interrupted)])
        (a, _) = under()
        XCTAssertEqual(a.close(), [.ended(slide(3, .vertical), reason: .interrupted)])
    }

    func testTimeGoingBackwardsInterruptsIt() {
        let (a, frames) = under()
        let back = a.processEvents(TouchFrame(timestamp: 0.0001, touches: frames.last!.touches))
        XCTAssertEqual(back, [.ended(slide(3, .vertical), reason: .interrupted)])
    }

    func testAGoneDeviceInterruptsItsSlideOnly() {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: [slide(3, .vertical)], settings: settings)
        let other = TouchDevice(id: 8, kind: .builtInTrackpad, width: 120, height: 75)
        sessions.setDevices([Self.magicTrackpad, other])
        var list: [GestureEvent] = []
        for var frame in moving(3, dx: 0, dy: 0.4, lift: false) {
            frame.device = Self.magicTrackpad.id
            list += sessions.processEvents(frame) { _ in true }
        }
        XCTAssertTrue(list.contains { if case .began = $0 { return true } else { return false } })
        let ended = sessions.setDevices([other])
        XCTAssertEqual(ended.map(\.device), [Self.magicTrackpad.id])
        XCTAssertEqual(ended.map(\.event), [.ended(slide(3, .vertical), reason: .interrupted)])
    }

    /// The edge slide keeps its end reasons: a lift is `.lifted`, a second finger `.interrupted`.
    func testEdgeSlidesSayWhyToo() {
        let left = Trigger.trackpadEdgeSlide(edge: .left)
        func line(_ count: Int) -> [TouchFrame] {
            (0..<count).map { TouchFrame(timestamp: Double($0) * 0.01, touches: [TouchPoint(id: 1, x: 0.02, y: 0.2 + Double($0) * 0.02)]) }
        }
        let a = arbiter([left])
        let lifted = events(a, line(30) + [TouchFrame(timestamp: 0.5, touches: [])])
        XCTAssertEqual(lifted.last?.event, .ended(left, reason: .lifted))
        let b = arbiter([left])
        var frames = line(30)
        frames.append(TouchFrame(timestamp: 0.4, touches: [TouchPoint(id: 1, x: 0.02, y: 0.9), TouchPoint(id: 2, x: 0.5, y: 0.5)]))
        XCTAssertEqual(events(b, frames).last?.event, .ended(left, reason: .interrupted))
    }

    // MARK: - Format

    func testJSONRoundTripsAndIsLenient() throws {
        let json = #"{"trackpadSlide":{"fingers":3,"axis":"vertical"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), slide(3, .vertical))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(slide(5, .horizontal)), as: UTF8.self),
                       #"{"trackpadSlide":{"axis":"horizontal","fingers":5}}"#)
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadSlide":{"fingers":3,"axis":"diagonal"}}"#.utf8)))
        // Inside a rule file: an older Dexterity cannot read the trigger and keeps the rule unread (ADR-0030);
        // this one reads it back.
        let rule = Rule(name: "Volume", trigger: slide(3, .vertical), actions: [.adjustLevel(level: .volume)])
        let data = try JSONEncoder().encode(rule)
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: data), rule)
        XCTAssertEqual(ConfigSchema.currentVersion, 1, "new cases only: no schema bump")
    }

    func testIsContinuousAndHoldsThePointerOnlyForTheEdgeSlide() {
        XCTAssertTrue(slide(3, .vertical).isContinuous)
        XCTAssertFalse(slide(3, .vertical).holdsPointer)
        XCTAssertTrue(Trigger.trackpadEdgeSlide(edge: .left).holdsPointer)
        XCTAssertFalse(swipe(3, .up).isContinuous)
        let good = Rule(name: "v", trigger: slide(4, .horizontal), actions: [.adjustLevel(level: .brightness)])
        XCTAssertTrue(good.isWellFormed)
        XCTAssertEqual(good.followedLevel, .brightness)
        XCTAssertFalse(Rule(name: "x", trigger: slide(4, .horizontal), actions: [.hideFrontApp]).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: slide(4, .horizontal), actions: []).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: swipe(4, .up), actions: [.adjustLevel(level: .volume)]).isWellFormed)
        let index = RuleIndex(rules: [good, Rule(name: "x", trigger: slide(5, .vertical), actions: [.hideFrontApp])], excludedApps: [])
        XCTAssertEqual(index.activeTriggers, [slide(4, .horizontal)], "a rule that is not well formed arms nothing")
        XCTAssertEqual(index.match(slide(4, .horizontal), frontBundleID: nil)?.name, "v")
    }

    /// Edge-slide rules read, write and fingerprint exactly as before (ADR-0034, the pinned v1 encoding); a slide
    /// encodes to atoms no older rule had.
    func testFingerprintsOfEdgeSlidesAreUnchangedAndASlideHasItsOwn() {
        func encoding(_ trigger: Trigger, _ action: Action) -> String {
            String(decoding: RuleFingerprint.canonicalEncoding(of: Rule(name: "n", trigger: trigger, actions: [action])), as: UTF8.self)
        }
        let left = Rule(name: "n", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .brightness)])
        let right = Rule(name: "n", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(encoding(left.trigger, left.actions[0]),
                       "14:dexterity-rule1:17:trigger17:trackpadEdgeSlide4:left10:onlyInApps1:010:exceptApps1:07:actions1:111:adjustLevel10:brightness16:allowExternalRun5:false")
        XCTAssertEqual(left.fingerprint.value, "v1:f99a0cad44d2ba8ee377ce45b659987abf94461aa94807568a59ce81c1bb078f")
        XCTAssertEqual(right.fingerprint.value, "v1:af540b18046c95847a8187da3825efa4612f3108743c05222bfc112be631fb8a")
        let volume = Rule(name: "n", trigger: slide(3, .vertical), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(encoding(volume.trigger, volume.actions[0]),
                       "14:dexterity-rule1:17:trigger13:trackpadSlide1:38:vertical10:onlyInApps1:010:exceptApps1:07:actions1:111:adjustLevel6:volume16:allowExternalRun5:false")
        XCTAssertEqual(volume.fingerprint.value, "v1:2c71170bfb935f4e84d0ab496ad0e4cf29c4da1b6534fa23b47a231e31fd9df5")
        var other = volume
        other.trigger = slide(3, .horizontal)
        var more = volume
        more.trigger = slide(4, .vertical)
        XCTAssertEqual(Set([volume.fingerprint, other.fingerprint, more.fingerprint, left.fingerprint]).count, 4)
        XCTAssertFalse(volume.needsApproval, "a level runs no code")
    }

    func testContinuousSettings() {
        let s = ContinuousSettings()
        XCTAssertEqual(s.slideGeometry(for: Self.magicTrackpad).fullRange, 60)
        XCTAssertEqual(s.slideGeometry(for: Self.magicTrackpad).scaleY, 115)
        XCTAssertTrue(s.slideGeometry(for: Self.magicTrackpad).inMillimetres)
        XCTAssertFalse(s.slideGeometry(for: nil).inMillimetres)
        XCTAssertEqual(s.slideGeometry(for: nil).fullRange, 0.6)
        XCTAssertEqual(EdgeSlideSettings().fullRangeMM, 60, "the edge slide's own travel is untouched")
    }

    // MARK: - The Rules window: drafts, warnings, macOS's gestures

    func testAChosenSlideGetsAdjustVolumeAndProblemsAreOneSentenceEach() {
        var draft = RuleDraft()
        draft.setTrigger(slide(3, .vertical))
        XCTAssertEqual(draft.actions.map(\.action), [.adjustLevel(level: .volume)], "the default action")
        XCTAssertEqual(draft.actions[0].action.title, "Adjust volume")
        XCTAssertTrue(draft.problems.isEmpty)
        XCTAssertEqual(draft.rule?.trigger, slide(3, .vertical))
        // Other actions keep what they are: chosen later, they are a problem, not replaced.
        var mixed = RuleDraft(actions: [DraftAction(action: .hideFrontApp)])
        mixed.setTrigger(slide(4, .horizontal))
        XCTAssertEqual(mixed.actions.map(\.action), [.hideFrontApp])
        XCTAssertEqual(mixed.problems, [.continuousNeedsOneLevel])
        XCTAssertEqual(DraftProblem.continuousNeedsOneLevel.message, "A gesture that follows the fingers needs exactly one action: Adjust level or Switch windows.")
        XCTAssertEqual(DraftProblem.levelNeedsContinuousTrigger.message, "Adjust level and Switch windows work only with a gesture that follows the fingers.")
        var swipe = RuleDraft()
        swipe.setTrigger(self.swipe(3, .up))
        swipe.addAction(.adjustLevel)
        XCTAssertEqual(swipe.problems, [.levelNeedsContinuousTrigger])
        // An edge slide keeps its own default.
        var edge = RuleDraft()
        edge.setTrigger(.trackpadEdgeSlide(edge: .left))
        XCTAssertEqual(edge.actions.map(\.action), [.adjustLevel(level: .brightness)])
    }

    func testTheSlideListEntryIsMarkedAndSitsWithTheSwipes() {
        for trigger in TriggerCatalog.slideTriggers {
            let entry = TriggerCatalog.entry(for: trigger)
            XCTAssertEqual(entry.group, .swipe)
            XCTAssertTrue(entry.followsFingers)
            XCTAssertFalse(entry.symbol.isEmpty)
        }
        XCTAssertFalse(TriggerCatalog.entry(for: swipe(3, .up)).followsFingers)
        XCTAssertTrue(TriggerCatalog.entry(for: .trackpadEdgeSlide(edge: .left)).followsFingers)
        XCTAssertEqual(slide(3, .vertical).title, "3-finger slide up and down")
        XCTAssertEqual(slide(5, .horizontal).title, "5-finger slide left and right")
        XCTAssertEqual(Loc.$override.withValue("de") { self.slide(3, .vertical).title }, "Schieben mit 3 Fingern nach oben und unten")
        XCTAssertEqual(Loc.$override.withValue("ru") { self.slide(1 + 3, .horizontal).title }, "Скольжение 4 пальцами влево и вправо")
    }

    /// A slide takes the fingers of macOS's swipes of its count, both ways along its axis, and of three-finger drag.
    func testMacOSGesturesAreWarnedAboutLikeTheirTwins() {
        let uses = [SystemGestureUse(.missionControl, swipe(3, .up)), SystemGestureUse(.appExpose, swipe(3, .down)),
                    SystemGestureUse(.switchSpaces, swipe(4, .left)), SystemGestureUse(.switchSpaces, swipe(4, .right)),
                    SystemGestureUse(.threeFingerDrag, swipe(3, .left))]
        XCTAssertEqual(SystemGestureMap.gestures(using: slide(3, .vertical), in: uses), [.missionControl, .appExpose])
        XCTAssertEqual(SystemGestureMap.gestures(using: slide(3, .horizontal), in: uses), [.threeFingerDrag])
        XCTAssertEqual(SystemGestureMap.gestures(using: slide(4, .horizontal), in: uses), [.switchSpaces])
        XCTAssertEqual(SystemGestureMap.gestures(using: slide(4, .vertical), in: uses), [])
        XCTAssertEqual(SystemGestureMap.gestures(using: slide(5, .vertical), in: uses), [], "macOS has no five-finger swipe setting")
        var draft = RuleDraft()
        draft.setTrigger(slide(3, .vertical))
        let warnings = RuleWarnings.check(draft, against: [], systemGestures: uses)
        XCTAssertEqual(warnings, [.systemGesture(.missionControl), .systemGesture(.appExpose)])
    }

    /// A slide and a swipe on the same fingers and axis, in apps that overlap: both rules are warned, each naming the
    /// other (ADR-0044); other axes, counts, off rules and disjoint apps are not.
    func testASlideAndItsSwipeWarnEachOther() {
        let slideRule = Rule(name: "Volume", trigger: slide(3, .vertical), actions: [.adjustLevel(level: .volume)])
        let swipeRule = Rule(name: "Mission", trigger: swipe(3, .up), actions: [.hideFrontApp])
        var drafting = RuleDraft(rule: slideRule)
        XCTAssertEqual(RuleWarnings.check(drafting, against: [slideRule, swipeRule]),
                       [.followedInstead(ruleID: swipeRule.id, ruleName: "Mission", draftIsTheSlide: true)])
        XCTAssertEqual(RuleWarnings.check(RuleDraft(rule: swipeRule), against: [slideRule, swipeRule]),
                       [.followedInstead(ruleID: slideRule.id, ruleName: "Volume", draftIsTheSlide: false)])
        let down = Rule(name: "Down", trigger: swipe(3, .down), actions: [.hideFrontApp])
        let sideways = Rule(name: "Side", trigger: swipe(3, .left), actions: [.hideFrontApp])
        let four = Rule(name: "Four", trigger: swipe(4, .up), actions: [.hideFrontApp])
        let diagonal = Rule(name: "Diag", trigger: swipe(3, .upLeft), actions: [.hideFrontApp])
        XCTAssertEqual(RuleWarnings.check(drafting, against: [down, sideways, four, diagonal]).count, 1, "only the swipe down is on its axis")
        var off = swipeRule
        off.enabled = false
        XCTAssertTrue(RuleWarnings.check(drafting, against: [off]).isEmpty, "a rule that is off takes nothing")
        var elsewhere = swipeRule
        elsewhere.onlyInApps = ["com.apple.Safari"]
        drafting.scope = .onlyIn
        drafting.apps = ["com.apple.Notes"]
        XCTAssertTrue(RuleWarnings.check(drafting, against: [elsewhere]).isEmpty, "other apps")
        drafting.apps = ["com.apple.Safari"]
        XCTAssertEqual(RuleWarnings.check(drafting, against: [elsewhere]).count, 1)
        XCTAssertEqual(RuleWarning.followedInstead(ruleID: UUID(), ruleName: "Mission", draftIsTheSlide: true).message,
                       "Where this rule works, the swipe rule “Mission” never runs: the slide takes the same fingers.")
        XCTAssertEqual(RuleWarning.followedInstead(ruleID: UUID(), ruleName: "Volume", draftIsTheSlide: false).message,
                       "Where the slide rule “Volume” works, this swipe never runs: the slide takes the same fingers.")
    }

    // MARK: - The Touch Visualizer

    func testTheCheckArmsASlideOnlyWhereARuleHasIt() {
        XCTAssertFalse(TouchDiagnostics.checkedTriggers(for: []).contains { $0.isSlide })
        let armed = TouchDiagnostics.checkedTriggers(for: [slide(4, .horizontal)])
        XCTAssertEqual(armed.filter { $0.isSlide }, [slide(4, .horizontal)])
        XCTAssertEqual(GestureKind(slide(4, .horizontal)), .slide(fingers: 4))
        XCTAssertEqual(GestureKind.slide(fingers: 4).fingers, 4)
        XCTAssertEqual(GestureKind.slide(fingers: 4).title, "4-finger slide")
    }

    func testASlideTheEngineRefusedIsExplained() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [slide(3, .vertical), swipe(3, .up)], settings: settings)
        var last: TouchVisualizerUpdate?
        for (index, frame) in moving(3, dx: 0, dy: 0.4).enumerated() {
            var real = TouchDiagnostics.Real()
            // The engine said no when the slide would begin: its swipe fired instead.
            if index == 3 {
                real.refused = (slide(3, .vertical), .slideNotStarted)
                real.fired = (swipe(3, .up), .ran(rule: "Mission"))
            }
            last = diagnostics.observe(frame, real: real)
        }
        XCTAssertEqual(last?.latest?.verdict, .handled(swipe(3, .up), .ran(rule: "Mission")))
        XCTAssertEqual(FireOutcome.slideNotStarted.ran, false)
        XCTAssertEqual(TouchVerdict.handled(slide(3, .vertical), .slideNotStarted).headline,
                       "3-finger slide up and down: recognized, but another gesture that follows the fingers was under way.")
        XCTAssertEqual(SlideReadout(trigger: slide(3, .vertical), progress: 0.256).sentence,
                       "3-finger slide up and down: 26 % of the full range so far.")
        XCTAssertEqual(SlideReadout(trigger: slide(3, .vertical), progress: -1.5, ended: .lifted).sentence,
                       "3-finger slide up and down: ended when the fingers lifted, at -150 % of the full range.")
        XCTAssertEqual(Loc.$override.withValue("de") { SlideReadout(trigger: self.slide(3, .vertical), progress: 0.5, ended: .interrupted).sentence },
                       "Schieben mit 3 Fingern nach oben und unten: unterbrochen (ein Finger wurde aufgesetzt oder die Geste wurde gestoppt), bei 50 % des vollen Bereichs.")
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

    /// The events of a recording, with the index of the frame, as `TouchRecording.replay` feeds them.
    private func replayEvents(_ recording: TouchRecording, _ triggers: Set<Trigger>, accept: Bool = true,
                              device: TouchDevice? = nil) -> [(index: Int, event: GestureEvent)] {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: triggers, settings: settings)
        var frames = recording.frames
        if let device {
            sessions.setDevices([device])
            frames = frames.map { var f = $0; f.device = device.id; return f }
        } else {
            let described = Dictionary((recording.header.devices ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            sessions.setDevices(Set(frames.compactMap(\.device)).sorted().map { described[$0] ?? TouchDevice(id: $0, kind: .unknown) })
        }
        var list: [(Int, GestureEvent)] = []
        for (index, frame) in frames.enumerated() {
            for event in sessions.processEvents(frame, shouldBegin: { _ in accept }) { list.append((index, event)) }
        }
        if let last = frames.last, !last.touches.isEmpty {
            for event in sessions.processEvents(TouchFrame(timestamp: last.timestamp + 0.01, touches: [], device: last.device),
                                                shouldBegin: { _ in accept }) { list.append((frames.count, event)) }
        }
        return list
    }

    private static func straightSwipe(_ trigger: Trigger?) -> (fingers: Int, direction: SwipeDirection)? {
        guard case .trackpadSwipe(let fingers, let direction)? = trigger, !direction.isDiagonal else { return nil }
        return (fingers, direction)
    }

    private static let everySlide: Set<Trigger> = {
        var all = Set<Trigger>()
        for fingers in 3...5 { for axis in SlideAxis.allCases { all.insert(.trackpadSlide(fingers: fingers, axis: axis)) } }
        return all
    }()

    private static func axis(of direction: SwipeDirection) -> SlideAxis {
        direction == .up || direction == .down ? .vertical : .horizontal
    }

    /// Every real 3-5 finger straight swipe: with the slide of its count and axis armed and accepted, it begins that
    /// slide, on the frame its swipe fires, and fires nothing; with the slide refused, it fires its own swipe on that
    /// frame; with the other axis armed, nothing begins. Alone and with every slide armed, on the recording's own
    /// device and as each kind of trackpad.
    func testEveryRealStraightSwipeBeginsItsSlideAndFiresItsSwipeWhenRefused() throws {
        var checked = 0
        for (name, recording) in try fixtures() {
            guard let (fingers, direction) = Self.straightSwipe(recording.header.expected) else { continue }
            let swipe = Trigger.trackpadSwipe(fingers: fingers, direction: direction)
            let own = slide(fingers, Self.axis(of: direction))
            let other = slide(fingers, Self.axis(of: direction) == .vertical ? .horizontal : .vertical)
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let label = "\(name) \(device.map { "\($0.kind)" } ?? "as recorded")"
                let swiped = firstFired(replayEvents(recording, [swipe], device: device))
                XCTAssertEqual(swiped?.trigger, swipe, label)
                for armed in [[own], [own, swipe], Array(Self.everySlide) + [swipe]] as [[Trigger]] {
                    let accepted = replayEvents(recording, Set(armed), device: device)
                    XCTAssertEqual(firstBegan(accepted)?.trigger, own, "\(label), \(armed.count) armed")
                    XCTAssertEqual(firstBegan(accepted)?.index, swiped?.index, "\(label): on the frame its swipe fires")
                    XCTAssertEqual(accepted.filter { if case .began = $0.event { return true } else { return false } }.count, 1, label)
                    XCTAssertNil(firstFired(accepted), "\(label): a slide that began takes its swipe")
                    XCTAssertEqual(accepted.filter { if case .ended = $0.event { return true } else { return false } }.count, 1, "\(label): ended once")
                    guard case .ended(_, let reason)? = accepted.last?.event else { XCTFail("\(label): no end"); continue }
                    XCTAssertEqual(reason, .lifted, "\(label): the fingers lifted")
                    if armed.contains(swipe) {
                        let refused = replayEvents(recording, Set(armed), accept: false, device: device)
                        XCTAssertNil(firstBegan(refused), label)
                        XCTAssertEqual(firstFired(refused)?.trigger, swipe, "\(label): refused, its swipe fires")
                        XCTAssertEqual(firstFired(refused)?.index, swiped?.index, "\(label): on the same frame")
                    }
                }
                XCTAssertNil(firstBegan(replayEvents(recording, [other], device: device)), "\(label): the other axis")
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 3 * 30, "3-finger and 4-finger swipes of all four directions are among the fixtures")
    }

    /// With every slide armed and nothing else, no tap, scroll, rest, hold, pinch, small twist or pointing begins
    /// one. A real swipe (straight or diagonal, with no diagonal armed a diagonal is a straight swipe too) is the
    /// only thing that may; a rotation of 3-5 fingers moves its centre and may be one as well (see the next test).
    func testNothingButASwipeBeginsASlide() throws {
        var swipes = 0
        for (name, recording) in try fixtures() {
            let expected = recording.header.expected
            if case .trackpadRotate? = expected { continue }
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let began = firstBegan(replayEvents(recording, Self.everySlide, device: device))
                if case .trackpadSwipe? = expected {
                    // Real swipes with the four sectors: every one begins a slide of its count (the axis follows its direction).
                    XCTAssertNotNil(began, "\(name) \(String(describing: device?.kind))")
                    swipes += 1
                } else {
                    XCTAssertNil(began, "\(name) \(String(describing: device?.kind)): \(String(describing: expected)) must not begin a slide")
                }
            }
        }
        XCTAssertGreaterThan(swipes, 100)
    }

    /// With a diagonal armed for the count, the real diagonals (21°-45° off straight) begin no slide and the real
    /// straight swipes (at most 15° off) still do.
    func testRealDiagonalsBeginNoSlideWhileTheirDiagonalIsArmed() throws {
        var diagonals = 0
        for (name, recording) in try fixtures() {
            guard case .trackpadSwipe(let fingers, let direction)? = recording.header.expected else { continue }
            let armed = Self.everySlide.union(SwipeDirection.diagonals.map { Trigger.trackpadSwipe(fingers: fingers, direction: $0) })
            let device = Self.magicTrackpad
            guard !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) else { continue }
            let began = firstBegan(replayEvents(recording, armed, device: device))
            if direction.isDiagonal {
                XCTAssertNil(began, "\(name): a diagonal")
                diagonals += 1
            } else {
                XCTAssertNotNil(began, "\(name): a straight swipe stays within 18° of straight")
            }
        }
        XCTAssertGreaterThan(diagonals, 15)
    }

    /// Rotations with 3-5 fingers move their centre: with no rotation armed, as the swipe tests already document, they
    /// can be a swipe, and so a slide. With the rotation armed, it is recognized first (priority 12 against 19) and no
    /// slide begins; every number is printed so the ADR can quote it.
    func testRotationsOf3To5FingersWithAndWithoutTheirRotationArmed() throws {
        var rows: [String] = []
        for (name, recording) in try fixtures() {
            guard case .trackpadRotate(let fingers, _)? = recording.header.expected, fingers >= 3 else { continue }
            let rotations = Set(RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: fingers, direction: $0) })
            let plain = firstBegan(replayEvents(recording, Self.everySlide))
            rows.append("\(name): slides alone \(plain.map { "began \($0.trigger) at frame \($0.index)" } ?? "none")")
            let with = replayEvents(recording, Self.everySlide.union(rotations))
            XCTAssertNil(firstBegan(with), "\(name): the armed rotation takes the touch")
            XCTAssertEqual(with.compactMap { $0.event.firedTrigger }, [recording.header.expected!], "\(name): fires its rotation")
        }
        XCTAssertEqual(rows.count, 9)
        print("SLIDE vs ROTATION (3-5 fingers):\n" + rows.joined(separator: "\n"))
    }
}
