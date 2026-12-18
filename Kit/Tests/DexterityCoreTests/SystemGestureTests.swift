import XCTest
@testable import DexterityCore

/// System gesture conflicts (#7). Every value here is made up for the test; only the key names are real.
final class SystemGestureMapTests: XCTestCase {
    private typealias Prefs = [String: PreferenceValue]

    /// A trackpad domain where every gesture we map is off, plus `on`.
    private func trackpad(_ on: Prefs = [:]) -> Prefs {
        var all: Prefs = [:]
        for key in SystemGestureMap.trackpadKeys { all[key] = .number(0) }
        return all.merging(on) { _, new in new }
    }

    /// The uses of gestures other than clicks: the tests written before clicks (#56) look at those. The uses
    /// by clicks and Force Clicks have their own tests below (`clicks: true`). Likewise the uses by swipes in
    /// from an edge (#58), which come from a global key and a trackpad key no older test sets: `edgeSwipes: true`;
    /// and the uses by rotations (#59), from a trackpad key no older test sets: `rotations: true`. The taps beside
    /// resting fingers (#57) come with tap to click, which older tests set: `tipTaps: true`.
    private func uses(builtIn: Prefs? = nil, bluetooth: Prefs? = nil, dock: Prefs = [:], global: Prefs = [:],
                      clicks: Bool = false, edgeSwipes: Bool = false, rotations: Bool = false,
                      tipTaps: Bool = false) -> Set<SystemGestureUse> {
        Set(SystemGestureMap.uses(TrackpadPreferences(builtIn: builtIn, bluetooth: bluetooth, dock: dock, global: global))
            .filter { clicks || $0.trigger.clickFingers == nil }
            .filter { edgeSwipes || !$0.trigger.isEdgeSwipe }
            .filter { rotations || !$0.trigger.isRotate }
            .filter { tipTaps || !$0.trigger.isTipTap })
    }

    private func swipes(_ gesture: SystemGesture, _ fingers: Int, _ directions: [SwipeDirection]) -> Set<SystemGestureUse> {
        Set(directions.map { SystemGestureUse(gesture, .trackpadSwipe(fingers: fingers, direction: $0)) })
    }

    // MARK: - Defaults

    func testNoPreferencesAtAllMeansMacOSDefaults() {
        let expected = swipes(.missionControl, 3, [.up])
            .union(swipes(.missionControl, 4, [.up]))
            .union(swipes(.switchSpaces, 3, [.left, .right]))
            .union(swipes(.switchSpaces, 4, [.left, .right]))
            .union([
                SystemGestureUse(.apps, .trackpadPinch(fingers: 4, direction: .inward)),
                SystemGestureUse(.apps, .trackpadPinch(fingers: 5, direction: .inward)),
                SystemGestureUse(.showDesktop, .trackpadPinch(fingers: 4, direction: .outward)),
                SystemGestureUse(.showDesktop, .trackpadPinch(fingers: 5, direction: .outward)),
                SystemGestureUse(.zoom, .trackpadPinch(fingers: 2, direction: .inward)),
                SystemGestureUse(.zoom, .trackpadPinch(fingers: 2, direction: .outward)),
                // Smart zoom is on on a new Mac (#55).
                SystemGestureUse(.smartZoom, .trackpadDoubleTap(fingers: 2))
            ])
        // App Exposé, Look up by tap, three-finger drag and tap to click are off on a new Mac.
        XCTAssertEqual(uses(), expected)
    }

    // MARK: - Clicks (#56)

