import XCTest
@testable import DexterityCore

/// The action "Play macro" (#114, ADR-0061 part 2): the file, the limits, the approval and the pure player.
final class MacroTests: XCTestCase {
    private func key(_ key: String, _ modifiers: [KeyModifier] = [], app: String? = nil) -> MacroStep {
        .key(combo: KeyCombo(key: key, modifiers: modifiers), app: app)
    }
    private var sample: Macro {
        Macro(steps: [key("c", [.cmd], app: "com.apple.Safari"), .pause(seconds: 1.5),
                      .click(MacroClick(button: .right, x: 10, y: -2.5, count: 2))], origin: .screen)
    }

    private func decode(_ json: String) throws -> Action { try JSONDecoder().decode(Action.self, from: Data(json.utf8)) }
    private func action(_ steps: String, extra: String = "") -> String { "{\"playMacro\":{\"steps\":[\(steps)]\(extra)}}" }

    // MARK: - The file

    func testItReadsBackAsItWasWritten() throws {
        for origin in MacroOrigin.allCases {
            var macro = sample
            macro.origin = origin
            let data = try JSONEncoder().encode(Action.playMacro(macro: macro))
            XCTAssertEqual(try JSONDecoder().decode(Action.self, from: data), .playMacro(macro: macro))
        }
        XCTAssertEqual(try decode(action("{\"pause\":{\"seconds\":0}}")), .playMacro(macro: Macro(steps: [.pause(seconds: 0)])),
                       "no origin: the front window")
        let click = "{\"click\":{\"button\":\"left\",\"x\":1,\"y\":2}}"
        XCTAssertEqual(try decode(action(click)), .playMacro(macro: Macro(steps: [.click(MacroClick(x: 1, y: 2))])), "no count: once")
    }

    func testAnythingOutOfItsLimitsOrUnknownIsUnreadableAndNeverCut() {
        let one = "{\"pause\":{\"seconds\":1}}"
        let bad = [
            action(""),
            action(Array(repeating: one, count: 201).joined(separator: ",")),
            action("{\"pause\":{\"seconds\":30.5}}"),
            action("{\"pause\":{\"seconds\":-1}}"),
            action("{\"pause\":{\"seconds\":1e999}}"),
            action(Array(repeating: "{\"pause\":{\"seconds\":30}}", count: 21).joined(separator: ",")),
            action("{\"click\":{\"button\":\"fourth\",\"x\":1,\"y\":2}}"),
            action("{\"click\":{\"button\":\"left\",\"x\":1,\"y\":2,\"count\":0}}"),
            action("{\"click\":{\"button\":\"left\",\"x\":1,\"y\":2,\"count\":4}}"),
            action("{\"click\":{\"button\":\"left\",\"x\":1e9,\"y\":2}}"),
            action("{\"click\":{\"button\":\"left\",\"x\":1}}"),
            action("{\"click\":{\"button\":\"left\",\"x\":1,\"y\":2,\"then\":1}}"),
            action("{\"click\":{\"button\":\"left\",\"x\":1,\"y\":2,\"count\":null}}"),
            action("{\"key\":{\"combo\":{\"key\":\"a\",\"modifiers\":[]},\"app\":\"\"}}"),
            action("{\"key\":{\"combo\":{\"key\":\"a\",\"modifiers\":[]},\"app\":null}}"),
            action("{\"key\":{\"combo\":{\"key\":\"a\",\"modifiers\":[],\"hold\":1}}}"),
            action("{\"scroll\":{}}"),
            action("{\"pause\":{\"seconds\":1},\"scroll\":{}}"),
            action("{}"),
            action(one, extra: ",\"origin\":\"window2\""),
            action(one, extra: ",\"origin\":null"),
            action(one, extra: ",\"repeat\":3")
        ]
        for json in bad { XCTAssertThrowsError(try decode(json), json) }
        XCTAssertNoThrow(try decode(action(Array(repeating: one, count: 200).joined(separator: ","))))
        XCTAssertNoThrow(try decode(action(Array(repeating: "{\"pause\":{\"seconds\":30}}", count: 20).joined(separator: ","))))
    }

