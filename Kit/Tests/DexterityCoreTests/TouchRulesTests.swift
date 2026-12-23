import XCTest
@testable import DexterityCore

/// A rule that does not apply now takes no touch (#132, GestureArbiter rule 16). The oracle is the sentence itself: a
/// session armed with every trigger, told which rules apply, reports exactly what a session armed with only those
/// reports, event for event. Every real recording, random armed sets and random sets of applying rules; seeded, so a
/// failure names its own reproduction (`TOUCH_RULES_SEED`).
final class TouchRulesTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func chance(_ p: Double) -> Bool { Double(next() % 1000) < p * 1000 }
    }

    private static let front = "test.front"
    private static let context: RuleContext = {
        var values = VariableValues()
        values.set("on", to: "on")
        return RuleContext(frontBundleID: front, variables: values)
    }()

    /// The rules of `armed`: those in `live` apply in `context`, each other one does not, for one of three reasons.
    private func rules(_ armed: [Trigger], live: Set<Trigger>, _ random: inout Seeded,
                       changes: ContextChanges? = nil) -> TouchRules {
        let list = armed.map { trigger -> Rule in
            let actions: [Action] = trigger.isContinuous ? [.adjustLevel(level: .volume)] : [.hideFrontApp]
            var rule = Rule(name: "r", trigger: trigger, actions: actions)
            if live.contains(trigger) {
                if random.chance(0.3) { rule.conditions = [RuleCondition(variable: "on")] }
                if random.chance(0.2) { rule.onlyInApps = [Self.front] }
            } else {
                switch random.next() % 3 {
                case 0: rule.conditions = [RuleCondition(variable: "off")]
                case 1: rule.onlyInApps = ["other.app"]
                default: rule.exceptApps = [Self.front]
                }
            }
            return rule
        }
        return TouchRules(index: RuleIndex(rules: list, excludedApps: []), context: Self.context, changes: changes,
                          generation: changes?.value ?? 0)
    }

    /// Every trackpad gesture the recordings are replayed with, and zoned taps of every precision.
    private func universe(for expected: Trigger?) -> Set<Trigger> {
        var all = SensitivityFixtureTests.withContinuous(for: expected)
        for n in [1, 2, 3, 4] {
            all.insert(.trackpadTap(fingers: n))
            all.insert(.trackpadDoubleTap(fingers: n))
            for zone in [TapZone.upper, .lower, .topLeft, .bottomRight, .leftEdge, .topLeftCorner] {
                all.insert(.trackpadTap(fingers: n, zone: zone))
                all.insert(.trackpadDoubleTap(fingers: n, zone: zone))
            }
        }
        if let expected { all.insert(expected) }
        return all
    }

    private func fixtures() throws -> [(name: String, recording: TouchRecording)] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ($0.lastPathComponent, try TouchRecording.decode(String(contentsOf: $0, encoding: .utf8))) }
    }

    /// As if recorded live (phases, the button), twice with a short gap (a second tap), on `device`.
    private func stream(_ recording: TouchRecording, device: TouchDevice?) -> [TouchFrame] {
        var once = recording.frames.map { frame in
            var f = frame
            f.device = device?.id
            f.touches = f.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t }
            if !f.touches.isEmpty { f.pressed = f.pressed ?? false }
            return f
        }
        if let last = once.last, !last.touches.isEmpty {
            once.append(TouchFrame(timestamp: last.timestamp + 0.01, touches: [], device: device?.id))
        }
        let length = (once.last?.timestamp ?? 0) + 0.1
        let twice = once + once.map { var f = $0; f.timestamp += length; return f }
        return twice
    }

    /// One session with its timers: what it reports, without the timers' numbers (they count per session).
    private struct Run {
        let sessions: TouchSessions
        var holdDue: Int?
        var waits: Int?

        init(_ sessions: TouchSessions) { self.sessions = sessions }

        mutating func take(_ events: [GestureEvent]) -> [GestureEvent] {
            events.map { event in
                switch event {
                case .waiting(let trigger, let token, let after):
                    waits = token
                    return .waiting(trigger, token: 0, after: after)
                case .holding(let trigger, let token, let after):
                    holdDue = token
                    return .holding(trigger, token: 0, after: after)
                default: return event
                }
            }
        }
    }

    func testRulesThatDoNotApplyChangeNothingAboutAnyRecording() throws {
        let seed = ProcessInfo.processInfo.environment["TOUCH_RULES_SEED"].flatMap(UInt64.init) ?? 132
        var random = Seeded(state: seed)
        let all = try fixtures()
        XCTAssertGreaterThan(all.count, 200)
        var compared = 0, mattered = 0, events = 0, built = 0
        // Each group: one armed set and more combinations of applying rules than the arbiter keeps, through one
        // long-lived session, so the kept sets are used again, thrown away and built again.
        // Eight passes over every recording: each on the three kinds of device in turn and at four densities of rules.
        let passes = 8, perPass = 24, groups = passes * perPass
        for group in 0..<groups {
            let pass = group / perPass
            let device: TouchDevice? = [nil, RestTests.magicTrackpad, RestTests.builtIn][(pass + group) % 3]
            var settings = GestureSettings()
            settings.palmRejection = group % 4 == 3 ? .normal : .off
            let files = all.indices.filter { $0 % perPass == group % perPass }.map { all[$0] }
                .filter { device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains($0.name) }
            var everything = Set<Trigger>()
            for file in files { everything.formUnion(universe(for: file.recording.header.expected)) }
            let density = [0.9, 0.5, 0.2, 0.06][pass % 4]
            var armed = everything.sorted { "\($0)" < "\($1)" }.filter { _ in random.chance(density) }
            for file in files { if let expected = file.recording.header.expected, !armed.contains(expected) { armed.append(expected) } }
            let pool = (0..<(GestureArbiter.maxKeptSets + 4)).map { index -> (live: Set<Trigger>, rules: TouchRules) in
                let share = [0.95, 0.7, 0.4, 0.1][index % 4]
                let live = index == 0 ? Set(armed) : Set(armed.filter { _ in random.chance(share) })
                return (live, rules(armed, live: live, &random))
            }
            let long = TouchSessions(settings: settings)
            long.configure(activeTriggers: Set(armed), settings: settings)
            if let device { long.setDevices([device]) }
            var clock = 0.0
            for file in files {
                for round in 0..<3 {
                    // Mostly a few combinations again and again (kept sets), sometimes any of them (built anew).
                    let entry = pool[Int(random.next() % UInt64(random.chance(0.7) ? 4 : pool.count))]
                    let plain = TouchSessions(settings: settings)
                    plain.configure(activeTriggers: entry.live, settings: settings)
                    if let device { plain.setDevices([device]) }
                    var one = Run(long), two = Run(plain)
                    var fired: [GestureEvent] = []
                    for var frame in stream(file.recording, device: device) {
                        frame.timestamp += clock
                        let got = one.take(long.processEvents(frame, shouldBegin: { _ in true }, rules: { entry.rules }))
                        let wanted = two.take(plain.processEvents(frame, shouldBegin: { _ in true }))
                        XCTAssertEqual(got, wanted, "seed \(seed), \(file.name), group \(group), round \(round), at \(frame.timestamp - clock)")
                        if got != wanted { return }
                        fired += got
                        // A timer that runs out between frames.
                        if one.holdDue != nil, random.chance(0.1) {
                            let a = long.holdTimeUp(device: device?.id, token: one.holdDue ?? 0)
                            let b = plain.holdTimeUp(device: device?.id, token: two.holdDue ?? 0)
                            XCTAssertEqual(a, b, "seed \(seed), \(file.name), group \(group), round \(round): the hold's timer")
                            fired += a
                        }
                    }
                    let a = long.expireWaitingTaps().map(\.event), b = plain.expireWaitingTaps().map(\.event)
                    XCTAssertEqual(a, b, "seed \(seed), \(file.name), group \(group), round \(round): the waiting tap")
                    fired += a
                    events += fired.count
                    compared += 1
                    if entry.live.count != armed.count {
                        let unfiltered = TouchSessions(settings: settings)
                        unfiltered.configure(activeTriggers: Set(armed), settings: settings)
                        if let device { unfiltered.setDevices([device]) }
                        // One round in three is enough to know the comparison is not empty.
                        if round == 0, unfiltered.replayed(stream(file.recording, device: device)) != fired.compactMap(\.firedTrigger) {
                            mattered += 1
                        }
                    }
                    long.reset()
                    clock += 100
                }
            }
            built += 1
        }
        print("touch rules: \(compared) comparisons, \(events) events, rules that do not apply mattered in \(mattered), seed \(seed)")
        XCTAssertEqual(built, groups)
        XCTAssertGreaterThan(compared, 5000)
        XCTAssertGreaterThan(events, 2500, "gestures were recognized, not only silence")
        XCTAssertGreaterThan(mattered, 200, "leaving rules in would have given another result")
    }

    // MARK: - The context changes while fingers are down

    private enum Family { case moving, anchored, anchoredLate }

    private func isMoving(_ trigger: Trigger) -> Bool {
        switch trigger {
        case .trackpadSwipe, .trackpadSlide, .trackpadPinch, .trackpadSpread, .trackpadRotate, .trackpadTurn: return true
        default: return false
        }
    }

    private func fingers(_ trigger: Trigger) -> Int? {
        switch trigger {
        case .trackpadSwipe(let fingers, _), .trackpadSlide(let fingers, _), .trackpadPinch(let fingers, _), .trackpadSpread(let fingers),
             .trackpadRotate(let fingers, _), .trackpadTurn(let fingers): return fingers
        default: return nil
        }
    }

    /// Rules change at a random frame of a recording. What measures movement must then report exactly what a fresh
    /// arbiter reports that has only the rules that apply from that frame on; what is about where and when the fingers
    /// landed must, early in a touch, be as if those rules had applied from its first frame, and later must never fire
    /// where such an arbiter would not. A touch decided before the change stays as it was.
    private func compareChanges(_ family: Family, seed: UInt64, rounds: Int) throws -> (compared: Int, mattered: Int) {
        var random = Seeded(state: seed)
        let settings = GestureSettings()
        var compared = 0, mattered = 0
        let all = try fixtures()
        for round in 0..<rounds {
            for (number, file) in all.enumerated() {
                let device: TouchDevice? = [nil, RestTests.magicTrackpad, RestTests.builtIn][(number + round) % 3]
                if device != nil, TouchRecordingTests.onlyOnItsOwnDevice.contains(file.name) { continue }
                let frames = Array(stream(file.recording, device: device).prefix { _ in true })
                let once = Array(frames.prefix(frames.count / 2))
                // A stale gap (rule 5) starts a fresh arbiter over where one under way does not.
                if zip(once, once.dropFirst()).contains(where: { $1.timestamp - $0.timestamp > 0.5 }) { continue }
                let down = once.indices.dropFirst().filter { !once[$0].touches.isEmpty }
                let early = down.filter { once[$0].timestamp - once[0].timestamp <= settings.tapMaxDuration }
                let choices: [Int]
                switch family {
                case .moving: choices = Array(down)
                case .anchored: choices = early
                case .anchoredLate: choices = down.filter { !early.contains($0) }
                }
                guard let at = choices.randomElement(using: &random) else { continue }
                let armed = universe(for: file.recording.header.expected).filter {
                    if family == .moving { return isMoving($0) }
                    // A tap beside resting fingers that is armed late rests from the change: it has its own test.
                    if family == .anchoredLate, case .trackpadTipTap = $0 { return false }
                    return !isMoving($0)
                }.sorted { "\($0)" < "\($1)" }.filter { _ in random.chance(0.6) }
                let first = Set(armed.filter { _ in random.chance(0.5) }), second = Set(armed.filter { _ in random.chance(0.5) })
                let changes = ContextChanges()
                var current = rules(armed, live: first, &random, changes: changes)
                func arbiter(_ triggers: Set<Trigger>) -> GestureArbiter {
                    let made = GestureArbiter(settings: settings, device: device)
                    made.configure(activeTriggers: triggers, settings: settings)
                    return made
                }
                // A movement for fewer fingers than the touch has had takes no part after the change.
                let most = once[..<at].map(\.touches.count).max() ?? 0
                let fresh = family == .moving ? second.filter { (fingers($0) ?? 0) >= most } : second
                let long = arbiter(Set(armed)), before = arbiter(first), after = arbiter(fresh)
                var tookOver = false, afterDecided = false
                for (index, frame) in once.enumerated() {
                    if index == at {
                        tookOver = !before.touchIsDecided && first != second
                        changes.note()
                        current = rules(armed, live: second, &random, changes: changes)
                    }
                    let got = plain(long.processEvents(frame, rules: { current }))
                    let old = index < at || !tookOver ? plain(before.processEvents(frame)) : []
                    let new = family != .moving || index >= at ? plain(after.processEvents(frame)) : []
                    let label = "seed \(seed), \(file.name), round \(round), frame \(index), change at \(at)"
                    if index < at || !tookOver {
                        XCTAssertEqual(got, old, label)
                        if got != old { return (compared, mattered) }
                    } else if family == .anchoredLate {
                        if !got.isEmpty, !afterDecided {
                            XCTAssertEqual(got, new, "\(label): late in a touch nothing fires earlier or anew")
                            if got != new { return (compared, mattered) }
                        }
                    } else if !afterDecided {
                        XCTAssertEqual(got, new, label)
                        if got != new { return (compared, mattered) }
                        if !got.isEmpty { mattered += 1 }
                    }
                    // What the second rules would have done before they applied is not done: from then on the touch
                    // that had them all along is no measure.
                    // Late, it may also decide the touch after the change with a gesture that rightly takes no part here.
                    if family != .moving, index < at || family == .anchoredLate, !new.isEmpty || after.touchIsDecided { afterDecided = true }
                }
                compared += 1
            }
        }
        return (compared, mattered)
    }

    private func plain(_ events: [GestureEvent]) -> [GestureEvent] {
        events.map { event in
            switch event {
            case .waiting(let trigger, _, let after): return .waiting(trigger, token: 0, after: after)
            case .holding(let trigger, _, let after): return .holding(trigger, token: 0, after: after)
            default: return event
            }
        }
    }

    private var seed: UInt64 { ProcessInfo.processInfo.environment["TOUCH_RULES_SEED"].flatMap(UInt64.init) ?? 132 }

    func testMovementStartsOverAtAChangeAsInAFreshSession() throws {
        let result = try compareChanges(.moving, seed: seed, rounds: 3)
        print("changes, moving: \(result)")
        XCTAssertGreaterThan(result.compared, 450)
        XCTAssertGreaterThan(result.mattered, 300)
    }

    func testAnEarlyChangeIsAsIfTheRulesHadAppliedFromTheStart() throws {
        let result = try compareChanges(.anchored, seed: seed, rounds: 3)
        print("changes, anchored early: \(result)")
        XCTAssertGreaterThan(result.compared, 450)
        XCTAssertGreaterThan(result.mattered, 50)
    }

    func testALateChangeMakesNothingFireEarlierOrAnew() throws {
        let result = try compareChanges(.anchoredLate, seed: seed, rounds: 3)
        print("changes, anchored late: \(result)")
        XCTAssertGreaterThan(result.compared, 250)
    }

    // MARK: - What a change keeps (rule 16)

    /// One arbiter whose rules change on demand: `always` apply all along, `later` only once `apply()` was called.
    private struct Changing {
        let arbiter: GestureArbiter
        let changes = ContextChanges()
        let index: RuleIndex
        var on = false
        var time = 0.0

        init(always: [Trigger], later: [Trigger]) {
            func rule(_ trigger: Trigger, _ conditions: [RuleCondition]) -> Rule {
                Rule(name: "r", trigger: trigger, actions: trigger.isContinuous ? [.adjustLevel(level: .volume)] : [.hideFrontApp],
                     conditions: conditions)
            }
            index = RuleIndex(rules: always.map { rule($0, []) } + later.map { rule($0, [RuleCondition(variable: "on")]) },
                              excludedApps: [])
            arbiter = GestureArbiter(settings: GestureSettings())
            arbiter.configure(activeTriggers: index.activeTriggers, settings: GestureSettings())
        }

        mutating func apply() {
            on = true
            changes.note()
        }

        mutating func frame(_ touches: [TouchPoint], after seconds: Double = 0.02, pressed: Bool? = nil) -> [GestureEvent] {
            time += seconds
            var values = VariableValues()
            if on { values.set("on", to: "on") }
            let rules = TouchRules(index: index, context: RuleContext(frontBundleID: nil, variables: values), changes: changes,
                                   generation: changes.value)
            return arbiter.processEvents(TouchFrame(timestamp: time, touches: touches, pressed: pressed), rules: { rules })
        }
    }

    private func hand(_ count: Int, x: Double = 0.4, dx: Double = 0) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0, x: x + Double($0) * 0.05 + dx, y: 0.5, phase: .touching) }
    }

    private func holdingAfter(_ events: [GestureEvent]) -> (token: Int, after: Double)? {
        for case .holding(_, let token, let after) in events { return (token, after) }
        return nil
    }

    func testWhatAGestureDidBeforeItsRulesAppliedDoesNotFire() {
        let edge = Trigger.trackpadEdgeSwipe(edge: .left)
        var state = Changing(always: [tap], later: [edge])
        var events: [GestureEvent] = []
        for step in 0...8 { events += state.frame(hand(2, x: 0.01, dx: Double(step) * 0.03)) }
        state.apply()
        events += state.frame(hand(2, x: 0.01, dx: 0.27))
        events += state.frame([])
        XCTAssertEqual(events, [], "the swipe in from the edge was made before its rule applied")
    }

    func testNothingIsReplayedOnceTheTouchIsOlderThanATapEvenWithoutFramesMeanwhile() {
        var state = Changing(always: [tap], later: [hold])
        _ = state.frame(hand(3))
        _ = state.frame(hand(3))
        state.apply()
        var events = state.frame(hand(3), after: 5)
        events += state.frame(hand(3), after: 1)
        XCTAssertEqual(events, [])
    }

    func testAClickAndAPauseBeforeTheChangeStillCount() {
        var clicked = Changing(always: [swipe], later: [tap])
        _ = clicked.frame(hand(4))
        clicked.arbiter.noteClick()
        clicked.apply()
        XCTAssertEqual(clicked.frame(hand(4)) + clicked.frame([]), [], "a touch that clicked is no tap")

        var paused = Changing(always: [swipe], later: [hold])
        _ = paused.frame(hand(3))
        paused.arbiter.interruptRests()
        paused.apply()
        var events = paused.frame(hand(3))
        events += paused.frame(hand(3), after: 1)
        XCTAssertEqual(events, [], "no hold out of a touch that rested through a pause")
    }

    /// The first touch after a pause (rule 5: a stale first frame, the button up), a click of that finger, and the app it
    /// brings to the front: the replay knows as well that the button went down under this finger.
    func testAClickAfterAStaleFirstFrameIsNoTapInTheAppItBringsToTheFront() {
        let tap = Trigger.trackpadTap(fingers: 1)
        let index = RuleIndex(rules: [Rule(name: "r", trigger: tap, onlyInApps: ["other.app"], actions: [.hideFrontApp])],
                              excludedApps: [])
        for clicks in [true, false] {
            let changes = ContextChanges()
            var app = Self.front
            let sessions = TouchSessions(settings: GestureSettings())
            sessions.configure(activeTriggers: [tap], settings: GestureSettings())
            var fired: [Trigger] = []
            func send(_ time: Double, pressed: Bool, down: Bool = true) {
                let finger = TouchPoint(id: 1, x: 0.4, y: 0.4, size: 0.5, phase: .touching)
                fired += sessions.processEvents(
                    TouchFrame(timestamp: time, touches: down ? [finger] : [], pressed: pressed), shouldBegin: { _ in true },
                    rules: { TouchRules(index: index, context: .front(app), changes: changes, generation: changes.value) })
                    .compactMap(\.firedTrigger)
            }
            send(1, pressed: false)
            send(100, pressed: clicks)
            send(100.03, pressed: clicks)
            app = "other.app"
            changes.note()
            send(100.06, pressed: clicks)
            send(100.09, pressed: false)
            send(100.1, pressed: false, down: false)
            XCTAssertEqual(fired, clicks ? [] : [tap], "clicks: \(clicks)")
        }
    }

    /// Three fingers move, one lifts, the rules change, the other two move on: no two-finger gesture. One finger that rested
    /// and is joined by a second makes one.
    func testFingersThatAreLeftOverMakeNoGestureOfFewerFingers() {
        let swipe2 = Trigger.trackpadSwipe(fingers: 2, direction: .right), other = Trigger.trackpadSwipe(fingers: 4, direction: .up)
        for (before, wanted) in [(3, []), (1, [GestureEvent.fired(swipe2)])] {
            var state = Changing(always: [other], later: [swipe2])
            var events: [GestureEvent] = []
            for step in 0..<20 { events += state.frame(hand(before, dx: Double(step) * 0.002)) }
            events += state.frame(hand(min(before, 2), dx: 0.04))
            state.apply()
            for step in 0..<20 { events += state.frame(hand(2, dx: 0.04 + Double(step) * 0.015)) }
            events += state.frame([])
            XCTAssertEqual(events, wanted, "\(before) fingers first")
        }
    }

    /// Fingers that lifted count for a tap beside resting fingers armed late too, as with the rule applying all along: of
    /// three or two, one rests on and a finger taps beside it: nothing. With only one all along that is the gesture.
    func testATapBesideRestingFingersArmedLateKnowsTheFingersThatLifted() {
        let tipTap = Trigger.trackpadTipTap(resting: 1, side: .left), other = Trigger.trackpadTap(fingers: 5)
        for (most, wanted) in [(3, []), (2, []), (1, [GestureEvent.fired(tipTap)])] {
            for late in [false, true] {
                var state = Changing(always: late ? [other] : [other, tipTap], later: late ? [tipTap] : [])
                var events: [GestureEvent] = []
                func send(_ touches: [TouchPoint], frames: Int) {
                    for _ in 0..<frames { events += state.frame(touches, pressed: false) }
                }
                let resting = hand(1, x: 0.6)
                // Longer than a tap may last, so nothing is replayed: the late way.
                send(hand(most, x: 0.6), frames: 30)
                send(resting, frames: 1)
                if late { state.apply() }
                send(resting, frames: 20)
                send(resting + [TouchPoint(id: 9, x: 0.4, y: 0.5, phase: .touching)], frames: 3)
                send(resting, frames: 2)
                send([], frames: 1)
                XCTAssertEqual(events, wanted, "\(most) fingers first, armed late: \(late)")
            }
        }
    }

    /// Another rule begins to apply during a gesture whose own rule applies all along: nothing about it changes, early
    /// (the frames are read again) or late (it goes on with what it saw).
    func testAnotherRulesChangeLeavesADrawingAndAnEdgeSwipeAlone() {
        let circle = Trigger.shape(ReadyMadeShape.circle.rawValue, way: ShapeWay(fingers: 3))
        let edge = Trigger.trackpadEdgeSwipe(edge: .left)
        func run(_ trigger: Trigger, _ touches: [[TouchPoint]], step: Double, changeAt: Int?) -> [Trigger] {
            let changes = ContextChanges()
            let index = RuleIndex(rules: [
                Rule(name: "own", trigger: trigger, actions: [.hideFrontApp]),
                Rule(name: "other", trigger: .trackpadTap(fingers: 5), actions: [.hideFrontApp], conditions: [RuleCondition(variable: "on")])
            ], excludedApps: [])
            let arbiter = GestureArbiter(settings: GestureSettings(), device: RestTests.magicTrackpad)
            arbiter.configure(activeTriggers: index.activeTriggers, settings: GestureSettings())
            var values = VariableValues()
            var fired: [Trigger] = []
            for (number, hand) in (touches + [[]]).enumerated() {
                if number == changeAt {
                    values.set("on", to: "on")
                    changes.note()
                }
                let rules = TouchRules(index: index, context: RuleContext(frontBundleID: nil, variables: values), changes: changes,
                                       generation: changes.value)
                fired += arbiter.processEvents(TouchFrame(timestamp: 1 + Double(number) * step, touches: hand, pressed: false),
                                               rules: { rules }).compactMap(\.firedTrigger)
            }
            return fired
        }
        var drawn = 0, notClosed = 0
        for percent in 88...100 {
            for count in [20, 45, 80] {
                let path = (0...count).map { frame -> [TouchPoint] in
                    let angle = Double(frame) / Double(count) * 2 * .pi * Double(percent) / 100
                    return (0..<3).map { TouchPoint(id: $0, x: 0.45 + 0.14 * cos(angle) + Double($0) * 0.04, y: 0.5 + 0.2 * sin(angle),
                                                    size: 0.8, phase: .touching) }
                }
                let alone = run(circle, path, step: 0.012, changeAt: nil)
                if !alone.isEmpty { drawn += 1 } else { notClosed += 1 }
                for at in [1, 5, count - 1] { // the last one is later than a tap may last, but for the 20
                    XCTAssertEqual(run(circle, path, step: 0.012, changeAt: at), alone, "\(percent) %, \(count) frames, change at \(at)")
                }
            }
        }
        XCTAssertGreaterThan(drawn, 10)
        XCTAssertGreaterThan(notClosed, 3, "circles at the limit are among them")

        let path = (0...40).map { frame in
            (0..<2).map { TouchPoint(id: $0, x: 0.01 + Double(max(0, frame - 25)) * 0.02, y: 0.45 + Double($0) * 0.12, size: 0.8, phase: .touching) }
        }
        XCTAssertEqual(run(edge, path, step: 0.012, changeAt: nil), [edge])
        for at in [2, 23, 26] { XCTAssertEqual(run(edge, path, step: 0.012, changeAt: at), [edge], "change at \(at)") }
    }

    func testAReplayedRestWaitsOnlyForWhatIsLeft() throws {
        var state = Changing(always: [tap], later: [hold])
        _ = state.frame(hand(3))
        _ = state.frame(hand(3), after: 0.1)
        state.apply()
        let request = try XCTUnwrap(holdingAfter(state.frame(hand(3), after: 0.1)))
        XCTAssertEqual(request.after, HoldSettings().duration - 0.2, accuracy: 1e-9)
        XCTAssertEqual(state.arbiter.holdTimeUp(token: request.token), [.fired(hold)])
    }

    func testAHoldTakenOverKeepsItsTimer() throws {
        var state = Changing(always: [hold], later: [swipe])
        let request = try XCTUnwrap(holdingAfter(state.frame(hand(3))))
        _ = state.frame(hand(3), after: 0.4)
        state.apply()
        XCTAssertNil(holdingAfter(state.frame(hand(3))), "the timer under way still counts")
        XCTAssertEqual(state.arbiter.holdTimeUp(token: request.token), [.fired(hold)])
    }

    /// The second tap is under way when the double-tap rule stops applying: the first fires as a single tap, at once.
    func testAWaitingTapFiresWhenItsDoubleTapStopsApplyingUnderTheSecondTap() {
        let single = Trigger.trackpadTap(fingers: 4), double = Trigger.trackpadDoubleTap(fingers: 4)
        var state = Changing(always: [single], later: [double])
        state.on = true
        _ = state.frame(hand(4))
        guard case .waiting? = state.frame([]).first else { return XCTFail("no wait") }
        _ = state.frame(hand(4), after: 0.1)
        state.on = false
        state.changes.note()
        XCTAssertEqual(state.frame(hand(4)), [.resolved(single)])
        XCTAssertEqual(state.frame([]), [.fired(single)])
    }

    // MARK: - The arbiter's kept sets

    private let tap = Trigger.trackpadTap(fingers: 4)
    private let swipe = Trigger.trackpadSwipe(fingers: 3, direction: .right)
    private let hold = Trigger.trackpadHold(fingers: 3)

    private func touch(_ arbiter: GestureArbiter, at time: Double, _ rules: TouchRules?, asked: inout Int) {
        let touches = (0..<4).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) }
        for (offset, frame) in [touches, touches, touches, []].enumerated() {
            _ = arbiter.processEvents(TouchFrame(timestamp: time + Double(offset) * 0.02, touches: frame), rules: {
                asked += 1
                return rules
            })
        }
    }

    func testACombinationIsBuiltOnceAndAskedOncePerTouch() {
        var random = Seeded(state: 1)
        let armed = [tap, swipe, hold]
        let arbiter = GestureArbiter(settings: GestureSettings())
        arbiter.configure(activeTriggers: Set(armed), settings: GestureSettings())
        let noHold = rules(armed, live: [tap, swipe], &random), noSwipe = rules(armed, live: [tap, hold], &random)
        let every = rules(armed, live: Set(armed), &random)
        var asked = 0
        for round in 0..<5 {
            touch(arbiter, at: Double(round) * 10, noHold, asked: &asked)
            XCTAssertEqual(arbiter.recognizers.map(\.id).sorted(), ["swipe.3", "tap.4"])
            touch(arbiter, at: Double(round) * 10 + 2, noSwipe, asked: &asked)
            XCTAssertEqual(arbiter.recognizers.count, 2)
            touch(arbiter, at: Double(round) * 10 + 4, every, asked: &asked)
            touch(arbiter, at: Double(round) * 10 + 6, nil, asked: &asked)
            XCTAssertEqual(arbiter.recognizers.count, 3)
        }
        XCTAssertEqual(asked, 20, "once per touch, never per frame")
        XCTAssertEqual(arbiter.setsBuilt, 2, "nil and every rule applying build nothing")
        arbiter.configure(activeTriggers: Set(armed), settings: GestureSettings())
        touch(arbiter, at: 100, noHold, asked: &asked)
        XCTAssertEqual(arbiter.setsBuilt, 3, "a new configuration forgets the kept sets")
    }

    /// The least recently used set goes first, whatever order they were built in.
    func testTheLeastRecentlyUsedSetIsThrownAway() {
        var random = Seeded(state: 2)
        let armed = (2...5).flatMap { n in [Trigger.trackpadTap(fingers: n), .trackpadSwipe(fingers: n, direction: .up)] }
        let arbiter = GestureArbiter(settings: GestureSettings())
        arbiter.configure(activeTriggers: Set(armed), settings: GestureSettings())
        // Set i leaves out the i-th trigger (and the last one another): all different.
        let many = (0...GestureArbiter.maxKeptSets).map { i in
            rules(armed, live: Set(armed).subtracting(i < armed.count ? [armed[i]] : [armed[0], armed[1]]), &random)
        }
        var asked = 0, time = 0.0
        /// Whether the set had to be built.
        func built(_ i: Int) -> Bool {
            let before = arbiter.setsBuilt
            touch(arbiter, at: time, many[i], asked: &asked)
            time += 2
            return arbiter.setsBuilt > before
        }
        let full = GestureArbiter.maxKeptSets
        for i in 0..<full { XCTAssertTrue(built(i)) }
        // Used again, out of order: 2, then 0. From the latest used: 0 2 7 6 5 4 3 1.
        XCTAssertFalse(built(2))
        XCTAssertFalse(built(0))
        XCTAssertTrue(built(full), "a ninth: 1 goes")
        for i in [3, 4, 5, 6, 7, 0, 2, full] { XCTAssertFalse(built(i), "\(i) was kept") }
        XCTAssertTrue(built(1), "1 was the longest unused: it went, and now 3 goes")
        for i in [4, 5, 6, 7, 0, 2, full] { XCTAssertFalse(built(i), "\(i) was kept") }
        XCTAssertTrue(built(3))
    }

    /// The filtered sets are made with the known shapes, the user's own too.
    func testAnOwnShapeStaysArmedBesideARuleThatDoesNotApply() throws {
        var random = Seeded(state: 4)
        let library = OwnTestShapes.library
        let own = try XCTUnwrap(library.own.first)
        let shape = Trigger.shape(own.id, way: ShapeWay(fingers: 3))
        let arbiter = GestureArbiter(settings: GestureSettings())
        arbiter.configure(activeTriggers: [shape, swipe], settings: GestureSettings(), shapes: library)
        var asked = 0
        touch(arbiter, at: 0, rules([shape, swipe], live: [shape], &random), asked: &asked)
        XCTAssertEqual(arbiter.setsBuilt, 1)
        XCTAssertEqual(arbiter.recognizers.map(\.id), ["shape.3.0"])
        XCTAssertEqual((arbiter.recognizers.first as? ShapeRecognizer)?.shapeIDs, [own.id])
    }

    func testNothingIsComparedWithoutACounterAndASameSetChangesNothing() {
        var random = Seeded(state: 5)
        let armed = [tap, swipe, hold]
        let arbiter = GestureArbiter(settings: GestureSettings())
        arbiter.configure(activeTriggers: Set(armed), settings: GestureSettings())
        let changes = ContextChanges()
        var asked = 0
        let fingers = (0..<3).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) }
        var current = rules(armed, live: [swipe, tap], &random, changes: changes)
        var time = 0.0
        func frame(_ dx: Double) -> [Trigger] {
            time += 0.01
            let moved = fingers.map { var t = $0; t.x += dx; return t }
            return arbiter.processEvents(TouchFrame(timestamp: time, touches: moved), rules: {
                asked += 1
                return current
            }).compactMap(\.firedTrigger)
        }
        var fired = frame(0) + frame(0) + frame(0.04)
        XCTAssertEqual(asked, 1)
        // The counter moves, the same triggers apply: asked once, and the movement is not measured again.
        changes.note()
        current = rules(armed, live: [swipe, tap], &random, changes: changes)
        fired += frame(0.05) + frame(0.09) + frame(0.12)
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(fired, [swipe])
        XCTAssertEqual(arbiter.setsBuilt, 1)
        changes.note()
        fired = frame(0.14) + frame(0.16)
        XCTAssertEqual(asked, 2, "a decided touch is not asked again")
    }

    /// Rule 5 starts a touch over when it really begins: asked again then, not later.
    func testAStaleFirstFrameAsksAgain() {
        var random = Seeded(state: 3)
        let armed = [tap, swipe]
        let arbiter = GestureArbiter(settings: GestureSettings())
        arbiter.configure(activeTriggers: Set(armed), settings: GestureSettings())
        let touches = (0..<4).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) }
        var live = rules(armed, live: [swipe], &random)
        var fired: [Trigger] = []
        fired += arbiter.processEvents(TouchFrame(timestamp: 0, touches: touches), rules: { live }).compactMap(\.firedTrigger)
        live = rules(armed, live: [tap], &random)
        for time in [900.0, 900.02] {
            fired += arbiter.processEvents(TouchFrame(timestamp: time, touches: touches), rules: { live }).compactMap(\.firedTrigger)
        }
        fired += arbiter.processEvents(TouchFrame(timestamp: 900.04, touches: []), rules: { live }).compactMap(\.firedTrigger)
        XCTAssertEqual(fired, [tap])
    }

    func testRulesAreAppliedOrNotByExactTrigger() {
        let corner = Trigger.trackpadTap(fingers: 3, zone: .topLeftCorner), whole = Trigger.trackpadTap(fingers: 3)
        let index = RuleIndex(rules: [
            Rule(name: "whole", trigger: whole, actions: [.hideFrontApp]),
            Rule(name: "corner", trigger: corner, onlyInApps: ["other.app"], actions: [.hideFrontApp])
        ], excludedApps: ["left.alone"])
        XCTAssertTrue(index.limitsGestures)
        let here = TouchRules(index: index, context: .front(Self.front))
        XCTAssertTrue(here.applies(whole))
        XCTAssertFalse(here.applies(corner), "a rule in a less specific zone does not arm the corner")
        XCTAssertNil(here.whyNot(corner), "the whole trackpad's rule runs for a corner tap")
        XCTAssertNil(here.whyNot(swipe), "no rule uses it: nothing to say here")
        let left = TouchRules(index: index, context: .front("left.alone"))
        XCTAssertFalse(left.applies(whole))
        XCTAssertEqual(left.whyNot(corner), .appExcluded)
        XCTAssertNil(left.whyNot(swipe))
        XCTAssertEqual(TouchRules(index: index, context: .front("left.alone"), paused: true).whyNot(whole), .paused)
        XCTAssertFalse(RuleIndex(rules: [Rule(name: "w", trigger: whole, actions: [.hideFrontApp]),
                                         Rule(name: "k", trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [])),
                                              onlyInApps: ["a"], actions: [.hideFrontApp])], excludedApps: []).limitsGestures,
                       "a keyboard rule's apps change nothing on the trackpad")
        for limited in [Rule(name: "o", trigger: whole, onlyInApps: ["a"], actions: [.hideFrontApp]),
                        Rule(name: "e", trigger: whole, exceptApps: ["a"], actions: [.hideFrontApp]),
                        Rule(name: "c", trigger: whole, actions: [.hideFrontApp], conditions: [RuleCondition(variable: "v")])] {
            XCTAssertTrue(RuleIndex(rules: [limited], excludedApps: []).limitsGestures, limited.name)
        }
    }
}

private extension TouchSessions {
    func replayed(_ frames: [TouchFrame]) -> [Trigger] {
        var fired: [Trigger] = []
        for frame in frames { fired += process(frame) }
        return fired + expireWaitingTaps().compactMap(\.event.firedTrigger)
    }
}
