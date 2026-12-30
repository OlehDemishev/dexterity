import XCTest
import DexterityCore
@testable import DexterityEngine

/// The switcher on its own shortcut (ADR-0066 point 4): a fake tap and a fake list of windows.
final class WindowSwitcherKeysTests: XCTestCase {
    private final class Tap: SwitcherKeyTapping {
        var onEvent: ((SwitcherMachine.Event) -> Bool)?
        var onGap: (() -> Void)?
        var isRunning = false
        func start(on runLoop: CFRunLoop) -> Bool { isRunning = true; return true }
        func stop() { isRunning = false }
    }

    private final class Windows: WindowListing {
        var raised: [UInt32] = []
        func list(token: UInt64) -> [WindowSwitchEntry] {
            [WindowSwitchEntry(windowNumber: 1, pid: 10, appName: "A"), WindowSwitchEntry(windowNumber: 2, pid: 20, appName: "B"),
             WindowSwitchEntry(windowNumber: 3, pid: 10, appName: "A")]
        }
        func raise(_ entry: WindowSwitchEntry, token: UInt64) -> Bool { raised.append(entry.windowNumber); return true }
        func forget(token: UInt64) {}
    }

    private let tap = Tap(), windows = Windows()
    private var may = true, frontOnly = false
    private var states: [WindowSwitchPanelState] = []

    private func controller() -> WindowSwitcherController {
        let controller = WindowSwitcherController(tap: tap, windows: windows, environment: .init(
            mayOpen: { [unowned self] in may }, frontAppOnly: { [unowned self] in frontOnly },
            panel: { [unowned self] in states.append($0) }))
        controller.configure(.optionTab)
        addTeardownBlock { controller.configure(.off) }
        return controller
    }

    private func down(_ key: UInt16, _ held: Set<KeyModifier> = [.opt]) -> Bool {
        tap.onEvent!(.down(key: key, held: held, repeats: false))
    }

    private func settle(_ controller: WindowSwitcherController) {
        for _ in 0..<3 { controller.flush() }
    }

    func testAQuickPressGoesToTheWindowBefore() {
        let switcher = controller()
        XCTAssertTrue(down(48))
        XCTAssertTrue(tap.onEvent!(.up(key: 48)))
        XCTAssertFalse(tap.onEvent!(.modifiers(held: [])))
        settle(switcher)
        XCTAssertEqual(windows.raised, [2])
        XCTAssertEqual(states.last, .closed)
    }

    func testMorePressesGoOnAndShiftGoesBack() {
        let switcher = controller()
        XCTAssertTrue(down(48))
        XCTAssertTrue(down(48))
        XCTAssertTrue(down(48, [.opt, .shift]))
        XCTAssertTrue(down(48))
        _ = tap.onEvent!(.modifiers(held: []))
        settle(switcher)
        XCTAssertEqual(windows.raised, [3])
    }

    func testEscapeAndAMissedReleasePickNothing() {
        let switcher = controller()
        XCTAssertTrue(down(48))
        XCTAssertTrue(down(53))
        XCTAssertTrue(down(48))
        XCTAssertFalse(down(0, []), "the key typed after a missed release goes on")
        settle(switcher)
        XCTAssertEqual(windows.raised, [])
    }

    func testOtherKeysAndOtherModifiersGoOnWhileClosed() {
        _ = controller()
        XCTAssertFalse(down(48, [.cmd]))
        XCTAssertFalse(down(48, [.opt, .cmd]))
        XCTAssertFalse(down(0))
        may = false
        XCTAssertFalse(down(48))
        XCTAssertFalse(tap.onEvent!(.up(key: 48)))
    }

    func testOnlyTheFrontAppsWindowsWhenAsked() {
        frontOnly = true
        let switcher = controller()
        XCTAssertTrue(down(48))
        _ = tap.onEvent!(.modifiers(held: []))
        settle(switcher)
        XCTAssertEqual(windows.raised, [3])
    }
}
