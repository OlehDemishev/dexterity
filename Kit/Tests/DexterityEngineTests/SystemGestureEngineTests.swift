import XCTest
import DexterityCore
@testable import DexterityEngine

/// `listSystemGestures` (#7) with fake preferences. Never reads the real Mac's settings.
final class SystemGestureEngineTests: XCTestCase {
    private var harness: EngineHarness!

    override func setUp() {
        super.setUp()
        harness = EngineHarness()
        harness.engine.start()
    }

    override func tearDown() {
        harness.tearDown()
        harness = nil
        super.tearDown()
    }

    private func list() -> [SystemGestureUse] {
        guard case .systemGestures(let uses) = harness.engine.execute(.listSystemGestures, from: .ui) else {
            XCTFail("listSystemGestures did not return gestures")
            return []
        }
        return uses
    }

    func testReadsTheTrackpadAndDockDomains() {
        harness.systemPreferences.domains = [
            SystemGestureMap.bluetoothDomain: [
                "TrackpadThreeFingerVertSwipeGesture": .number(2),
                "TrackpadFourFingerVertSwipeGesture": .number(0),
                "TrackpadThreeFingerHorizSwipeGesture": .number(0),
                "TrackpadFourFingerHorizSwipeGesture": .number(0),
                "TrackpadFourFingerPinchGesture": .number(0),
                "TrackpadFiveFingerPinchGesture": .number(0),
                "TrackpadPinch": .number(0)
            ],
            SystemGestureMap.dockDomain: ["showAppExposeGestureEnabled": .number(1)]
        ]
        XCTAssertEqual(Set(list()), [
            SystemGestureUse(.missionControl, .trackpadSwipe(fingers: 3, direction: .up)),
            SystemGestureUse(.appExpose, .trackpadSwipe(fingers: 3, direction: .down)),
            // Smart zoom's key is missing, so its macOS default (on) applies (#55).
            SystemGestureUse(.smartZoom, .trackpadDoubleTap(fingers: 2)),
            // So do the two-finger secondary click and Look up by Force Click (#56).
            SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 2)),
            SystemGestureUse(.lookUp, .trackpadForceClick(fingers: 1)),
            // And so do Notification Center and the two-finger page swipe, met by swipes in from an edge (#58).
            SystemGestureUse(.notificationCenter, .trackpadEdgeSwipe(edge: .right)),
            SystemGestureUse(.pageSwipe, .trackpadEdgeSwipe(edge: .left)),
            SystemGestureUse(.pageSwipe, .trackpadEdgeSwipe(edge: .right)),
            // And so does Rotate, met by two-finger rotations either way (#59).
            SystemGestureUse(.rotate, .trackpadRotate(fingers: 2, direction: .clockwise)),
            SystemGestureUse(.rotate, .trackpadRotate(fingers: 2, direction: .counterclockwise))
        ])
        XCTAssertEqual(Set(harness.systemPreferences.reads),
                       [SystemGestureMap.builtInDomain, SystemGestureMap.bluetoothDomain, SystemGestureMap.dockDomain,
                        SystemGestureMap.globalDomain])
    }

    func testReadsAgainEveryTime() {
        harness.systemPreferences.domains = [
            SystemGestureMap.builtInDomain: ["TrackpadThreeFingerTapGesture": .number(2)]
        ]
        XCTAssertTrue(list().contains(SystemGestureUse(.lookUp, .trackpadTap(fingers: 3))))
        harness.systemPreferences.domains[SystemGestureMap.builtInDomain]?["TrackpadThreeFingerTapGesture"] = .number(0)
        XCTAssertFalse(list().contains(SystemGestureUse(.lookUp, .trackpadTap(fingers: 3))),
                       "a change in Trackpad settings shows up at once")
        // Look up by Force Click is a setting of NSGlobalDomain (#56): read again too.
        XCTAssertTrue(list().contains(SystemGestureUse(.lookUp, .trackpadForceClick(fingers: 1))))
        harness.systemPreferences.domains[SystemGestureMap.globalDomain] = ["com.apple.trackpad.forceClick": .number(0)]
        XCTAssertFalse(list().contains { $0.gesture == .lookUp }, "a change in Trackpad settings shows up at once")
    }

    func testAllowedOverMCPWithoutConfirmation() {
        guard case .systemGestures = harness.engine.execute(.listSystemGestures, from: .mcp) else {
            return XCTFail("a read needs no confirmation")
        }
        guard case .denied = harness.engine.execute(.listSystemGestures, from: .url) else {
            return XCTFail("links may only run rules")
        }
    }
}

/// The live reader. No trackpad or Dock domain of the real Mac is read.
final class SystemPreferencesReaderTests: XCTestCase {
    func testConvertsNumbersBooleansAndNumericStrings() {
        XCTAssertEqual(SystemPreferencesReader.convert(NSNumber(value: 2)), .number(2))
        XCTAssertEqual(SystemPreferencesReader.convert(kCFBooleanTrue), .number(1))
        XCTAssertEqual(SystemPreferencesReader.convert(kCFBooleanFalse), .number(0))
        XCTAssertEqual(SystemPreferencesReader.convert("3" as CFString), .number(3))
    }

    func testGlobalPreferencesDoNotLeakIntoADomain() {
        // Every Mac has AppleLanguages in the global domain; this made-up domain has nothing.
        XCTAssertNotNil(CFPreferencesCopyAppValue("AppleLanguages" as CFString, "com.example.dexterity.none" as CFString))
        XCTAssertNil(SystemPreferencesReader().values(domain: "com.example.dexterity.none", keys: ["AppleLanguages"]))
    }

    func testAnythingElseIsUnknown() {
        XCTAssertEqual(SystemPreferencesReader.convert(NSNumber(value: 1.5)), .other)
        XCTAssertEqual(SystemPreferencesReader.convert(NSNumber(value: Double.nan)), .other)
        XCTAssertEqual(SystemPreferencesReader.convert("three" as CFString), .other)
        XCTAssertEqual(SystemPreferencesReader.convert([1, 2] as CFArray), .other)
        XCTAssertEqual(SystemPreferencesReader.convert(Data([1]) as CFData), .other)
    }
}
