import XCTest
@testable import DexterityCore

/// Going to the Space beside this one presses macOS's own shortcut (ADR-0066 point 8).
final class SpaceShortcutTests: XCTestCase {
    func testTheDefaultAndASwitchedOffShortcut() {
        let defaults = SystemShortcutMap.parse(nil, macOSMajor: 15)
        XCTAssertEqual(SystemShortcutMap.spaceShortcut(next: false, in: defaults), KeyCombo(key: "left", modifiers: [.ctrl]))
        XCTAssertEqual(SystemShortcutMap.spaceShortcut(next: true, in: defaults), KeyCombo(key: "right", modifiers: [.ctrl]))
        let off = defaults.map { shortcut -> SystemShortcut in
            var shortcut = shortcut
            shortcut.enabled = false
            return shortcut
        }
        XCTAssertNil(SystemShortcutMap.spaceShortcut(next: true, in: off))
    }

    func testTheyNeedNoApproval() {
        XCTAssertFalse(Action.system(command: .nextSpace).needsApproval)
        XCTAssertFalse(Action.system(command: .previousSpace).needsApproval)
    }
}