    func testAnUnreadableMacroIsKeptAndNeverRun() throws {
        let rule = "{\"id\":\"00000000-0000-0000-0000-0000000000aa\",\"name\":\"m\",\"enabled\":true,"
            + "\"trigger\":{\"trackpadTap\":{\"fingers\":3}},\"actions\":[\(action("{\"scroll\":{}}"))]}"
        let file = try JSONDecoder().decode(RuleFile.self, from: Data("{\"profile\":\"default\",\"rules\":[\(rule)]}".utf8))
        XCTAssertEqual(file.rules, [])
        XCTAssertEqual(file.unreadableRules.count, 1)
        XCTAssertTrue(String(decoding: try file.fileData(using: JSONEncoder()), as: UTF8.self).contains("scroll"), "written back as it was")
    }

    func testAMacroOutOfItsLimitsCannotBeStored() {
        for macro in [Macro(), Macro(steps: Array(repeating: key("a"), count: 201)), Macro(steps: [.pause(seconds: .infinity)]),
                      Macro(steps: [.click(MacroClick(x: .nan))])] {
            XCTAssertFalse(Action.playMacro(macro: macro).canBeStored)
        }
        XCTAssertTrue(Action.playMacro(macro: sample).canBeStored)
    }

    // MARK: - Approval

    func testItAlwaysNeedsApprovalAndACommandWithItIsExecute() {
        let action = Action.playMacro(macro: Macro(steps: [.pause(seconds: 1)]))
        XCTAssertTrue(action.needsApproval)
        XCTAssertTrue(action.isKeySequence)
        XCTAssertEqual(Command.runActions(actions: [action]).risk, .execute)
    }

    func testEveryPartOfAStepChangesTheFingerprint() {
        func print(_ macro: Macro) -> String {
            Rule(name: "m", trigger: .trackpadTap(fingers: 3), actions: [.playMacro(macro: macro)]).fingerprint.value
        }
        let base = Macro(steps: [key("a", app: "x.y"), .click(MacroClick(x: 1, y: 2, app: "x.y")), .pause(seconds: 1)])
        var others: [Macro] = []
        for step in [key("b", app: "x.y"), key("a", [.cmd], app: "x.y"), key("a", app: "x.z"), key("a")] {
            var macro = base; macro.steps[0] = step; others.append(macro)
        }
        for click in [MacroClick(button: .right, x: 1, y: 2, app: "x.y"), MacroClick(x: 2, y: 2, app: "x.y"),
                      MacroClick(x: 1, y: 3, app: "x.y"), MacroClick(x: 1, y: 2, count: 2, app: "x.y"), MacroClick(x: 1, y: 2)] {
            var macro = base; macro.steps[1] = .click(click); others.append(macro)
        }
        var longer = base; longer.steps[2] = .pause(seconds: 1.0001); others.append(longer)
        var swapped = base; swapped.steps.swapAt(0, 1); others.append(swapped)
        var cut = base; cut.steps.removeLast(); others.append(cut)
        var origin = base; origin.origin = .pointer; others.append(origin)
        let prints = others.map(print) + [print(base)]
        XCTAssertEqual(Set(prints).count, prints.count)
        var minus = base; minus.steps[1] = .click(MacroClick(x: -0.0, y: 2, app: "x.y"))
        var plus = base; plus.steps[1] = .click(MacroClick(x: 0, y: 2, app: "x.y"))
        XCTAssertEqual(print(minus), print(plus))
    }

    func testTheFingerprintsOfMacrosArePinned() {
        func print(_ macro: Macro) -> String {
            Rule(name: "m", trigger: .trackpadTap(fingers: 3), actions: [.playMacro(macro: macro)]).fingerprint.value
        }
        XCTAssertEqual(print(sample), "v1:5180d21b20500c061ff6ee90d984d90cd8899e2f17ca6291976050a83ab99242")
        XCTAssertEqual(print(Macro(steps: [.pause(seconds: 1)], origin: .window)), "v1:44edc0f947484367a14d22b28d5efa191086e5d65c6d838500fa2c21c08e9509")
    }

    func testTheApprovalShowsEveryStepAndNothingHidesInOne() throws {
        try Loc.$override.withValue("en") {
            var steps = (1...197).map { MacroStep.click(MacroClick(x: Double($0), y: 7)) }
            steps.append(key("q", [.cmd], app: "com.apple.Safari"))
            steps.append(.pause(seconds: 2.5))
            steps.append(key("a\u{202E}\n\n\n\n2. b", app: "x\u{200B}y” in any app\n3."))
            let rule = Rule(name: "m", trigger: .trackpadTap(fingers: 3), actions: [.playMacro(macro: Macro(steps: steps, origin: .pointer))])
            let item = try XCTUnwrap(ApprovalDisplay.items(rule).first { $0.kind == .macro })
            let lines = item.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(lines.count, 201, "where clicks are placed from, then one line for each of the 200 steps")
            XCTAssertEqual(lines[0], "Clicks are placed from: Pointer’s place at the start")
            for (index, line) in lines.dropFirst().enumerated() { XCTAssertTrue(line.hasPrefix("\(index + 1). "), line) }
            XCTAssertEqual(lines[1], "1. Left click 1× at 1, 7 in any app")
            XCTAssertEqual(lines[198], "198. Press ⌘Q   (cmd + “q”) in “com.apple.Safari”")
            XCTAssertEqual(lines[199], "199. Wait 2.5 s")
            XCTAssertTrue(item.hasHiddenCharacters)
            XCTAssertEqual(item.characters, item.text.unicodeScalars.count, "the size of what is shown")
            XCTAssertFalse(item.text.unicodeScalars.contains { $0 == "\u{202E}" || $0 == "\u{200B}" })
        }
    }

    func testTheTitleTellsOnlyTheCount() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(Action.playMacro(macro: sample).title, "Play a macro of 3 steps")
        }
    }

    // MARK: - Pauses

    func testPausesAreKeptLeftOutOrTheSameEverywhere() {
        let steps: [MacroStep] = [.pause(seconds: 3), key("a"), .pause(seconds: 1), .pause(seconds: 2), key("b"), key("c"), .pause(seconds: 4)]
        XCTAssertEqual(MacroPauses.keep.apply(to: steps), steps)
        XCTAssertEqual(MacroPauses.leaveOut.apply(to: steps), [key("a"), key("b"), key("c")])
        XCTAssertEqual(MacroPauses.same(seconds: 0.5).apply(to: steps),
                       [key("a"), .pause(seconds: 0.5), key("b"), .pause(seconds: 0.5), key("c")])
        XCTAssertNil(MacroPauses.same(seconds: 31).apply(to: steps))
        XCTAssertNil(MacroPauses.same(seconds: 1).apply(to: Array(repeating: key("a"), count: 101)), "201 steps")
        XCTAssertEqual(MacroPauses.same(seconds: 1).apply(to: Array(repeating: key("a"), count: 100))?.count, 199)
        XCTAssertNil(MacroPauses.same(seconds: 30).apply(to: Array(repeating: key("a"), count: 22)), "more than ten minutes")
    }

    // MARK: - The player

    /// Runs the player on a made-up clock: what it asks to post, when, and how it ends.
    private func run(_ macro: Macro, front: @escaping (TimeInterval) -> String? = { _ in "a" }) -> ([(TimeInterval, MacroPlayer.Command)], MacroPlayer.Command) {
        var player = MacroPlayer(macro)
        var now: TimeInterval = 0
        var posted: [(TimeInterval, MacroPlayer.Command)] = []
        for _ in 0..<10_000 {
            let command = player.next(now: now, front: front(now))
            switch command {
            case .wait(let seconds): now += max(seconds, 0.000_001)
            case .press, .click: posted.append((now, command))
            case .finished, .stopped: return (posted, command)
            }
        }
        XCTFail("it does not end")
        return (posted, .finished)
    }

    func testStepsGoOutInOrderWithAGapAndTheirPauses() {
        let (posted, end) = run(Macro(steps: [key("a"), key("b"), .pause(seconds: 2), key("c")]))
        XCTAssertEqual(end, .finished)
        XCTAssertEqual(posted.map(\.1), ["a", "b", "c"].map { .press(KeyCombo(key: $0, modifiers: []), app: nil) })
        XCTAssertEqual(posted[1].0 - posted[0].0, MacroPlayer.stepGap, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(posted[2].0 - posted[1].0, 2)
    }

    func testAStepWaitsForItsAppAShortWhileAndThenStops() {
        let macro = Macro(steps: [key("a", app: "a"), key("b", app: "b")])
        let (posted, end) = run(macro) { $0 < 1 ? "a" : "b" }
        XCTAssertEqual(end, .finished)
        XCTAssertGreaterThanOrEqual(posted[1].0, 1, "it waited for the app to come")
        let (only, stopped) = run(macro)
        XCTAssertEqual(stopped, .stopped(.otherApp))
        XCTAssertEqual(only.count, 1)
    }

    /// Otherwise what the last step brings about (a password field, another app) would be told as a stop.
    func testItIsOverAtOnceAfterItsLastStep() {
        var player = MacroPlayer(Macro(steps: [key("a")]))
        XCTAssertEqual(player.next(now: 0, front: "a"), .press(KeyCombo(key: "a", modifiers: []), app: nil))
        XCTAssertEqual(player.next(now: 0, front: "a"), .finished)
    }

    func testUnknownInFrontMeansNoAndAStopStays() {
        XCTAssertFalse(MacroPlayer.accepts(app: nil, front: nil))
        var player = MacroPlayer(Macro(steps: [key("a")]))
        player.stop(.paused)
        player.stop(.quit)
        XCTAssertEqual(player.next(now: 0, front: "a"), .stopped(.paused))
    }

    func testAClickIsTheUsersWhenItIsMoreThanTheMacroPostedOrLaterThanIt() {
        var watch = MacroClickWatch(count: 10, now: 100)
        XCTAssertFalse(watch.userClicked(count: 10, secondsSince: 5, now: 101), "a click before the macro began")
        watch.posted(2, at: 102)
        XCTAssertFalse(watch.userClicked(count: 12, secondsSince: 1, now: 103))
        XCTAssertTrue(watch.userClicked(count: 13, secondsSince: 1, now: 103))
        XCTAssertTrue(watch.userClicked(count: 12, secondsSince: 0.2, now: 103), "well after its own")
        XCTAssertFalse(watch.userClicked(count: 10, secondsSince: 9, now: 102), "its own not counted yet")
    }

    func testAPlaceOnNoScreenIsNone() {
        let screens = [CGRect(x: 0, y: 0, width: 100, height: 100)]
        XCTAssertEqual(MacroPlace.point(MacroClick(x: 10, y: 5), origin: CGPoint(x: 20, y: 20), screens: screens), CGPoint(x: 30, y: 25))
        XCTAssertNil(MacroPlace.point(MacroClick(x: 90, y: 5), origin: CGPoint(x: 20, y: 20), screens: screens))
        XCTAssertNil(MacroPlace.point(MacroClick(), origin: .zero, screens: []))
    }

    func testEveryStopButQuitSaysWhy() {
        for reason in MacroStop.allCases { XCTAssertEqual(reason.message == nil, reason == .quit, "\(reason)") }
    }

    // MARK: - The editor's recording

    func testARecordedKeyGoesOnlyIntoTheListItWasRecordedFor() {
        let steps = [key("a", app: "x"), key("b")]
        let rule = Rule(name: "m", trigger: .trackpadTap(fingers: 3), actions: [.playMacro(macro: Macro(steps: steps))])
        var session = RuleEditorSession(rules: [rule])
        let id = session.draft(for: rule.id)!.actions[0].id
        let target = RuleEditorSession.RecordingTarget.macroKey(ruleID: rule.id, actionID: id, index: 0, steps: steps)
        XCTAssertFalse(target.isStale(in: session.draft(for: rule.id)))
        XCTAssertNil(session.apply(.recorded(.keyboardShortcut(combo: KeyCombo(key: "z", modifiers: [.cmd]))), to: target))
        XCTAssertEqual(session.draft(for: rule.id)!.actions[0].action.macro?.steps, [key("z", [.cmd], app: "x"), key("b")])
        XCTAssertTrue(target.isStale(in: session.draft(for: rule.id)))
        XCTAssertEqual(session.apply(.recorded(.keyboardShortcut(combo: KeyCombo(key: "q", modifiers: []))), to: target), .stepsChanged)
    }
}