    func testClicksOfANewMac() {
        // A new Mac: secondary click with two fingers, Look up by Force Click.
        XCTAssertEqual(uses(clicks: true).subtracting(uses()), [
            SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 2)),
            SystemGestureUse(.lookUp, .trackpadForceClick(fingers: 1))
        ])
    }

    func testClicksAllOff() {
        let set = uses(builtIn: trackpad(), global: ["com.apple.trackpad.forceClick": .number(0)], clicks: true)
        XCTAssertFalse(set.contains { $0.trigger.clickFingers != nil })
    }

    func testCornerSecondaryClick() {
        let off = trackpad()
        var left = off
        left["TrackpadCornerSecondaryClick"] = .number(1)
        var right = off
        right["TrackpadCornerSecondaryClick"] = .number(2)
        XCTAssertTrue(uses(builtIn: left, clicks: true).contains(SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 1, zone: .bottomLeftCorner))))
        XCTAssertTrue(uses(builtIn: right, clicks: true).contains(SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 1, zone: .bottomRightCorner))))
        let uses = SystemGestureMap.uses(TrackpadPreferences(builtIn: right, global: ["com.apple.trackpad.forceClick": .number(0)]))
        // A click in that corner, or in what holds it, or on the whole trackpad, meets macOS's; another corner not.
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadClick(fingers: 1, zone: .bottomRightCorner), in: uses), [.secondaryClick])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadClick(fingers: 1), in: uses), [.secondaryClick])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadClick(fingers: 1, zone: .topLeftCorner), in: uses), [])
    }

    func testLookUpByForceClickNeedsForceClickOnAndNotSuppressed() {
        var suppressed = trackpad()
        suppressed["ForceSuppressed"] = .number(1)
        XCTAssertTrue(uses(builtIn: trackpad(), clicks: true).contains(SystemGestureUse(.lookUp, .trackpadForceClick(fingers: 1))))
        XCTAssertFalse(uses(builtIn: suppressed, clicks: true).contains { $0.trigger.isForceClick })
        XCTAssertFalse(uses(builtIn: trackpad(), global: ["com.apple.trackpad.forceClick": .number(0)], clicks: true)
            .contains { $0.trigger.isForceClick })
        XCTAssertEqual(SystemGestureMap.forceClickSuppressed(TrackpadPreferences(builtIn: suppressed)), true)
        XCTAssertEqual(SystemGestureMap.forceClickSuppressed(TrackpadPreferences(builtIn: trackpad())), false)
        XCTAssertNil(SystemGestureMap.forceClickSuppressed(TrackpadPreferences()), "no trackpad set up: not known")
    }

    func testSettingsThatClickWithoutTheButton() {
        func found(_ builtIn: Prefs?, _ bluetooth: Prefs? = nil) -> [ButtonlessClickSetting] {
            SystemGestureMap.clicksWithoutTheButton(TrackpadPreferences(builtIn: builtIn, bluetooth: bluetooth))
        }
        XCTAssertEqual(found(nil), [], "a new Mac: all off by default")
        XCTAssertEqual(found(trackpad()), [])
        XCTAssertEqual(found(trackpad(["Clicking": .number(1)])), [.tapToClick])
        XCTAssertEqual(found(trackpad(["TrackpadThreeFingerDrag": .number(1)])), [.threeFingerDrag])
        XCTAssertEqual(found(trackpad(["Dragging": .number(1)])), [.dragging])
        XCTAssertEqual(found(trackpad(), trackpad(["Clicking": .number(1)])), [.tapToClick], "either domain")
        XCTAssertEqual(found(["Dragging": .number(1)], ["Clicking": .number(1), "TrackpadThreeFingerDrag": .number(1)]),
                       [.tapToClick, .threeFingerDrag, .dragging])
        XCTAssertEqual(found(trackpad(["Clicking": .other])), [], "a value we do not know: off, as everywhere here")
        XCTAssertTrue(SystemGestureMap.trackpadKeys.contains("Dragging"), "the key is read")
    }

    func testMissingKeyInADomainThatExistsIsTheDefault() {
        // Only one key stored: everything else is the default, so Mission Control is on.
        let set = uses(builtIn: [SystemGestureMap.Key.pinch: .number(0)])
        XCTAssertTrue(set.contains(SystemGestureUse(.missionControl, .trackpadSwipe(fingers: 3, direction: .up))))
        XCTAssertFalse(set.contains { $0.gesture == .zoom })
    }

    func testEverythingOffGivesNothing() {
        let dockOff: Prefs = [
            "showMissionControlGestureEnabled": .number(0), "showAppExposeGestureEnabled": .number(0),
            "showLaunchpadGestureEnabled": .number(0), "showDesktopGestureEnabled": .number(0)
        ]
        XCTAssertEqual(uses(builtIn: trackpad(), dock: dockOff), [])
    }

    // MARK: - Each gesture

    func testMissionControlAndAppExpose() {
        let three = trackpad(["TrackpadThreeFingerVertSwipeGesture": .number(2)])
        XCTAssertEqual(uses(builtIn: three), swipes(.missionControl, 3, [.up]))
        XCTAssertEqual(uses(builtIn: three, dock: ["showAppExposeGestureEnabled": .number(1)]),
                       swipes(.missionControl, 3, [.up]).union(swipes(.appExpose, 3, [.down])))
        XCTAssertEqual(uses(builtIn: three, dock: ["showMissionControlGestureEnabled": .number(0)]), [],
                       "Mission Control switched off in the Dock settings")
        let four = trackpad(["TrackpadFourFingerVertSwipeGesture": .number(2)])
        XCTAssertEqual(uses(builtIn: four), swipes(.missionControl, 4, [.up]))
    }

    func testThreeFingersSidewaysIsPagesOrSpaces() {
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadThreeFingerHorizSwipeGesture": .number(1)])),
                       swipes(.pageSwipe, 3, [.left, .right]))
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadThreeFingerHorizSwipeGesture": .number(2)])),
                       swipes(.switchSpaces, 3, [.left, .right]))
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadFourFingerHorizSwipeGesture": .number(2)])),
                       swipes(.switchSpaces, 4, [.left, .right]))
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadFourFingerHorizSwipeGesture": .number(1)])), [],
                       "1 means pages only for three fingers; for four it is unknown")
    }

    func testPinchesOpenAppsAndShowDesktop() {
        let four = trackpad(["TrackpadFourFingerPinchGesture": .number(2)])
        XCTAssertEqual(uses(builtIn: four), [
            SystemGestureUse(.apps, .trackpadPinch(fingers: 4, direction: .inward)),
            SystemGestureUse(.showDesktop, .trackpadPinch(fingers: 4, direction: .outward))
        ])
        XCTAssertEqual(uses(builtIn: four, dock: ["showLaunchpadGestureEnabled": .number(0)]), [
            SystemGestureUse(.showDesktop, .trackpadPinch(fingers: 4, direction: .outward))
        ])
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadPinch": .number(1)])), [
            SystemGestureUse(.zoom, .trackpadPinch(fingers: 2, direction: .inward)),
            SystemGestureUse(.zoom, .trackpadPinch(fingers: 2, direction: .outward))
        ])
    }

    func testLookUpTap() {
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadThreeFingerTapGesture": .number(2)])),
                       [SystemGestureUse(.lookUp, .trackpadTap(fingers: 3))])
    }

    func testSecondaryClickTapNeedsTapToClick() {
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadRightClick": .number(1)])), [])
        // Tap to click also makes the one-finger tap and double tap a click (#55): tested on their own below.
        let tapToClick: Set<SystemGestureUse> = [SystemGestureUse(.tapToClick, .trackpadTap(fingers: 1)),
                                                 SystemGestureUse(.tapToClick, .trackpadDoubleTap(fingers: 1))]
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadRightClick": .number(1), "Clicking": .number(1)])),
                       tapToClick.union([SystemGestureUse(.secondaryClick, .trackpadTap(fingers: 2))]))
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadRightClick": .number(0), "Clicking": .number(1)])), tapToClick)
    }

    // MARK: - Taps (#55)

    func testTapToClickTakesTheOneFingerTapAndDoubleTap() {
        XCTAssertEqual(uses(builtIn: trackpad(["Clicking": .number(1)])), [
            SystemGestureUse(.tapToClick, .trackpadTap(fingers: 1)),
            SystemGestureUse(.tapToClick, .trackpadDoubleTap(fingers: 1))
        ])
        XCTAssertEqual(uses(builtIn: trackpad(["Clicking": .number(0)])), [], "tap to click off: a tap is no click")
    }

    // MARK: - Taps beside resting fingers, holds (#57)

    func testTapToClickMeetsEveryTapBesideRestingFingers() {
        var expected: Set<SystemGestureUse> = [SystemGestureUse(.tapToClick, .trackpadTap(fingers: 1)),
                                               SystemGestureUse(.tapToClick, .trackpadDoubleTap(fingers: 1))]
        for resting in 1...3 {
            for side in TipTapSide.allCases {
                expected.insert(SystemGestureUse(.tapToClick, .trackpadTipTap(resting: resting, side: side)))
            }
        }
        XCTAssertEqual(uses(builtIn: trackpad(["Clicking": .number(1)]), tipTaps: true), expected)
        XCTAssertEqual(uses(builtIn: trackpad(["Clicking": .number(0)]), tipTaps: true), [], "tap to click off")
    }

    func testNoMacOSGestureIsAHold() {
        // Every key on, everything listed: no hold among them. macOS has no gesture of resting fingers.
        let everything = trackpad(["Clicking": .number(1), "TrackpadThreeFingerDrag": .number(1),
                                   "TrackpadRightClick": .number(1), "TrackpadRotate": .number(1),
                                   "TrackpadThreeFingerTapGesture": .number(2)])
        XCTAssertFalse(uses(builtIn: everything, clicks: true, edgeSwipes: true, rotations: true, tipTaps: true)
            .contains { $0.trigger.isHold })
    }

    func testSmartZoomTakesTheTwoFingerDoubleTap() {
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadTwoFingerDoubleTapGesture": .number(1)])),
                       [SystemGestureUse(.smartZoom, .trackpadDoubleTap(fingers: 2))])
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadTwoFingerDoubleTapGesture": .other])), [], "an unknown value is off")
    }

    func testSystemTapsMatchInEveryZone() {
        let list = SystemGestureMap.uses(TrackpadPreferences(builtIn: trackpad([
            "Clicking": .number(1), "TrackpadRightClick": .number(1), "TrackpadTwoFingerDoubleTapGesture": .number(1),
            "TrackpadThreeFingerTapGesture": .number(2)
        ])))
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadTap(fingers: 1, zone: .topLeftCorner), in: list), [.tapToClick])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadDoubleTap(fingers: 1, zone: .leftEdge), in: list), [.tapToClick])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadTap(fingers: 2, zone: .upper), in: list), [.secondaryClick])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadDoubleTap(fingers: 2, zone: .bottomEdge), in: list), [.smartZoom])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadTap(fingers: 3, zone: .bottomRight), in: list), [.lookUp])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadDoubleTap(fingers: 3), in: list), [])
    }

    func testThreeFingerDragTakesEveryThreeFingerSwipe() {
        XCTAssertEqual(uses(builtIn: trackpad(["TrackpadThreeFingerDrag": .number(1)])),
                       swipes(.threeFingerDrag, 3, SwipeDirection.allCases))
    }

    func testThreeFingerDragTurnsOffTheDefaultThreeFingerSwipes() {
        // Nothing stored about the three-finger swipes: their defaults must not add warnings.
        let uses = SystemGestureMap.uses(TrackpadPreferences(builtIn: ["TrackpadThreeFingerDrag": .number(1)]))
        for direction in SwipeDirection.allCases {
            XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 3, direction: direction), in: uses),
                           [.threeFingerDrag])
        }
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 4, direction: .up), in: uses), [.missionControl])
    }

    func testOnlyThreeFingerDragIsInAccessibilitySettings() {
        for gesture in SystemGesture.allCases {
            XCTAssertEqual(gesture.settingsPane, gesture == .threeFingerDrag ? .accessibility : .trackpad)
            XCTAssertNotNil(URL(string: gesture.settingsPane.urlString))
        }
    }

    // MARK: - Unknown values

    func testUnknownValuesNeverWarn() {
        let odd = trackpad([
            "TrackpadThreeFingerVertSwipeGesture": .number(7),
            "TrackpadFourFingerVertSwipeGesture": .other,
            "TrackpadThreeFingerHorizSwipeGesture": .number(-1),
            "TrackpadFourFingerPinchGesture": .number(Int.max),
            "TrackpadThreeFingerTapGesture": .number(1),
            "TrackpadThreeFingerDrag": .other,
            "TrackpadPinch": .number(2)
        ])
        XCTAssertEqual(uses(builtIn: odd), [])
        let set = uses(builtIn: trackpad(["TrackpadThreeFingerVertSwipeGesture": .number(2)]),
                       dock: ["showMissionControlGestureEnabled": .other])
        XCTAssertEqual(set, [], "an unknown Dock switch counts as off")
    }

    func testUnknownKeysAreIgnored() {
        var prefs = trackpad()
        prefs["SomeFutureGesture"] = .number(2)
        XCTAssertEqual(uses(builtIn: prefs), [])
    }

    // MARK: - Two trackpads

    func testEitherTrackpadDomainCounts() {
        let off = trackpad()
        let on = trackpad(["TrackpadThreeFingerVertSwipeGesture": .number(2)])
        XCTAssertEqual(uses(builtIn: off, bluetooth: on), swipes(.missionControl, 3, [.up]))
        XCTAssertEqual(uses(builtIn: on, bluetooth: off), swipes(.missionControl, 3, [.up]))
        XCTAssertEqual(uses(builtIn: on, bluetooth: on), swipes(.missionControl, 3, [.up]), "no duplicates")
    }

    func testADomainWithoutOurKeysIsATrackpadNeverSetUp() {
        // The Bluetooth domain exists but holds none of our keys: its defaults must not add warnings.
        let off = trackpad()
        XCTAssertEqual(uses(builtIn: off, bluetooth: [:]), [])
        XCTAssertEqual(uses(builtIn: off, bluetooth: ["version": .number(5)]), [])
    }

    func testResultIsSortedAndStable() {
        let list = SystemGestureMap.uses(TrackpadPreferences())
        XCTAssertEqual(list, SystemGestureMap.uses(TrackpadPreferences()))
        XCTAssertEqual(list.count, Set(list).count)
    }

    // MARK: - Matching triggers

    func testTapsConflictInEveryZone() {
        let uses = [SystemGestureUse(.lookUp, .trackpadTap(fingers: 3))]
        for zone in TriggerCatalog.tapZoneChoices {
            XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadTap(fingers: 3, zone: zone), in: uses), [.lookUp],
                           "zone \(String(describing: zone))")
        }
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadTap(fingers: 4, zone: .upper), in: uses), [])
    }

    func testOtherTriggersMatchExactly() {
        let uses = SystemGestureMap.uses(TrackpadPreferences())
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 3, direction: .up), in: uses), [.missionControl])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 5, direction: .up), in: uses), [])
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadPinch(fingers: 3, direction: .inward), in: uses), [])
        XCTAssertEqual(SystemGestureMap.gestures(
            using: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])), in: uses), [])
    }

    func testOneTriggerCanHitTwoGestures() {
        let uses = SystemGestureMap.uses(TrackpadPreferences(builtIn: trackpad([
            "TrackpadThreeFingerHorizSwipeGesture": .number(2), "TrackpadThreeFingerDrag": .number(1)
        ])))
        XCTAssertEqual(SystemGestureMap.gestures(using: .trackpadSwipe(fingers: 3, direction: .left), in: uses),
                       [.switchSpaces, .threeFingerDrag])
    }

    func testEveryGestureHasWords() {
        for gesture in SystemGesture.allCases {
            XCTAssertFalse(gesture.title.isEmpty)
            XCTAssertFalse(gesture.effect.isEmpty)
        }
    }

    func testUsesRoundTripAsJSON() throws {
        let list = SystemGestureMap.uses(TrackpadPreferences(builtIn: trackpad(["TrackpadThreeFingerTapGesture": .number(2)])))
        let data = try JSONEncoder().encode(CommandResult.systemGestures(list))
        XCTAssertEqual(try JSONDecoder().decode(CommandResult.self, from: data), .systemGestures(list))
    }
}

