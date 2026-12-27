import XCTest
@testable import DexterityCore

/// Mouse keys (#114, ADR-0061 part 1): the targets and their settings, the movement, the buttons, the screens, and the arbiter's
/// begins and ends on hand-written timelines. Space (49) holds a layer; I (34) moves up, U (32) is the left button, E (14) too.
final class MouseKeyTests: XCTestCase {
    private let space: UInt16 = 49
    private let i: UInt16 = 34, u: UInt16 = 32, e: UInt16 = 14, h: UInt16 = 4
    private let x: UInt16 = 7  // not of the layer
    private let escape: UInt16 = 53

    private var remaps: [LayerRemap] {
        [LayerRemap(from: "i", to: "mouse.up"), LayerRemap(from: "u", to: "mouse.click"), LayerRemap(from: "e", to: "mouse.click"),
         LayerRemap(from: "h", to: "left")]
    }

    private func settings(toggles: Bool = false, offAfter: Double = 30) -> LayerSettings {
        LayerSettings(layers: [Layer(key: "space", tap: .escape, remaps: remaps, toggles: toggles, offAfter: offAfter)])
    }

    private struct Run {
        var arbiter: KeyArbiter
        var world = KeyWorld()
        var mouse: [String] = []
        mutating func send(_ event: KeyEvent, canWait: Bool = true) -> KeyDecision {
            let decision = arbiter.handle(event, canWait: canWait)
            world.apply(decision, to: event)
            note()
            return decision
        }
        mutating func note() {
            for change in arbiter.takeMouseChanges() {
                switch change {
                case .began(let target, _): mouse.append("+\(target.rawValue.dropFirst(6))")
                case .ended(let target, _): mouse.append("-\(target.rawValue.dropFirst(6))")
                case .modifiers: mouse.append("~")
                }
            }
        }
        mutating func take() -> [String] { defer { mouse = [] }; return mouse }
    }

    private func start(toggles: Bool = false, offAfter: Double = 30) -> Run {
        Run(arbiter: KeyArbiter(recognizers: settings(toggles: toggles, offAfter: offAfter).recognizers()))
    }

    /// A tap of Space, on a toggling layer.
    private func switchOn(_ r: inout Run, at time: Double) {
        XCTAssertEqual(r.send(.down(space, at: time)), .swallow)
        XCTAssertEqual(r.send(.up(space, at: time + 0.05)), .swallow)
        XCTAssertEqual(r.arbiter.switchedLayerCode, space)
    }

    private func assertNothingOn(_ r: Run, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(r.arbiter.isIdle, "idle", file: file, line: line)
        XCTAssertNil(r.arbiter.switchedLayerCode, file: file, line: line)
        XCTAssertFalse(r.arbiter.hasMouseWork, file: file, line: line)
        XCTAssertEqual(r.world.down, [], "no key down", file: file, line: line)
    }

    // MARK: Settings

