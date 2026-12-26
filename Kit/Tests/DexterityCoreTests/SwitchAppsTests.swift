import XCTest
@testable import DexterityCore

/// Switching apps with macOS's own switcher, the pure part (#90, ADR-0044): the style's format, its words, the
/// fingerprint, the editor and the panel's refusals.
final class SwitchAppsTests: XCTestCase {
    private let apps = Action.switchWindows(style: .apps, pick: .lift)
    private let windows = Action.switchWindows(style: .windows, pick: .lift)

    func testTheStyleReadsAndWritesAndNeedsNoSchemaBump() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(apps), as: UTF8.self),
                       #"{"switchWindows":{"pick":"lift","style":"apps"}}"#)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(#"{"switchWindows":{"style":"apps","pick":"rest"}}"#.utf8)),
                       .switchWindows(style: .apps, pick: .rest))
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(#"{"switchWindows":{"style":"apps"}}"#.utf8)), apps)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(#"{"switchWindows":{}}"#.utf8)), windows, "the default stays windows")
        XCTAssertEqual(ActionKind.switchWindows.makeDefault(), windows)
        XCTAssertEqual(ConfigSchema.currentVersion, 1)
        XCTAssertEqual(WindowSwitchStyle.allCases, [.windows, .apps])
    }

    func testAnAppsRuleIsWellFormedContinuousAndFollowsApps() {
        for trigger in [Trigger.trackpadSlide(fingers: 5, axis: .horizontal), .trackpadEdgeSlide(edge: .right), .trackpadTurn(fingers: 3)] {
            let rule = Rule(name: "a", trigger: trigger, actions: [apps])
            XCTAssertTrue(rule.isWellFormed, "\(trigger)")
            XCTAssertEqual(rule.followedTarget, .windows(style: .apps, pick: .lift))
            XCTAssertNil(rule.followedLevel)
        }
        XCTAssertTrue(apps.isContinuous)
        XCTAssertFalse(apps.executesCode)
        XCTAssertFalse(Rule(name: "a", trigger: .trackpadSwipe(fingers: 3, direction: .up), actions: [apps]).isWellFormed)
        XCTAssertFalse(Rule(name: "a", trigger: .trackpadSlide(fingers: 3, axis: .vertical), actions: [apps, windows]).isWellFormed)
    }

    func testTheStyleHasItsOwnFingerprintAndNeedsNoApproval() {
        let slide = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)
        let a = Rule(name: "x", trigger: slide, actions: [apps])
        let w = Rule(name: "x", trigger: slide, actions: [windows])
        XCTAssertNotEqual(a.fingerprint, w.fingerprint)
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: a), as: UTF8.self).contains("apps"))
        XCTAssertFalse(a.needsApproval)
    }

    func testTheActionSaysWhatItSwitches() {
        XCTAssertEqual(apps.title, "Switch apps")
        XCTAssertEqual(windows.title, "Switch windows")
        XCTAssertEqual(apps.kind, .switchWindows)
        XCTAssertEqual(apps.windowStyle, .apps)
        XCTAssertEqual(windows.withWindowStyle(.apps), apps)
        XCTAssertEqual(Action.switchWindows(style: .apps, pick: .rest).withWindowPick(.lift), apps)
        XCTAssertEqual(apps.withWindowStyle(.windows), windows)
        XCTAssertNil(Action.hideFrontApp.windowStyle)
        XCTAssertEqual(Action.hideFrontApp.withWindowStyle(.apps), .hideFrontApp)
        XCTAssertEqual(ActionKind.switchWindows.parameter, .windowPick)
    }

    func testTheChoiceIsHonestAboutAppsAndAboutAKilledDexterity() throws {
        XCTAssertNotEqual(WindowSwitchStyle.apps.title, WindowSwitchStyle.windows.title)
        XCTAssertNil(WindowSwitchStyle.windows.note)
        let note = try XCTUnwrap(WindowSwitchStyle.apps.note)
        XCTAssertTrue(note.contains("apps, not windows"))
        XCTAssertTrue(note.contains("stopped by force"))
        XCTAssertTrue(note.contains("Command"))
    }

    func testEveryRefusalHasItsOwnPlainSentenceAndThePanelReadsIt() {
        let texts = AppSwitchRefusal.allCases.map(\.message)
        XCTAssertEqual(Set(texts).count, AppSwitchRefusal.allCases.count)
        for refusal in AppSwitchRefusal.allCases {
            let state = WindowSwitchPanelState.cannotSwitchApps(refusal, axis: .horizontal)
            XCTAssertTrue(state.isOpen)
            XCTAssertEqual(state.accessibilityLabel, refusal.message, "VoiceOver reads the same sentence")
            XCTAssertFalse(refusal.message.isEmpty)
        }
        AccessibilityPane.$override.withValue(.accessibility) {
            XCTAssertEqual(AppSwitchRefusal.accessibility.message, "Dexterity needs the “Accessibility” permission to switch apps.")
        }
    }

    func testSelectionOfApps() {
        // Unbounded above (macOS wraps), clamped at the app you were in.
        var selection = WindowSwitchSelection(pick: .lift, began: 0)
        selection.listReady(count: Int.max)
        XCTAssertEqual(selection.selected, 0)
        XCTAssertTrue(selection.move(to: 1, at: 1))
        XCTAssertEqual(selection.selected, 8)
        XCTAssertTrue(selection.move(to: -3, at: 2))
        XCTAssertEqual(selection.selected, 0, "never below the app you were in")
        XCTAssertEqual(selection.outcome(liftedAt: 3), .stay)
        _ = selection.move(to: -2.75, at: 4)
        XCTAssertEqual(selection.outcome(liftedAt: 5), .pick(2))
    }

    func testTheNewTextsAreTranslated() {
        for refusal in AppSwitchRefusal.allCases {
            for language in ["de", "fr", "uk", "pl", "es", "ru"] {
                let text = Loc.$override.withValue(language) { refusal.message }
                XCTAssertNotEqual(text, refusal.message, "\(refusal) in \(language)")
            }
        }
    }
}
