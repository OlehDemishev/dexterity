import XCTest
@testable import DexterityCore

/// The drawn-shape trigger (#61, ADR-0046): its JSON, its ways, its approval fingerprint, the keys in recordings,
/// the arbiter's rule 15, warnings and the visualizer's words.
final class ShapeRuleTests: XCTestCase {
    private let settings = GestureSettings()
    private let device = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private let keysWay = ShapeWay(fingers: 1, keys: [.ctrl, .opt])

    private func decode(_ json: String) throws -> Trigger {
        try JSONDecoder().decode(Trigger.self, from: Data(json.utf8))
    }

    // MARK: - The trigger

    func testTheJSONOfTheADR() throws {
        XCTAssertEqual(try decode(#"{"trackpadShape":{"shape":"circle","fingers":5}}"#), .shape("circle", way: ShapeWay(fingers: 5)))
        XCTAssertEqual(try decode(#"{"trackpadShape":{"shape":"circle","fingers":1,"modifiers":["ctrl","opt"]}}"#),
                       .shape("circle", way: keysWay))
        let written = try JSONEncoder().encode(Trigger.shape("check", way: keysWay))
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: written), .shape("check", way: keysWay))
        let plain = String(decoding: try JSONEncoder().encode(Trigger.shape("check", way: ShapeWay(fingers: 4))), as: UTF8.self)
        XCTAssertFalse(plain.contains("modifiers"), "no keys, no key")
    }

    func testKeysAreTheSameInAnyOrderAndTimes() throws {
        let a = try decode(#"{"trackpadShape":{"shape":"s","fingers":1,"modifiers":["opt","ctrl","opt"]}}"#)
        let b = try decode(#"{"trackpadShape":{"shape":"s","fingers":1,"modifiers":["ctrl","opt"]}}"#)
        XCTAssertEqual(a.canonical, b.canonical)
        XCTAssertEqual(Trigger.trackpadShape(shape: "s", fingers: 3, modifiers: []).canonical, Trigger.shape("s", way: ShapeWay(fingers: 3)))
        let rules = [Rule(name: "a", trigger: a, actions: [.hideFrontApp])]
        XCTAssertNotNil(RuleIndex(rules: rules, excludedApps: []).match(b.canonical, frontBundleID: nil))
    }

    func testOnlyTheWaysOfTheADRAreWellFormed() {
        func ok(_ fingers: Int, _ keys: ModifierKeys, shape: String = "circle") -> Bool {
            Rule(name: "r", trigger: .shape(shape, way: ShapeWay(fingers: fingers, keys: keys)), actions: [.hideFrontApp]).isWellFormed
        }
        XCTAssertTrue(ok(1, [.ctrl]))
        XCTAssertTrue(ok(1, [.ctrl, .opt, .shift, .cmd]))
        XCTAssertTrue(ok(3, [])); XCTAssertTrue(ok(4, [])); XCTAssertTrue(ok(5, []))
        XCTAssertFalse(ok(1, []), "one finger without keys is just pointing")
        XCTAssertFalse(ok(2, []), "two fingers scroll")
        XCTAssertFalse(ok(2, [.ctrl]))
        XCTAssertFalse(ok(3, [.ctrl]), "keys go with one finger only")
        XCTAssertFalse(ok(6, []))
        XCTAssertFalse(ok(0, [.ctrl]))
    }

    func testAnUnknownShapeIsKeptAndNeverRuns() throws {
        let trigger = try decode(#"{"trackpadShape":{"shape":"heart","fingers":5}}"#)
        XCTAssertEqual(trigger.shapeAndWay?.shape, "heart")
        let rule = Rule(name: "r", trigger: trigger, actions: [.hideFrontApp])
        let again = try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(again.trigger, trigger, "saved back unchanged")
        // The arbiter arms nothing for it.
        let sessions = TouchSessions(settings: settings)
        sessions.setDevices([device])
        sessions.configure(activeTriggers: [trigger], settings: settings)
        XCTAssertTrue(sessions.recognizers(of: device.id).filter { $0 is ShapeRecognizer }.isEmpty)
        sessions.configure(activeTriggers: [.shape("circle", way: keysWay)], settings: settings)
        XCTAssertEqual(sessions.recognizers(of: device.id).filter { $0 is ShapeRecognizer }.count, 1)
    }

    // MARK: - The approval fingerprint

    private func fingerprintRule(_ trigger: Trigger) -> Rule {
        Rule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Terminal", enabled: true, trigger: trigger,
             onlyInApps: nil, exceptApps: nil, actions: [.runShell(command: "open -a Terminal")], allowExternalRun: false)
    }

    func testTheFingerprintOfAShapeRuleIsPinned() {
        let five = fingerprintRule(.shape("circle", way: ShapeWay(fingers: 5)))
        let keys = fingerprintRule(.shape("circle", way: keysWay))
        XCTAssertEqual(String(decoding: RuleFingerprint.canonicalEncoding(of: five), as: UTF8.self),
                       "14:dexterity-rule1:17:trigger13:trackpadShape6:circle1:51:010:onlyInApps1:010:exceptApps1:07:actions1:1"
                           + "8:runShell16:open -a Terminal16:allowExternalRun5:false")
        XCTAssertEqual(String(decoding: RuleFingerprint.canonicalEncoding(of: keys), as: UTF8.self),
                       "14:dexterity-rule1:17:trigger13:trackpadShape6:circle1:11:24:ctrl3:opt10:onlyInApps1:010:exceptApps1:0"
                           + "7:actions1:18:runShell16:open -a Terminal16:allowExternalRun5:false")
        XCTAssertEqual(five.fingerprint.value, "v1:d61bebbe1f7992da933141fe72d352ccb9da0c54975ef856a90c33e1a0739614")
        XCTAssertEqual(keys.fingerprint.value, "v1:43ab252a7d98ae5b9244f924b2eabcc81ad9b4cac5da315a6e0b7a855228da71")
        XCTAssertNotEqual(five.fingerprint, keys.fingerprint)
    }

    func testTheFingerprintIgnoresTheOrderOfKeys() {
        let a = fingerprintRule(.trackpadShape(shape: "circle", fingers: 1, modifiers: ModifierKeys([.opt, .ctrl])))
        let b = fingerprintRule(.trackpadShape(shape: "circle", fingers: 1, modifiers: ModifierKeys([.ctrl, .opt, .ctrl])))
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        XCTAssertNotEqual(a.fingerprint, fingerprintRule(.shape("square", way: keysWay)).fingerprint)
    }

    // MARK: - Keys in recordings

    func testRecordedFramesCarryKeysOnlyWhenTheyAreKnown() throws {
        let frame = TouchFrame(timestamp: 1, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)], keys: [.ctrl])
        let again = try JSONDecoder().decode(TouchFrame.self, from: JSONEncoder().encode(frame))
        XCTAssertEqual(again.keys, [.ctrl])
        let old = try JSONDecoder().decode(TouchFrame.self, from: Data(#"{"timestamp":1,"touches":[]}"#.utf8))
        XCTAssertNil(old.keys, "a recording from before keys")
        let odd = try JSONDecoder().decode(TouchFrame.self, from: Data(#"{"timestamp":1,"touches":[],"keys":["hyper"]}"#.utf8))
        XCTAssertNil(odd.keys, "keys that are not understood are no keys")
        let plain = String(decoding: try JSONEncoder().encode(TouchFrame(timestamp: 1, touches: [])), as: UTF8.self)
        XCTAssertFalse(plain.contains("keys"), "no keys, no key: recordings stay as they were")
    }

    // MARK: - The arbiter

    private func sessions(_ triggers: Set<Trigger>, device: TouchDevice? = nil) -> TouchSessions {
        let sessions = TouchSessions(settings: settings)
        sessions.setDevices([device ?? self.device])
        sessions.configure(activeTriggers: triggers, settings: settings)
        return sessions
    }

    private func drawn(_ shape: ReadyMadeShape, fingers: Int = 1, keys: ModifierKeys? = [.ctrl, .opt]) -> [TouchFrame] {
        DrawnShape(shape: shape).frames(device: device, fingers: fingers, keys: keys)
    }

    func testASecondFingerCancelsTheDrawing() {
        let s = sessions([.shape("circle", way: keysWay)])
        var frames = drawn(.circle)
        let half = frames.count / 2
        for i in half..<(half + 5) {
            frames[i].touches.append(TouchPoint(id: 2, x: 0.2, y: 0.2))
        }
        var fired: [Trigger] = []
        for frame in frames { fired += s.process(frame) }
        XCTAssertEqual(fired, [])
    }

    func testAClickDuringTheDrawingCancelsIt() {
        let s = sessions([.shape("circle", way: keysWay)])
        let frames = drawn(.circle)
        var fired: [Trigger] = []
        for (i, frame) in frames.enumerated() {
            if i == frames.count / 2 { s.noteClick(device: device.id) }
            fired += s.process(frame)
        }
        XCTAssertEqual(fired, [])
    }

    func testAMagicMouseIsNoSurfaceForShapes() {
        let mouse = TouchDevice(id: 1, kind: .magicMouse, width: 20, height: 100)
        let s = sessions([.shape("circle", way: keysWay)], device: mouse)
        var fired: [Trigger] = []
        for frame in DrawnShape(shape: .circle).frames(device: mouse, keys: [.ctrl, .opt]) { fired += s.process(frame) }
        XCTAssertEqual(fired, [])
    }

    /// A touch that an edge slide, a tap or a click decided leaves no drawing: they win over a shape (priority).
    func testATapBesideAShapeStillFiresAsATap() {
        let triggers: Set<Trigger> = [.trackpadTap(fingers: 1), .shape("circle", way: keysWay)]
        let s = sessions(triggers)
        var fired: [Trigger] = []
        let down = TouchPoint(id: 1, x: 0.5, y: 0.5, phase: .touching)
        for (t, touches) in [(0.0, [down]), (0.05, [down]), (0.1, [] as [TouchPoint])] {
            fired += s.process(TouchFrame(timestamp: t, touches: touches, device: device.id, keys: [.ctrl, .opt]))
        }
        XCTAssertFalse(fired.contains { $0.isShape })
    }

    // MARK: - Words

    func testWarningsForShapesAndTheSameFingers() {
        func rule(_ name: String, _ trigger: Trigger) -> Rule { Rule(name: name, trigger: trigger, actions: [.hideFrontApp]) }
        let swipe = rule("Swipe", .trackpadSwipe(fingers: 4, direction: .up))
        var draft = RuleDraft(rule: rule("Circle", .shape("circle", way: ShapeWay(fingers: 4))))
        draft.id = UUID()
        let found = RuleWarnings.check(draft, against: [swipe])
        XCTAssertTrue(found.contains { if case .shapeTakenFirst(_, "Swipe", true) = $0 { return true } else { return false } })
        // With keys, or another count, there is nothing to take.
        draft.trigger = .shape("circle", way: keysWay)
        XCTAssertFalse(RuleWarnings.check(draft, against: [swipe]).contains { if case .shapeTakenFirst = $0 { return true } else { return false } })
        // And the other way round.
        var other = RuleDraft(rule: swipe)
        other.id = UUID()
        let back = RuleWarnings.check(other, against: [rule("Circle", .shape("circle", way: ShapeWay(fingers: 4)))])
        XCTAssertTrue(back.contains { if case .shapeTakenFirst(_, "Circle", false) = $0 { return true } else { return false } })
        // A shape that does not exist.
        draft.trigger = .shape("heart", way: keysWay)
        XCTAssertTrue(RuleWarnings.check(draft, against: []).contains(.shapeDoesNotExist(id: "heart")))
        XCTAssertEqual(RuleWarning.shapeDoesNotExist(id: "heart").message, "There is no shape “heart”, so this rule never runs.")
    }

    func testThreeAndFourFingerShapesMeetTheSystemsSwipesAndPinches() {
        let use = SystemGestureUse(.missionControl, .trackpadSwipe(fingers: 4, direction: .up))
        XCTAssertFalse(SystemGestureMap.gestures(using: .shape("circle", way: ShapeWay(fingers: 4)), in: [use]).isEmpty)
        XCTAssertTrue(SystemGestureMap.gestures(using: .shape("circle", way: ShapeWay(fingers: 5)), in: [use]).isEmpty)
        XCTAssertTrue(SystemGestureMap.gestures(using: .shape("circle", way: keysWay), in: [use]).isEmpty)
    }

    func testTheReadoutSaysWhatWasDrawn() {
        let real = sessions([.shape("circle", way: keysWay)])
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.shape("circle", way: keysWay)], settings: settings)
        _ = diagnostics.setDevices([device])
        var fired: [Trigger] = []
        var last: TouchVisualizerUpdate?
        for frame in drawn(.circle) {
            let triggers = real.process(frame)
            fired += triggers
            var result = TouchDiagnostics.Real()
            if let trigger = triggers.first { result.fired = (trigger, .ran(rule: "r")) }
            last = diagnostics.observe(frame, real: result)
        }
        XCTAssertEqual(fired, [.shape("circle", way: keysWay)])
        let readout = last?.shape
        XCTAssertFalse(readout?.points.isEmpty ?? true)
        if case .matched(let best, _)? = readout?.outcome { XCTAssertEqual(best.id, "circle") } else { XCTFail("not matched") }
        XCTAssertTrue(readout?.sentence?.hasPrefix("Drawn: Circle") ?? false, readout?.sentence ?? "none")
        XCTAssertEqual(GestureMiss.shapeStraightLine.message, "The drawing was nearly a straight line: that is a swipe, not a shape.")
    }

    func testEveryShapeMissHasWordsInEveryLanguage() {
        let misses: [GestureMiss] = [
            .shapeTooShort(length: 10, needed: 40, inMillimetres: true), .shapeTooSmall(size: 0.02, needed: 0.08, inMillimetres: false),
            .shapeStraightLine, .shapeTooSlow(seconds: 5, limit: 4), .shapeLikeNone(closest: "circle", score: 0.4),
            .shapeBetween(first: "circle", firstScore: 0.8, second: "square", secondScore: 0.78),
            .shapeSecondFinger, .shapeKeysNotHeld(keys: "⌃⌥"), .shapeClicked, .shapeInterrupted,
        ]
        for miss in misses {
            for language in ["de", "fr", "uk", "pl", "es", "ru"] {
                let text = Loc.$override.withValue(language) { miss.message }
                XCTAssertFalse(text.isEmpty, "\(miss) \(language)")
                if language != "de" { continue }
                XCTAssertNotEqual(text, miss.message, "\(miss) is translated")
            }
        }
    }
}
