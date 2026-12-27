import XCTest
@testable import DexterityCore

/// The recorder of a macro (#114, ADR-0061 part 2), on events and times made up here: it has no clock of its own.
final class MacroRecorderTests: XCTestCase {
    private let app = "com.apple.Safari"

    private func key(_ name: String, _ modifiers: [KeyModifier] = []) -> KeyCombo { KeyCombo(key: name, modifiers: modifiers) }
    private func recorder(_ origin: MacroOrigin = .screen, room: Int = 200) -> MacroRecorder {
        MacroRecorder(origin: origin, room: room, startedAt: 100)
    }

    private func press(_ recorder: inout MacroRecorder, _ name: String, at time: TimeInterval, repeated: Bool = false) {
        recorder.key(key(name), isRepeat: repeated, app: app, pointer: CGPoint(x: 10, y: 20), time: time)
    }

    @discardableResult
    private func click(_ recorder: inout MacroRecorder, _ point: CGPoint = CGPoint(x: 30, y: 40), button: Int = 0,
                       state: Int = 1, at time: TimeInterval) -> Int? {
        let id = recorder.buttonDown(button, at: point, modified: false, clickState: state, app: app, time: time)
        recorder.buttonUp(button, at: point, time: time + 0.05)
        return id
    }

    func testKeysAndClicksWithTheirPausesAndApps() {
        var r = recorder()
        r.key(key("c", [.cmd]), isRepeat: false, app: app, pointer: nil, time: 101)
        press(&r, "a", at: 101.1)
        click(&r, at: 102.6)
        click(&r, button: 1, at: 110)
        click(&r, button: 2, at: 150)
        let result = r.result()
        XCTAssertEqual(result.steps, [
            .key(combo: key("c", [.cmd]), app: app), .key(combo: key("a"), app: app), .pause(seconds: 1.5),
            .click(MacroClick(x: 30, y: 40, app: app)), .pause(seconds: 7.4),
            .click(MacroClick(button: .right, x: 30, y: 40, app: app)), .pause(seconds: 30),
            .click(MacroClick(button: .middle, x: 30, y: 40, app: app))
        ])
        XCTAssertTrue(Macro(steps: result.steps).isStorable)
        XCTAssertTrue(result.leftOut.isEmpty)
        XCTAssertEqual(r.stepCount, 8)
    }

    func testAShortGapIsNoPauseAndAQuarterSecondIs() {
        var r = recorder()
        press(&r, "a", at: 101)
        press(&r, "b", at: 101.24)
        press(&r, "c", at: 101.5)
        XCTAssertEqual(r.result().steps.map(\.isPause), [false, false, true, false])
    }

    func testADoubleAndATripleClickAreOneStep() {
        var r = recorder()
        click(&r, at: 101)
        click(&r, CGPoint(x: 31, y: 41), state: 2, at: 101.3)
        click(&r, state: 3, at: 101.6)
        XCTAssertEqual(r.result().steps, [.click(MacroClick(x: 30, y: 40, count: 3, app: app))])
        click(&r, state: 4, at: 101.9)
        XCTAssertEqual(r.result().steps.count, 3, "a fourth click is one of its own, after a pause")
    }

    func testASecondClickFarAwayOrOfAnotherButtonIsItsOwn() {
        var r = recorder()
        click(&r, at: 101)
        click(&r, CGPoint(x: 90, y: 40), state: 2, at: 101.1)
        click(&r, CGPoint(x: 90, y: 40), button: 1, state: 2, at: 101.2)
        XCTAssertEqual(r.result().steps.count, 3)
    }