/// The rule editor's warning for a rule whose gesture macOS also uses (#7).
final class SystemGestureWarningTests: XCTestCase {
    private let missionControl = [SystemGestureUse(.missionControl, .trackpadSwipe(fingers: 3, direction: .up))]
    private let lookUp = [SystemGestureUse(.lookUp, .trackpadTap(fingers: 3))]

    private func draft(_ trigger: Trigger?, enabled: Bool = true) -> RuleDraft {
        var d = RuleDraft()
        d.trigger = trigger
        d.enabled = enabled
        return d
    }

    func testEnabledRuleWithASystemGestureWarns() {
        let warnings = RuleWarnings.check(draft(.trackpadSwipe(fingers: 3, direction: .up)), against: [],
                                          systemGestures: missionControl)
        XCTAssertEqual(warnings, [.systemGesture(.missionControl)])
        XCTAssertEqual(warnings[0].settingsPane, .trackpad)
        XCTAssertEqual(warnings[0].message,
                       "macOS uses this gesture for Mission Control. Both will happen: Mission Control opens, and this rule runs.")
    }

    func testSwitchedOffRuleDoesNotWarn() {
        XCTAssertEqual(RuleWarnings.check(draft(.trackpadSwipe(fingers: 3, direction: .up), enabled: false),
                                          against: [], systemGestures: missionControl), [])
    }

    func testNoTriggerOrOtherTriggerDoesNotWarn() {
        XCTAssertEqual(RuleWarnings.check(draft(nil), against: [], systemGestures: missionControl), [])
        XCTAssertEqual(RuleWarnings.check(draft(.trackpadSwipe(fingers: 4, direction: .up)), against: [],
                                          systemGestures: missionControl), [])
    }

    func testZonedTapWarns() {
        XCTAssertEqual(RuleWarnings.check(draft(.trackpadTap(fingers: 3, zone: .bottomRight)), against: [],
                                          systemGestures: lookUp), [.systemGesture(.lookUp)])
    }

    func testWithoutSystemGesturesNothingChanges() {
        XCTAssertEqual(RuleWarnings.check(draft(.trackpadSwipe(fingers: 3, direction: .up)), against: []), [])
        XCTAssertNil(RuleWarning.plainKey.settingsPane)
    }
}
