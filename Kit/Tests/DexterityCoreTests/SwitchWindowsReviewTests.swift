import XCTest
@testable import DexterityCore

/// Review fixes of #88: what the visualizer says for one finger, which rules warn about taking each other's place.
final class SwitchWindowsReviewTests: XCTestCase {
    func testTheEdgeSlideSpeaksOfOneFingerInEveryLanguage() {
        let edge = Trigger.trackpadEdgeSlide(edge: .right)
        let slide = Trigger.trackpadSlide(fingers: 4, axis: .vertical)
        for windows in [false, true] {
            for ended in [nil, GestureEndReason.lifted] {
                let one = SlideReadout(trigger: edge, progress: 0.25, ended: ended, switchesWindows: windows).sentence
                let many = SlideReadout(trigger: slide, progress: 0.25, ended: ended, switchesWindows: windows).sentence
                if windows || ended == .lifted {
                    XCTAssertFalse(one.contains("fingers"), one)
                    XCTAssertTrue(many.contains("fingers"), many)
                }
                for language in ["de", "fr", "uk", "pl", "es", "ru"] where windows || ended == .lifted {
                    Loc.$override.withValue(language) {
                        let translated = SlideReadout(trigger: edge, progress: 0.25, ended: ended, switchesWindows: windows).sentence
                        XCTAssertNotEqual(translated, one, language)
                        XCTAssertFalse(translated.isEmpty)
                    }
                }
            }
        }
        // Interrupted and "so far" are true for any count: unchanged.
        XCTAssertEqual(SlideReadout(trigger: edge, progress: 0.25).sentence.contains("fingers"), false)
    }

    func testASlideOrTurnNoArbiterArmsWarnsAboutNothing() {
        let all = AppScope(only: nil, except: nil)
        let swipe2 = Rule(name: "Swipe", trigger: .trackpadSwipe(fingers: 2, direction: .up), actions: [.hideFrontApp])
        XCTAssertTrue(RuleWarnings.takenOver(trigger: .trackpadSlide(fingers: 2, axis: .vertical), scope: all, excluding: nil, in: [swipe2]).isEmpty)
        let slide2 = Rule(name: "Slide", trigger: .trackpadSlide(fingers: 2, axis: .vertical), actions: [.adjustLevel(level: .volume)])
        XCTAssertTrue(RuleWarnings.takenOver(trigger: .trackpadSwipe(fingers: 2, direction: .up), scope: all, excluding: nil, in: [slide2]).isEmpty)
        let swipe3 = Rule(name: "Swipe", trigger: .trackpadSwipe(fingers: 3, direction: .up), actions: [.hideFrontApp])
        XCTAssertEqual(RuleWarnings.takenOver(trigger: .trackpadSlide(fingers: 3, axis: .vertical), scope: all, excluding: nil, in: [swipe3]).count, 1)
        let rotate1 = Rule(name: "Rotate", trigger: .trackpadRotate(fingers: 1, direction: .clockwise), actions: [.hideFrontApp])
        XCTAssertTrue(RuleWarnings.rotationsTakenOver(trigger: .trackpadTurn(fingers: 1), scope: all, excluding: nil, in: [rotate1]).isEmpty)
        let turn1 = Rule(name: "Turn", trigger: .trackpadTurn(fingers: 1), actions: [.adjustLevel(level: .volume)])
        XCTAssertTrue(RuleWarnings.rotationsTakenOver(trigger: .trackpadRotate(fingers: 1, direction: .clockwise), scope: all, excluding: nil, in: [turn1]).isEmpty)
        let rotate2 = Rule(name: "Rotate", trigger: .trackpadRotate(fingers: 2, direction: .clockwise), actions: [.hideFrontApp])
        XCTAssertEqual(RuleWarnings.rotationsTakenOver(trigger: .trackpadTurn(fingers: 2), scope: all, excluding: nil, in: [rotate2]).count, 1)
    }

    func testALevelSlideLaterInTheSameTouchDoesNotInheritAWindowSwitch() {
        let diagnostics = TouchDiagnostics(settings: GestureSettings())
        let frame = TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)], device: 1)
        let trigger = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)
        var real = TouchDiagnostics.Real()
        real.slide = SlideReadout(trigger: trigger, progress: 0, switchesWindows: true)
        _ = diagnostics.observe(frame, real: real)
        real.slide = SlideReadout(trigger: trigger, progress: 0.3, ended: .lifted)
        XCTAssertEqual(diagnostics.observe(frame, real: real).slide?.switchesWindows, true, "its own end still says so")
        // The same touch goes on and a level slide begins.
        real.slide = SlideReadout(trigger: .trackpadSlide(fingers: 3, axis: .vertical), progress: 0)
        XCTAssertEqual(diagnostics.observe(frame, real: real).slide?.switchesWindows, false)
        real.slide = SlideReadout(trigger: .trackpadSlide(fingers: 3, axis: .vertical), progress: 0.2)
        XCTAssertEqual(diagnostics.observe(frame, real: real).slide?.switchesWindows, false)
    }
}

extension SwitchWindowsReviewTests {
    func testThePanelsContainerIsAsLongAsItsCells() {
        // Cells of 156 (148 + 4 + 4 of padding each side) with 4 between and 10 at each edge.
        XCTAssertEqual(WindowSwitchLayout.length(count: 1, cell: 156, spacing: 4, edge: 10), 176)
        XCTAssertEqual(WindowSwitchLayout.length(count: 3, cell: 156, spacing: 4, edge: 10), 3 * 156 + 2 * 4 + 20)
        XCTAssertEqual(WindowSwitchLayout.length(count: 0, cell: 156, spacing: 4, edge: 10), 20)
    }
}
