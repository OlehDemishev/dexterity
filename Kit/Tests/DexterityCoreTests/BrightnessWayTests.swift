import XCTest
@testable import DexterityCore

/// Where macOS has no brightness, the brightness keys (ADR-0038): which way, the key steps, what is shown.
final class BrightnessWayTests: XCTestCase {
    private let better = BrightnessKeyApp(name: "BetterDisplay", processID: 501)

    private func display(_ id: UInt32, builtIn: Bool = false, asleep: Bool = false, macOS: Bool = false) -> DisplayFacts {
        DisplayFacts(id: id, isBuiltIn: builtIn, isAsleep: asleep, canChangeBrightness: macOS)
    }

    // MARK: - The way

    func testTheBuiltInDisplayComesFirst() {
        let displays = [display(5, macOS: true), display(1, builtIn: true, macOS: true)]
        XCTAssertEqual(BrightnessWay.choose(displays, keyApp: better), .macOS(display: 1))
    }

    func testAnExternalDisplayMacOSCanChangeComesBeforeTheKeys() {
        let displays = [display(1, builtIn: true, asleep: true, macOS: true), display(4), display(5, macOS: true)]
        XCTAssertEqual(BrightnessWay.choose(displays, keyApp: better), .macOS(display: 5))
    }

    func testAnAsleepDisplayIsNotChosen() {
        XCTAssertEqual(BrightnessWay.choose([display(5, asleep: true, macOS: true), display(6)], keyApp: nil), .none)
    }

    /// The owner's Mac mini: one monitor over DisplayPort, macOS has no brightness for it.
    func testTheKeysOnlyWhenAnAppAnswersThem() {
        let lg = [display(3)]
        XCTAssertEqual(BrightnessWay.choose(lg, keyApp: better), .keys(better))
        XCTAssertEqual(BrightnessWay.choose(lg, keyApp: nil), .none)
    }

    func testNoAwakeDisplayNoKeys() {
        XCTAssertEqual(BrightnessWay.choose([], keyApp: better), .none)
        XCTAssertEqual(BrightnessWay.choose([display(3, asleep: true)], keyApp: better), .none)
    }

    func testOnlyBetterDisplayIsKnown() {
        XCTAssertEqual(BrightnessKeyApp.known.map(\.bundleID), ["pro.betterdisplay.BetterDisplay"])
    }

    func testTheKeysAreF14AndF15() {
        XCTAssertEqual(BrightnessKey.down.keyCode, 107)
        XCTAssertEqual(BrightnessKey.up.keyCode, 113)
    }

    func testTargetsTellTheWaysAndAppRestartsApart() {
        XCTAssertEqual(BrightnessWay.macOS(display: 3).target, 3)
        XCTAssertNil(BrightnessWay.none.target)
        let keys = BrightnessWay.keys(better).target
        XCTAssertNotNil(keys)
        XCTAssertNotEqual(keys, BrightnessWay.macOS(display: 501).target)
        XCTAssertNotEqual(keys, BrightnessWay.keys(BrightnessKeyApp(name: "BetterDisplay", processID: 502)).target)
    }

    // MARK: - Steps

    private let step = 1.0 / Double(KeyStepper.pressesPerRange)

    func testSixteenPressesForTheFullRange() {
        var stepper = KeyStepper()
        XCTAssertEqual(stepper.move(to: 1), 16)
        XCTAssertEqual(stepper.move(to: 0), -16)
    }

    func testOnePressPerWholeStep() {
        var stepper = KeyStepper()
        XCTAssertEqual(stepper.move(to: step * 0.9), 0)
        XCTAssertEqual(stepper.move(to: step), 1)
        XCTAssertEqual(stepper.move(to: step * 1.5), 0)
        XCTAssertEqual(stepper.move(to: step * 3.2), 2)
        XCTAssertEqual(stepper.counted, 3)
    }

    func testAFingerTremblingOnABorderPressesOnce() {
        var stepper = KeyStepper()
        var total = 0
        for i in 0..<200 {
            total += stepper.move(to: step + (i.isMultiple(of: 2) ? 0.002 : -0.002))
        }
        XCTAssertEqual(total, 1)
    }

    func testTurningRoundPressesTheOtherKeyAfterOneStepBack() {
        var stepper = KeyStepper()
        XCTAssertEqual(stepper.move(to: step * 2.6), 2)
        // Back from 2.6 to 1.1 steps: not yet a whole step from where the last press was counted (2).
        XCTAssertEqual(stepper.move(to: step * 1.1), 0)
        XCTAssertEqual(stepper.move(to: step * 1.0), -1)
        XCTAssertEqual(stepper.move(to: -step * 2), -3)
    }

    /// The slider counts on every frame, however the presses are delivered: the sum of the presses is that
    /// of the last position, never more, never fewer.
    func testThePressesFollowThePositionWhateverThePath() {
        var stepper = KeyStepper()
        var total = 0
        var position = 0.0
        var random = SystemRandomNumberGenerator()
        for _ in 0..<5_000 {
            position += Double.random(in: -0.03...0.03, using: &random)
            total += stepper.move(to: position)
            XCTAssertEqual(total, stepper.counted)
            XCTAssertLessThan(abs(position * 16 - Double(total)), 1 + 1e-6, "never a whole step behind")
        }
    }

    func testBrokenProgressPressesNothing() {
        var stepper = KeyStepper()
        XCTAssertEqual(stepper.move(to: .nan), 0)
        XCTAssertEqual(stepper.move(to: .infinity), 0)
        XCTAssertEqual(stepper.move(to: 1e12), 0)
        XCTAssertEqual(stepper.counted, 0)
    }

    // MARK: - What is shown

    func testNoIndicatorOfOursForTheKeys() {
        let indicator = LevelIndicator(level: .brightness, reading: .pressesKeys(app: "BetterDisplay", target: 9))
        XCTAssertFalse(indicator.isShown)
        XCTAssertNil(indicator.value)
        XCTAssertTrue(LevelIndicator(level: .brightness, reading: .unavailable(.needsAccessibilityForKeys)).isShown)
        XCTAssertTrue(LevelIndicator(level: .brightness, reading: .available(value: 0.4, muted: false, target: 1)).isShown)
    }

    func testSettingsNamesTheApp() {
        XCTAssertEqual(SystemLevelInfo(level: .brightness, reading: .pressesKeys(app: "BetterDisplay", target: 9)),
                       SystemLevelInfo(level: .brightness, unavailable: nil, pressesKeysFor: "BetterDisplay"))
        XCTAssertEqual(SystemLevelInfo(level: .brightness, reading: .available(value: 1, muted: false, target: 1)),
                       SystemLevelInfo(level: .brightness, unavailable: nil))
        XCTAssertEqual(SystemLevelInfo(level: .brightness, reading: .unavailable(.noAdjustableDisplay)),
                       SystemLevelInfo(level: .brightness, unavailable: .noAdjustableDisplay))
    }

    func testTheAccessibilitySentenceIsTranslated() {
        AccessibilityPane.$override.withValue(.accessibility) { checkTheAccessibilitySentence() }
    }

    private func checkTheAccessibilitySentence() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(LevelUnavailable.needsAccessibilityForKeys.message,
                           "Dexterity needs the “Accessibility” permission to press the brightness keys.")
        }
        Loc.$override.withValue("ru") {
            XCTAssertTrue(LevelUnavailable.needsAccessibilityForKeys.message.contains("Универсальный доступ"))
        }
    }
}