    func testEveryTargetIsAStringNoKeyCanHaveAndSurvivesTheFile() throws {
        for target in MouseKeyTarget.allCases {
            XCTAssertNil(LayerSettings.remapCode(for: target.rawValue), "an older version keeps it as an unknown key and never runs it")
            XCTAssertNil(KeyCodes.code(for: target.rawValue))
        }
        let saved = settings(toggles: true, offAfter: 45)
        let read = try JSONDecoder().decode(LayerSettings.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(read, saved)
        XCTAssertEqual(read.layers[0].remaps[1].mouseTarget, .leftClick)
    }

    func testAFileWithoutTheNewFieldsReadsAsBefore() throws {
        let json = #"{"layers":[{"key":"space","tap":"escape","remaps":[{"from":"h","to":"left"}]}]}"#
        let read = try JSONDecoder().decode(LayerSettings.self, from: Data(json.utf8))
        XCTAssertFalse(read.layers[0].toggles)
        XCTAssertEqual(read.layers[0].offAfter, 30)
        XCTAssertEqual(read.pointerSpeed, MouseKeySpeed.defaultTop)
        XCTAssertFalse(read.usesMouse)
    }

    func testNumbersOutOfRangeAreBroughtIn() {
        let settings = LayerSettings(layers: [Layer(key: "space", toggles: true, offAfter: 1)], pointerSpeed: 1e9, pointerRamp: -1)
        XCTAssertEqual(settings.layers[0].offAfter, 5)
        XCTAssertEqual(Layer(key: "space", offAfter: 900).offAfter, 300)
        XCTAssertEqual(settings.pointerSpeed, 4000)
        XCTAssertEqual(settings.pointerRamp, 0.1)
        XCTAssertEqual(MouseKeySpeed(top: .nan).top, MouseKeySpeed.defaultTop)
    }

    func testATogglingLayersTapTypesNothingWhateverTheFileSays() {
        XCTAssertEqual(Layer(key: "space", tap: .escape, toggles: true).tap, .nothing)
        XCTAssertEqual(Layer(key: "space", tap: .itself, toggles: true).tap, .nothing)
    }

    func testAMouseRemapWithModifiersIsOffAndShown() {
        let layers = LayerSettings(layers: [Layer(key: "space", remaps: [
            LayerRemap(from: "u", to: "mouse.click", modifiers: [.cmd]), LayerRemap(from: "i", to: "mouse.up")])])
        XCTAssertEqual(layers.problems(remaps: [], holders: [], tapHold: []).map(\.reason), [.mouseModifiers])
        XCTAssertEqual(layers.effective(remaps: [], holders: [], tapHold: []).layers[0].remaps.map(\.from), ["i"])
        XCTAssertEqual(layers.layers[0].remaps[0].modifiers, [.cmd], "kept as the file says")
    }

    func testNumberPadKeysCanBeRemapped() {
        for name in LayerSettings.keypadKeys {
            XCTAssertNotNil(LayerSettings.remapCode(for: name), name)
            XCTAssertFalse(LayerSettings.displayName(for: name).lowercased().hasPrefix("keycode"), name)
        }
        XCTAssertTrue(Set(LayerSettings.keypadKeys).isSubset(of: LayerSettings.remapKeys))
    }

    func testEveryReadyMadeLayerWorksWithNoProblem() {
        for preset in MouseLayerPreset.allCases {
            let layers = LayerSettings(layers: [preset.layer(key: "space")])
            XCTAssertEqual(layers.problems(remaps: [], holders: [], tapHold: []), [], "\(preset)")
            XCTAssertEqual(layers.recognizers().count, 1)
            XCTAssertTrue(layers.usesMouse)
        }
        let ijkl = Dictionary(uniqueKeysWithValues: MouseLayerPreset.ijkl.layer(key: "space").remaps.map { ($0.from, $0.mouseTarget!) })
        XCTAssertEqual(ijkl, ["i": .moveUp, "j": .moveLeft, "k": .moveDown, "l": .moveRight, "u": .leftClick, "o": .rightClick,
                              "h": .scrollUp, "n": .scrollDown, "f": .slower])
    }

    // MARK: Movement

    func testAShortPressMovesExactlyOnePoint() {
        var motion = PointerMotion()
        XCTAssertEqual(motion.press(.moveRight), .init(x: 1))
        var moved = 0
        for _ in 0..<12 { moved += motion.advance(1.0 / 90).x }  // 0.13 s, inside the delay
        XCTAssertEqual(moved, 0)
        motion.release(.moveRight)
        XCTAssertFalse(motion.isMoving)
    }

    func testTheSpeedGrowsToTheTopAndFractionsAreNotLost() {
        func distance(steps: Int, seconds: Double) -> Int {
            var motion = PointerMotion(speed: MouseKeySpeed(top: 1000, ramp: 1))
            _ = motion.press(.moveRight)
            var total = 0
            for _ in 0..<steps { total += motion.advance(seconds / Double(steps)).x }
            return total
        }
        // Delay 0.15, then 60 to 1000 points a second in 1 s (530 points), then 1000 a second.
        let expected = 530 + 1000
        XCTAssertEqual(Double(distance(steps: 215, seconds: 2.15)), Double(expected), accuracy: 2)
        XCTAssertEqual(Double(distance(steps: 1000, seconds: 2.15)), Double(expected), accuracy: 2, "tiny steps lose nothing")
    }

    func testDiagonalsAreNotFasterAndOppositesCancel() {
        func run(_ targets: [MouseKeyTarget]) -> (Int, Int) {
            var motion = PointerMotion(speed: MouseKeySpeed(top: 1000, ramp: 0.1))
            for target in targets { _ = motion.press(target) }
            var x = 0, y = 0
            for _ in 0..<100 {
                let step = motion.advance(0.01)
                x += step.x
                y += step.y
            }
            return (x, y)
        }
        let straight = run([.moveRight]).0
        let diagonal = run([.moveRight, .moveDown])
        XCTAssertEqual(diagonal.0, diagonal.1)
        XCTAssertEqual((Double(diagonal.0 * diagonal.0 + diagonal.1 * diagonal.1)).squareRoot(), Double(straight), accuracy: 3)
        let cancelled = run([.moveRight, .moveLeft])
        XCTAssertEqual(cancelled.0, 0)
        XCTAssertEqual(run([.moveRight, .slower]).0, straight / 5, accuracy: 2)
    }

    func testALateStepIsCapped() {
        var motion = PointerMotion(speed: MouseKeySpeed(top: 1000, ramp: 0.1))
        _ = motion.press(.moveRight)
        for _ in 0..<50 { _ = motion.advance(0.02) }
        XCTAssertLessThanOrEqual(motion.advance(30).x, Int(1000 * PointerMotion.longestStep) + 1)
        XCTAssertEqual(motion.advance(-1), .init())
        XCTAssertEqual(motion.advance(.nan), .init())
    }

    func testScrolling() {
        var motion = PointerMotion()
        XCTAssertEqual(motion.press(.scrollUp), .init(scrollY: 16))
        var total = 0
        for _ in 0..<100 { total += motion.advance(0.01).scrollY }
        XCTAssertGreaterThan(total, 100)
        motion.release(.scrollUp)
        XCTAssertEqual(motion.press(.scrollDown), .init(scrollY: -16))
        motion.releaseAll()
        XCTAssertEqual(motion.press(.scrollLeft), .init(scrollX: 16))
    }

    // MARK: Buttons

    func testClickCountsAndWhatIsHeld() {
        var buttons = MouseButtonState()
        XCTAssertEqual(buttons.press(.left, at: 10, x: 5, y: 5, doubleClickTime: 0.5), 1)
        XCTAssertNil(buttons.press(.left, at: 10.1, x: 5, y: 5, doubleClickTime: 0.5), "held already")
        XCTAssertEqual(buttons.release(.left), 1)
        XCTAssertNil(buttons.release(.left), "letting go twice is safe")
        XCTAssertEqual(buttons.press(.left, at: 10.3, x: 6, y: 5, doubleClickTime: 0.5), 2)
        _ = buttons.release(.left)
        XCTAssertEqual(buttons.press(.left, at: 10.6, x: 6, y: 5, doubleClickTime: 0.5), 3)
        _ = buttons.release(.left)
        XCTAssertEqual(buttons.press(.left, at: 12, x: 6, y: 5, doubleClickTime: 0.5), 1, "too late")
        _ = buttons.release(.left)
        XCTAssertEqual(buttons.press(.left, at: 12.1, x: 60, y: 5, doubleClickTime: 0.5), 1, "too far")
        XCTAssertEqual(buttons.press(.right, at: 12.2, x: 60, y: 5, doubleClickTime: 0.5), 1, "another button")
        XCTAssertEqual(buttons.dragging, .left)
    }

    // MARK: Screens

    func testThePointerStaysOnTheScreens() {
        // Two displays with a gap between them, the right one lower.
        let screens = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 150, y: 50, width: 100, height: 100)]
        func clamp(_ to: CGPoint, _ from: CGPoint) -> CGPoint { ScreenClamp.clamp(to, from: from, screens: screens) }
        XCTAssertEqual(clamp(CGPoint(x: 50, y: 50), CGPoint(x: 49, y: 50)), CGPoint(x: 50, y: 50))
        XCTAssertEqual(clamp(CGPoint(x: 120, y: 60), CGPoint(x: 99, y: 60)), CGPoint(x: 99, y: 60), "not into the gap")
        XCTAssertEqual(clamp(CGPoint(x: -5, y: 130), CGPoint(x: 0, y: 99)), CGPoint(x: 0, y: 99))
        XCTAssertEqual(clamp(CGPoint(x: 155, y: 60), CGPoint(x: 99, y: 60)), CGPoint(x: 155, y: 60), "a step that reaches the other screen")
        XCTAssertEqual(clamp(CGPoint(x: 1000, y: 1000), CGPoint(x: 120, y: 0)), CGPoint(x: 99, y: 99), "from nowhere: the nearest screen")
        // Side by side: along the bottom edge from one screen onto the other.
        let pair = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 100, y: 0, width: 100, height: 100)]
        XCTAssertEqual(ScreenClamp.clamp(CGPoint(x: 104, y: 104), from: CGPoint(x: 99, y: 99), screens: pair), CGPoint(x: 104, y: 99))
        XCTAssertEqual(ScreenClamp.clamp(CGPoint(x: 9, y: 9), from: CGPoint(x: 1, y: 1), screens: []), CGPoint(x: 1, y: 1))
    }

    // MARK: The arbiter, a held layer

    func testAMouseKeyIsSwallowedWithItsRepeatsAndUp() {
        var r = start()
        XCTAssertEqual(r.send(.down(space, at: 1.00)), .swallow)
        XCTAssertEqual(r.send(.down(u, at: 1.01)), .swallow)
        XCTAssertEqual(r.take(), [], "the layer is not on yet")
        XCTAssertEqual(r.arbiter.timeUp(now: 1.25), [])
        r.note()
        XCTAssertEqual(r.take(), ["+click"])
        XCTAssertEqual(r.send(.down(u, at: 1.30, isRepeat: true)), .swallow)
        XCTAssertEqual(r.take(), [], "a repeat does nothing more")
        XCTAssertEqual(r.send(.up(u, at: 1.40)), .swallow)
        XCTAssertEqual(r.take(), ["-click"])
        XCTAssertEqual(r.send(.down(i, at: 1.50)), .swallow)
        XCTAssertEqual(r.send(.down(x, at: 1.55)), .pass)
        XCTAssertEqual(r.send(.up(x, at: 1.56)), .pass)
        XCTAssertEqual(r.send(.up(space, at: 1.60)), .swallow)
        XCTAssertEqual(r.take(), ["+up", "-up"], "the end of the layer ends it")
        XCTAssertEqual(r.send(.down(i, at: 1.65, isRepeat: true)), .swallow, "the key still down stays taken")
        XCTAssertEqual(r.send(.up(i, at: 1.70)), .swallow)
        XCTAssertEqual(r.take(), [])
        assertNothingOn(r)
    }

    func testTwoKeysOfOneTargetKeepItOnUntilTheLastIsUp() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.arbiter.timeUp(now: 1.25)
        _ = r.send(.down(u, at: 1.30))
        _ = r.send(.down(e, at: 1.31))
        XCTAssertEqual(r.take(), ["+click"])
        _ = r.send(.up(u, at: 1.40))
        XCTAssertEqual(r.take(), [])
        _ = r.send(.up(e, at: 1.41))
        XCTAssertEqual(r.take(), ["-click"])
    }

    func testALostUpHealsAtTheNextPress() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.arbiter.timeUp(now: 1.25)
        _ = r.send(.down(u, at: 1.30))
        XCTAssertEqual(r.send(.down(u, at: 2.00)), .swallow)
        XCTAssertEqual(r.take(), ["+click", "-click", "+click"])
        _ = r.send(.up(u, at: 2.10))
        XCTAssertEqual(r.take(), ["-click"])
    }

    func testEveryEndLetsGo() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.arbiter.timeUp(now: 1.25)
        _ = r.send(.down(u, at: 1.30))
        _ = r.send(.down(i, at: 1.31))
        _ = r.take()
        XCTAssertEqual(r.arbiter.endAll(), [])
        r.note()
        XCTAssertEqual(r.take().sorted(), ["-click", "-up"])
        XCTAssertFalse(r.arbiter.hasMouseWork)
        XCTAssertEqual(r.send(.down(u, at: 1.40, isRepeat: true)), .swallow, "a held key does not start typing after an end")
        XCTAssertEqual(r.arbiter.endAll(), [])
        r.note()
        XCTAssertEqual(r.take(), [])
    }

    func testCommandHeldByTheUserGoesWithTheClick() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.arbiter.timeUp(now: 1.25)
        let command: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]
        _ = r.send(KeyEvent(code: 55, kind: .flagsChanged, flags: command, time: 1.3))
        _ = r.arbiter.handle(.down(u, at: 1.35, flags: command))
        guard case .began(.leftClick, let flags)? = r.arbiter.takeMouseChanges().first else { return XCTFail("no click") }
        XCTAssertTrue(flags.contains(.command))
        _ = r.send(KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: 1.4))
        XCTAssertEqual(r.take(), ["~"])
    }

    private func flagsOf(_ changes: [MouseKeyChange]) -> [String] {
        changes.map { change in
            func text(_ flags: KeyFlags) -> String { flags.contains(.shift) ? "shift" : "none" }
            switch change {
            case .began(_, let flags): return "+" + text(flags)
            case .ended(_, let flags): return "-" + text(flags)
            case .modifiers(let flags): return "~" + text(flags)
            }
        }
    }

    /// A tap-hold key becomes Shift by its time alone, in the middle of a drag: the drag goes on with it, and so does the button's up.
    func testAModifierThatBeginsByItsTimeGoesWithTheDrag() {
        let tapHold = KeyPressSettings(tapHold: [TapHoldKey(key: "f", modifiers: [.shift])], holdTime: 0.2)
        var arbiter = KeyArbiter(recognizers: tapHold.recognizers(triggers: []) + settings(toggles: true).recognizers())
        _ = arbiter.handle(.down(space, at: 1.00))
        _ = arbiter.handle(.up(space, at: 1.05))
        _ = arbiter.handle(.down(u, at: 1.10))
        _ = arbiter.handle(.down(3, at: 1.20))
        XCTAssertEqual(flagsOf(arbiter.takeMouseChanges()), ["+none"])
        _ = arbiter.timeUp(now: 1.45)
        XCTAssertEqual(flagsOf(arbiter.takeMouseChanges()), ["~shift"])
        _ = arbiter.handle(.up(u, at: 1.60))
        XCTAssertEqual(flagsOf(arbiter.takeMouseChanges()), ["-shift"])
    }

    /// The button goes up with the modifiers of the moment, also when an end lets it go.
    func testTheButtonGoesUpWithTheModifiersOfTheMoment() {
        let shift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        for byEnd in [false, true] {
            var arbiter = start().arbiter
            _ = arbiter.handle(.down(space, at: 1.00))
            _ = arbiter.timeUp(now: 1.25)
            _ = arbiter.handle(.down(u, at: 1.30))
            _ = arbiter.takeMouseChanges()
            if byEnd { _ = arbiter.endAll(flags: shift) } else { _ = arbiter.handle(.up(u, at: 1.40, flags: shift)) }
            XCTAssertEqual(flagsOf(arbiter.takeMouseChanges()), ["-shift"], "by an end: \(byEnd)")
        }
    }

    /// A modifier pressed alone during a drag by a key is not alone.
    func testAModifierTapDuringADragIsNoTap() {
        let trigger = Trigger.modifierTap(key: .rightCommand)
        for dragging in [false, true] {
            var arbiter = KeyArbiter(recognizers: settings(toggles: true).recognizers(),
                                     modifierTaps: [ModifierTapWatcher(key: .rightCommand, limit: 0.3, trigger: trigger)])
            arbiter.canFire = { _ in true }
            arbiter.modifierTapMayFire = { _ in true }
            _ = arbiter.handle(.down(space, at: 1.00))
            _ = arbiter.handle(.up(space, at: 1.05))
            if dragging { _ = arbiter.handle(.down(u, at: 2.00)) }
            _ = arbiter.handle(KeyEvent(code: 54, kind: .flagsChanged, flags: [.command, KeyFlags(rawValue: 0x10)], time: 6.00))
            _ = arbiter.handle(KeyEvent(code: 54, kind: .flagsChanged, flags: [], time: 6.10))
            XCTAssertEqual(arbiter.takeTriggers(), dragging ? [] : [trigger], "dragging: \(dragging)")
        }
    }

    // MARK: The arbiter, a layer switched on by a tap

    func testATapSwitchesItOnAndAnotherOff() {
        var r = start(toggles: true)
        switchOn(&r, at: 1.0)
        XCTAssertEqual(r.send(.down(i, at: 2.0)), .swallow)
        XCTAssertEqual(r.send(.up(i, at: 2.1)), .swallow)
        XCTAssertEqual(r.take(), ["+up", "-up"])
        XCTAssertEqual(r.send(.down(x, at: 2.2)), .pass)
        XCTAssertEqual(r.send(.up(x, at: 2.3)), .pass)
        XCTAssertEqual(r.send(.down(space, at: 3.0)), .swallow)
        XCTAssertNil(r.arbiter.switchedLayerCode)
        XCTAssertEqual(r.send(.up(space, at: 3.1)), .swallow)
        XCTAssertEqual(r.send(.down(i, at: 3.2)), .pass)
        XCTAssertEqual(r.send(.up(i, at: 3.3)), .pass)
        assertNothingOn(r)
    }

    func testEscapeSwitchesItOffAndIsSwallowedWithItsUp() {
        var r = start(toggles: true)
        switchOn(&r, at: 1.0)
        _ = r.send(.down(u, at: 1.5))
        XCTAssertEqual(r.send(.down(escape, at: 2.0)), .swallow)
        XCTAssertEqual(r.take(), ["+click", "-click"])
        XCTAssertEqual(r.send(.up(escape, at: 2.1)), .swallow)
        XCTAssertEqual(r.send(.up(u, at: 2.2)), .swallow)
        XCTAssertEqual(r.send(.down(escape, at: 3.0)), .pass)
        XCTAssertEqual(r.send(.up(escape, at: 3.1)), .pass)
        assertNothingOn(r)
    }

    func testItGoesOffAfterItsTimeWithoutAKeyOfIt() {
        var r = start(toggles: true, offAfter: 10)
        switchOn(&r, at: 1.0)
        _ = r.send(.down(i, at: 5.0))
        _ = r.send(.up(i, at: 6.0))
        _ = r.send(.down(x, at: 14.0))  // another key does not keep it on
        _ = r.send(.up(x, at: 14.1))
        XCTAssertEqual(r.arbiter.deadline!, 16.0, accuracy: 0.001)
        _ = r.arbiter.timeUp(now: 15.9)
        XCTAssertNotNil(r.arbiter.switchedLayerCode)
        _ = r.arbiter.timeUp(now: 16.0)
        XCTAssertNil(r.arbiter.switchedLayerCode)
        XCTAssertEqual(r.send(.down(i, at: 16.5)), .pass)
    }

    func testAHeldKeyOfItKeepsItOnButNotForEver() {
        var r = start(toggles: true, offAfter: 5)
        switchOn(&r, at: 1.0)
        _ = r.send(.down(u, at: 2.0))
        _ = r.arbiter.timeUp(now: 31.9)
        XCTAssertNotNil(r.arbiter.switchedLayerCode)
        _ = r.arbiter.timeUp(now: 32.0)
        r.note()
        XCTAssertNil(r.arbiter.switchedLayerCode, "a lost up: off after all")
        XCTAssertEqual(r.take(), ["+click", "-click"])
    }

    func testKeysThatMayNotWaitAndEveryEndSwitchItOff() {
        var r = start(toggles: true)
        switchOn(&r, at: 1.0)
        XCTAssertEqual(r.send(.down(i, at: 1.5), canWait: false), .pass)
        XCTAssertNil(r.arbiter.switchedLayerCode)
        _ = r.send(.up(i, at: 1.6))
        switchOn(&r, at: 2.0)
        XCTAssertEqual(r.arbiter.endAll(), [])
        assertNothingOn(r)
    }

    func testARollOverTheLayerKeyTypesAndSwitchesNothing() {
        var r = start(toggles: true)
        XCTAssertEqual(r.send(.down(space, at: 1.00)), .swallow)
        XCTAssertEqual(r.send(.down(x, at: 1.03)), .swallow)
        _ = r.send(.up(space, at: 1.06))
        _ = r.send(.up(x, at: 1.09))
        XCTAssertNil(r.arbiter.switchedLayerCode)
        XCTAssertEqual(r.world.log.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }, ["7d", "7u"])
    }

    func testALostUpOfTheLayerKeyNeverSwitchesItOn() {
        var r = start(toggles: true)
        _ = r.send(.down(space, at: 1.0))
        _ = r.arbiter.timeUp(now: 1.3)  // held: the layer is on as a held one
        XCTAssertNil(r.arbiter.switchedLayerCode)
        XCTAssertEqual(r.send(.down(space, at: 5.0)), .swallow, "the next press closes the old one")
        XCTAssertNil(r.arbiter.switchedLayerCode)
        _ = r.send(.up(space, at: 5.05))
        XCTAssertEqual(r.arbiter.switchedLayerCode, space)
    }

    func testHeldItWorksAsBeforeAndSwitchesNothing() {
        var r = start(toggles: true)
        _ = r.send(.down(space, at: 1.0))
        _ = r.arbiter.timeUp(now: 1.3)
        _ = r.send(.down(u, at: 1.4))
        _ = r.send(.up(u, at: 1.5))
        XCTAssertEqual(r.send(.up(space, at: 1.6)), .swallow)
        XCTAssertEqual(r.take(), ["+click", "-click"])
        assertNothingOn(r)
    }

    func testCommandWithTheLayerKeyStaysAShortcut() {
        var r = start(toggles: true)
        switchOn(&r, at: 1.0)
        let command: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]
        _ = r.send(KeyEvent(code: 55, kind: .flagsChanged, flags: command, time: 1.5))
        XCTAssertEqual(r.send(.down(space, at: 1.6, flags: command)), .pass)
        XCTAssertEqual(r.arbiter.switchedLayerCode, space)
    }

    func testWithoutAMouseKeyNothingAsksTheEngineForAnything() {
        var arbiter = KeyArbiter(recognizers: LayerSettings(layers: [Layer(key: "space", remaps: [LayerRemap(from: "h", to: "left")])]).recognizers())
        _ = arbiter.handle(.down(space, at: 1.0))
        _ = arbiter.handle(.down(h, at: 1.01))
        _ = arbiter.handle(.up(h, at: 1.02))
        _ = arbiter.handle(.up(space, at: 1.03))
        XCTAssertEqual(arbiter.takeMouseChanges(), [])
        XCTAssertNil(arbiter.switchedLayerCode)
        XCTAssertFalse(arbiter.hasMouseWork)
    }

    // MARK: Privacy

    func testTheMouseKeyFilesDoNotLog() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        for file in ["DexterityCore/Keyboard/MouseKeys.swift", "DexterityEngine/Input/MouseKeys.swift",
                     "DexterityEngine/Input/LayerSignFeed.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.isEmpty)
            for word in ["dexLog", "print(", "NSLog", "os_log", "Logger("] { XCTAssertFalse(text.contains(word), "\(file): \(word)") }
        }
    }
}
