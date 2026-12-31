import XCTest
import DexterityCore
@testable import DexterityEngine

/// "Snap window" geometry without AppKit or Accessibility (#23). Displays are given in Cocoa coordinates,
/// as NSScreen reports them; results are in AX coordinates (origin top-left of the primary screen).
final class SnapGeometryTests: XCTestCase {
    private typealias Screen = SnapGeometry.Screen

    /// 1440×900 primary display: a 25 pt menu bar on top and a 70 pt Dock at the bottom.
    private let primary = Screen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805)
    )
    /// The primary's visible frame in AX coordinates.
    private let primaryVisibleAX = CGRect(x: 0, y: 25, width: 1440, height: 805)

    /// 1920×1080 to the left of the primary, with its own menu bar.
    private let left = Screen(
        frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055)
    )
    /// 2560×1440 to the right of the primary, its bottom 200 pt lower.
    private let right = Screen(
        frame: CGRect(x: 1440, y: -200, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1440, y: -200, width: 2560, height: 1415)
    )
    /// 1920×1080 above the primary, with a 25 pt menu bar and an 80 pt Dock.
    private let above = Screen(
        frame: CGRect(x: 0, y: 900, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 980, width: 1920, height: 975)
    )

    private func target(_ position: SnapPosition, window: CGRect?, screens: [Screen], main: Screen? = nil)
        -> CGRect? {
        SnapGeometry.targetFrame(
            for: position, window: window,
            displays: SnapGeometry.Displays(screens: screens, main: main ?? screens.first)
        )
    }

    /// The positions that are a place on the window's own display (the others are in `WindowPlacesTests`).
    private var places: [SnapPosition] {
        SnapPosition.allCases.filter { ![.nextDisplay, .previousDisplay, .restore].contains($0) }
    }

    // MARK: - Every position on one display

    func testEveryPositionOnOneDisplayWithMenuBarAndDock() {
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        let expected: [SnapPosition: CGRect] = [
            .leftHalf: CGRect(x: 0, y: 25, width: 720, height: 805),
            .rightHalf: CGRect(x: 720, y: 25, width: 720, height: 805),
            .topHalf: CGRect(x: 0, y: 25, width: 1440, height: 402.5),
            .bottomHalf: CGRect(x: 0, y: 427.5, width: 1440, height: 402.5),
            .topLeft: CGRect(x: 0, y: 25, width: 720, height: 402.5),
            .topRight: CGRect(x: 720, y: 25, width: 720, height: 402.5),
            .bottomLeft: CGRect(x: 0, y: 427.5, width: 720, height: 402.5),
            .bottomRight: CGRect(x: 720, y: 427.5, width: 720, height: 402.5),
            .maximize: CGRect(x: 0, y: 25, width: 1440, height: 805),
            .center: CGRect(x: 320, y: 127.5, width: 800, height: 600),
            .leftThird: CGRect(x: 0, y: 25, width: 480, height: 805),
            .centerThird: CGRect(x: 480, y: 25, width: 480, height: 805),
            .rightThird: CGRect(x: 960, y: 25, width: 480, height: 805),
            .leftTwoThirds: CGRect(x: 0, y: 25, width: 960, height: 805),
            .rightTwoThirds: CGRect(x: 480, y: 25, width: 960, height: 805),
            .topLeftSixth: CGRect(x: 0, y: 25, width: 480, height: 402.5),
            .topCenterSixth: CGRect(x: 480, y: 25, width: 480, height: 402.5),
            .topRightSixth: CGRect(x: 960, y: 25, width: 480, height: 402.5),
            .bottomLeftSixth: CGRect(x: 0, y: 427.5, width: 480, height: 402.5),
            .bottomCenterSixth: CGRect(x: 480, y: 427.5, width: 480, height: 402.5),
            .bottomRightSixth: CGRect(x: 960, y: 427.5, width: 480, height: 402.5),
        ]
        XCTAssertEqual(Set(expected.keys), Set(places), "every position is checked")
        for position in [SnapPosition.nextDisplay, .previousDisplay, .restore] {
            XCTAssertNil(target(position, window: window, screens: [primary]), "\(position) has nowhere to go here")
        }
        for (position, frame) in expected {
            XCTAssertEqual(target(position, window: window, screens: [primary]), frame, "\(position)")
        }
    }

    func testMenuBarAndDockAreLeftFree() {
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        for position in places {
            let frame = target(position, window: window, screens: [primary])!
            XCTAssertGreaterThanOrEqual(frame.minY, 25, "\(position) stays below the menu bar")
            XCTAssertLessThanOrEqual(frame.maxY, 830, "\(position) stays above the Dock")
        }
    }

    func testCenterWithoutAKnownFrameUsesSixtyPercent() {
        XCTAssertEqual(
            target(.center, window: nil, screens: [primary]),
            CGRect(x: 288, y: 186, width: 864, height: 483)
        )
    }

    func testCenterShrinksAWindowLargerThanTheVisibleFrame() {
        let huge = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        XCTAssertEqual(target(.center, window: huge, screens: [primary]), primaryVisibleAX)
    }

    // MARK: - Second display

    func testSecondDisplayToTheLeft() {
        let window = CGRect(x: -1000, y: 100, width: 400, height: 300)
        let screens = [primary, left]
        XCTAssertEqual(SnapGeometry.screen(containing: window, displays: .init(screens: screens, main: primary)), left)
        XCTAssertEqual(target(.leftHalf, window: window, screens: screens),
                       CGRect(x: -1920, y: -155, width: 960, height: 1055))
        XCTAssertEqual(target(.bottomRight, window: window, screens: screens),
                       CGRect(x: -960, y: 372.5, width: 960, height: 527.5))
        XCTAssertEqual(target(.maximize, window: window, screens: screens),
                       CGRect(x: -1920, y: -155, width: 1920, height: 1055))
    }

    func testSecondDisplayToTheRight() {
        let window = CGRect(x: 2000, y: 0, width: 600, height: 400)
        let screens = [primary, right]
        XCTAssertEqual(SnapGeometry.screen(containing: window, displays: .init(screens: screens, main: primary)), right)
        XCTAssertEqual(target(.rightHalf, window: window, screens: screens),
                       CGRect(x: 2720, y: -315, width: 1280, height: 1415))
        XCTAssertEqual(target(.topLeft, window: window, screens: screens),
                       CGRect(x: 1440, y: -315, width: 1280, height: 707.5))
        XCTAssertEqual(target(.center, window: window, screens: screens),
                       CGRect(x: 2420, y: 192.5, width: 600, height: 400))
    }

    func testSecondDisplayAbove() {
        let window = CGRect(x: 100, y: -800, width: 600, height: 400)
        let screens = [primary, above]
        XCTAssertEqual(SnapGeometry.screen(containing: window, displays: .init(screens: screens, main: primary)), above)
        XCTAssertEqual(target(.topHalf, window: window, screens: screens),
                       CGRect(x: 0, y: -1055, width: 1920, height: 487.5))
        XCTAssertEqual(target(.bottomHalf, window: window, screens: screens),
                       CGRect(x: 0, y: -567.5, width: 1920, height: 487.5))
        // The Dock of the upper display: the window ends 80 pt above the primary's top edge.
        XCTAssertEqual(target(.maximize, window: window, screens: screens)?.maxY, -80)
    }

    // MARK: - Picking the display

    func testDisplayIsPickedByTheWindowCentre() {
        let screens = [primary, left, right]
        let displays = SnapGeometry.Displays(screens: screens, main: primary)
        // Mostly on the left display, its right edge on the primary.
        let straddling = CGRect(x: -900, y: 100, width: 1000, height: 300)
        XCTAssertEqual(SnapGeometry.screen(containing: straddling, displays: displays), left)
        // Mostly on the primary, its origin on the left display.
        let mostlyPrimary = CGRect(x: -100, y: 100, width: 1000, height: 300)
        XCTAssertEqual(SnapGeometry.screen(containing: mostlyPrimary, displays: displays), primary)
        let onRight = CGRect(x: 1300, y: 100, width: 1000, height: 300)
        XCTAssertEqual(SnapGeometry.screen(containing: onRight, displays: displays), right)
    }

    func testWindowOnNoDisplayFallsBackToTheMainDisplay() {
        let offscreen = CGRect(x: 10_000, y: 10_000, width: 400, height: 300)
        XCTAssertEqual(target(.leftHalf, window: offscreen, screens: [primary, left], main: left),
                       CGRect(x: -1920, y: -155, width: 960, height: 1055))
        XCTAssertEqual(target(.maximize, window: nil, screens: [primary, left], main: left),
                       CGRect(x: -1920, y: -155, width: 1920, height: 1055))
    }

    func testNoDisplayGivesNoTarget() {
        XCTAssertNil(SnapGeometry.targetFrame(
            for: .maximize, window: CGRect(x: 0, y: 0, width: 10, height: 10),
            displays: SnapGeometry.Displays(screens: [], main: nil)
        ))
    }

    // MARK: - Coordinates

    func testCocoaToAXFlipIsItsOwnInverse() {
        let cocoa = CGRect(x: -500, y: 950, width: 300, height: 200)
        let ax = SnapGeometry.axRect(fromCocoa: cocoa, primaryHeight: 900)
        XCTAssertEqual(ax, CGRect(x: -500, y: -250, width: 300, height: 200))
        XCTAssertEqual(SnapGeometry.axRect(fromCocoa: ax, primaryHeight: 900), cocoa)
    }

    func testWindowsModuleHandlesSnap() {
        XCTAssertTrue(WindowActionHandler().handles(.snapWindow(position: .leftHalf)))
    }
}