    func testDragsModifiedClicksOtherButtonsSpecialKeysAndRepeatsAreLeftOutAndCounted() {
        var r = recorder()
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 1, app: app, time: 101)
        r.dragged(0, to: CGPoint(x: 3, y: 0))
        r.dragged(0, to: CGPoint(x: 20, y: 0))
        r.buttonUp(0, at: .zero, time: 101.5)
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 1, app: app, time: 102)
        r.buttonUp(0, at: CGPoint(x: 0, y: 9), time: 102.1)
        _ = r.buttonDown(1, at: .zero, modified: true, clickState: 1, app: app, time: 103)
        r.buttonUp(1, at: .zero, time: 103.1)
        click(&r, button: 3, at: 104)
        r.specialKey(isRepeat: false, time: 105)
        r.specialKey(isRepeat: true, time: 105.1)
        press(&r, "a", at: 106)
        press(&r, "a", at: 106.5, repeated: true)
        r.excluded(time: 107)
        let result = r.result()
        XCTAssertEqual(result.steps, [.key(combo: key("a"), app: app)])
        var expected = MacroLeftOut()
        (expected.drags, expected.modifiedClicks, expected.otherButtons) = (2, 1, 1)
        (expected.specialKeys, expected.repeats, expected.excluded) = (1, 2, 1)
        XCTAssertEqual(result.leftOut, expected)
        XCTAssertEqual(expected.sentences.count, 6)
    }

    func testASmallMoveIsStillAClickAndADoubleClickDragKeepsTheFirstClick() {
        var r = recorder()
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 1, app: app, time: 101)
        r.dragged(0, to: CGPoint(x: 4, y: 0))
        r.buttonUp(0, at: CGPoint(x: 4, y: 0), time: 101.1)
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 2, app: app, time: 101.2)
        r.dragged(0, to: CGPoint(x: 40, y: 0))
        XCTAssertEqual(r.result().steps, [.click(MacroClick(app: app))])
        XCTAssertEqual(r.result().leftOut.drags, 1)
    }

    func testAButtonNeverLetGoIsNoStep() {
        var r = recorder()
        press(&r, "a", at: 101)
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 1, app: app, time: 102)
        r.finish(.stopped)
        XCTAssertEqual(r.result().steps, [.key(combo: key("a"), app: app)])
        XCTAssertEqual(r.result().leftOut.drags, 1)
    }

    func testPlacesFromTheWindowTheScreenAndThePointer() {
        var window = recorder(.window)
        let first = click(&window, CGPoint(x: 130, y: 240), at: 101)
        let second = click(&window, CGPoint(x: 50, y: 60), at: 102)
        XCTAssertNotNil(first)
        window.resolve(first!, origin: CGPoint(x: 100, y: 200))
        XCTAssertNotNil(second)
        window.resolve(second!, origin: nil)
        XCTAssertEqual(window.result().steps, [.click(MacroClick(x: 30, y: 40, app: app))])
        XCTAssertEqual(window.result().leftOut.unplaced, 1)

        var screen = recorder(.screen)
        XCTAssertNil(click(&screen, CGPoint(x: -5, y: 7), at: 101), "no window is asked")
        XCTAssertEqual(screen.result().steps, [.click(MacroClick(x: -5, y: 7, app: app))])

        var pointer = recorder(.pointer)
        press(&pointer, "a", at: 101)
        XCTAssertNil(click(&pointer, CGPoint(x: 30, y: 25), at: 101.1))
        XCTAssertEqual(pointer.result().steps.last, .click(MacroClick(x: 20, y: 5, app: app)))
        var clickFirst = recorder(.pointer)
        click(&clickFirst, CGPoint(x: 30, y: 25), at: 101)
        XCTAssertEqual(clickFirst.result().steps, [.click(MacroClick(app: app))])
    }

    /// A drag is not played, so places are counted from the first step that is.
    func testPlacesFromThePointerDoNotCountFromADragThatWasLeftOut() {
        var r = recorder(.pointer)
        _ = r.buttonDown(0, at: CGPoint(x: 100, y: 100), modified: false, clickState: 1, app: app, time: 101)
        r.dragged(0, to: CGPoint(x: 400, y: 400))
        r.buttonUp(0, at: CGPoint(x: 400, y: 400), time: 101.05)
        click(&r, CGPoint(x: 400, y: 400), at: 101.1)
        click(&r, CGPoint(x: 410, y: 420), at: 101.2)
        XCTAssertEqual(r.result().steps, [.click(MacroClick(app: app)), .click(MacroClick(x: 10, y: 20, app: app))])
    }

    /// The first click of a double click brings the other app to the front: still one double click.
    func testADoubleClickThatBringsAnotherAppForwardIsOneStep() {
        var r = recorder()
        click(&r, at: 101)
        _ = r.buttonDown(0, at: CGPoint(x: 30, y: 40), modified: false, clickState: 2, app: "com.apple.finder", time: 101.1)
        r.buttonUp(0, at: CGPoint(x: 30, y: 40), time: 101.15)
        XCTAssertEqual(r.result().steps, [.click(MacroClick(x: 30, y: 40, count: 2, app: app))])
    }

    func testItEndsFullWhenADragLetsGoOfTheLastHeldButton() {
        var r = recorder(room: 2)
        click(&r, .zero, at: 101)
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 2, app: app, time: 101.1)
        press(&r, "a", at: 101.2)
        XCTAssertNil(r.end, "the button is still down")
        r.dragged(0, to: CGPoint(x: 40, y: 0))
        XCTAssertEqual(r.end, .full)
    }

    func testAClickNotAnsweredYetAndOneOutOfAllLimitsAreNeverGuessed() {
        var r = recorder(.window)
        click(&r, at: 101)
        XCTAssertEqual(r.result().steps, [])
        XCTAssertEqual(r.result().leftOut.unplaced, 1)
        var far = recorder(.screen)
        click(&far, CGPoint(x: 1e7, y: 0), at: 101)
        XCTAssertEqual(far.result().steps, [])
        XCTAssertEqual(far.result().leftOut.unplaced, 1)
    }

    func testAnUnknownAppMakesNothing() {
        var r = recorder()
        r.key(key("a"), isRepeat: false, app: nil, pointer: nil, time: 101)
        XCTAssertNil(r.buttonDown(0, at: .zero, modified: false, clickState: 1, app: nil, time: 101))
        r.key(key("a"), isRepeat: false, app: "", pointer: nil, time: 101)
        XCTAssertEqual(r.result().steps, [])
    }

    func testItEndsAfterSixtySecondsAndTakesNothingAfterwards() {
        var r = recorder()
        press(&r, "a", at: 159.9)
        XCTAssertNil(r.end)
        press(&r, "b", at: 160)
        XCTAssertEqual(r.end, .time)
        press(&r, "c", at: 161)
        click(&r, at: 161)
        XCTAssertEqual(r.result().steps, [.key(combo: key("a"), app: app)])
        XCTAssertFalse(r.check(now: 100), "over stays over")
    }

    func testTheFirstReasonStays() {
        var r = recorder()
        r.finish(.paused)
        r.finish(.stopped)
        XCTAssertEqual(r.result().end, .paused)
    }

    func testTwoHundredStepsPausesAmongThem() {
        var r = recorder()
        var time = 100.0
        while r.end == nil {
            time += 0.26
            press(&r, "a", at: time)
        }
        XCTAssertEqual(r.end, .full)
        let steps = r.result().steps
        XCTAssertEqual(steps.count, 199, "the next key would need a pause and a step")
        XCTAssertTrue(Macro(steps: steps).isStorable)

        var quick = recorder()
        for _ in 0..<250 { press(&quick, "a", at: 101) }
        XCTAssertEqual(quick.end, .full)
        XCTAssertEqual(quick.result().steps.count, 200)
    }

    func testTheRoomThatIsLeftIsTheLimit() {
        var r = recorder(room: 3)
        press(&r, "a", at: 101)
        press(&r, "b", at: 102)
        XCTAssertEqual(r.end, .full)
        XCTAssertEqual(r.result().steps.count, 3)
        XCTAssertEqual(recorder(room: 0).end, .full)
    }

    func testTheClickThatFillsItIsStillSeenLetGo() {
        var r = recorder(room: 1)
        _ = r.buttonDown(0, at: .zero, modified: false, clickState: 1, app: app, time: 101)
        XCTAssertNil(r.end)
        r.buttonUp(0, at: .zero, time: 101.1)
        XCTAssertEqual(r.end, .full)
        XCTAssertEqual(r.result().steps, [.click(MacroClick(app: app))])
    }

    /// Any stream of events with an end at any moment: the result is always storable (or empty) and nothing changes
    /// after the end. `MODEL_SEED=n swift test --filter MacroRecorderTests` replays one run.
    func testRandomStreamsAlwaysGiveAStorableMacroAndNothingAfterTheEnd() {
        let chosen = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap(UInt64.init)
        for seed in chosen.map({ [$0] }) ?? (1...800).map({ $0 }) {
            var random = SeededRandom(seed: seed)
            let origin = MacroOrigin.allCases.randomElement(using: &random)!
            let room = Bool.random(using: &random) ? Int.random(in: 0...6, using: &random) : 200
            var r = MacroRecorder(origin: origin, room: room, startedAt: 100)
            var time = 100.0
            var asked: [Int] = []
            var after: MacroRecording?
            for _ in 0..<Int.random(in: 1...500, using: &random) {
                time += [0, 0.01, 0.2, 0.3, 1, 5, 40].randomElement(using: &random)! * (Int.random(in: 0...3, using: &random) == 0 ? 1 : 0.1)
                let point = CGPoint(x: [0, 2, 9, 300, -40, 2e6].randomElement(using: &random)!, y: Double.random(in: 0...3, using: &random))
                let number = Int.random(in: 0...4, using: &random)
                let name: String? = [app, "test.other", nil].randomElement(using: &random)!
                switch Int.random(in: 0...9, using: &random) {
                case 0: r.key(key("a"), isRepeat: Bool.random(using: &random), app: name, pointer: point, time: time)
                case 1, 2:
                    if let id = r.buttonDown(number, at: point, modified: Int.random(in: 0...5, using: &random) == 0,
                                             clickState: Int.random(in: 0...5, using: &random), app: name, time: time) { asked.append(id) }
                case 3: r.dragged(number, to: point)
                case 4, 5: r.buttonUp(number, at: point, time: time)
                case 6: if let id = asked.randomElement(using: &random) { r.resolve(id, origin: Bool.random(using: &random) ? nil : .zero) }
                case 7: r.specialKey(isRepeat: Bool.random(using: &random), time: time)
                case 8: if Int.random(in: 0...20, using: &random) == 0 { r.finish(MacroRecordingEnd.allCases.randomElement(using: &random)!) }
                default: r.excluded(time: time)
                }
                XCTAssertLessThanOrEqual(r.stepCount, room, "seed \(seed)")
                let result = r.result()
                XCTAssertTrue(result.steps.isEmpty || Macro(steps: result.steps).isStorable, "seed \(seed)")
                XCTAssertLessThanOrEqual(result.steps.count, room, "seed \(seed)")
                if r.isOver {
                    // Only a window's answer may still come in.
                    if after == nil { after = result }
                    XCTAssertEqual(result.end, after?.end, "seed \(seed)")
                    // Every press is a step or counted: a late answer moves one from a count to a step, or between counts.
                    func things(_ recording: MacroRecording) -> Int {
                        recording.steps.filter { !$0.isPause }.count + recording.leftOut.unplaced + recording.leftOut.drags
                    }
                    XCTAssertLessThanOrEqual(things(result), things(after!), "seed \(seed): something new after the end")
                }
            }
        }
    }

    func testEveryEndASomeoneSeesHasASentence() {
        for end in MacroRecordingEnd.allCases {
            XCTAssertEqual(end.message == nil, end == .quit || end == .dismissed, "\(end)")
        }
    }
}
