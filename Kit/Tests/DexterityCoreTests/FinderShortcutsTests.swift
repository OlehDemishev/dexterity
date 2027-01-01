import XCTest
@testable import DexterityCore

final class FinderShortcutsTests: XCTestCase {
    func testAPasteMovesOnlyWhatIsStillCut() {
        var cut = FinderCut()
        cut.copied(before: 4, after: 5)
        XCTAssertEqual(cut.paste(changeCount: 5), KeyCombo(key: "v", modifiers: [.cmd, .opt]))
        XCTAssertEqual(cut.paste(changeCount: 5), KeyCombo(key: "v", modifiers: [.cmd]), "used up")
        cut.copied(before: 5, after: 6)
        XCTAssertEqual(cut.paste(changeCount: 7), KeyCombo(key: "v", modifiers: [.cmd]), "something else was copied")
        cut.copied(before: 7, after: 7)
        XCTAssertEqual(cut.paste(changeCount: 7), KeyCombo(key: "v", modifiers: [.cmd]), "nothing was selected")
    }

    func testOnlyFindersListIsCutAndANewNameIsFree() {
        XCTAssertTrue(FinderCut.appliesTo(bundleID: "com.apple.finder", editingText: false))
        XCTAssertFalse(FinderCut.appliesTo(bundleID: "com.apple.finder", editingText: true))
        XCTAssertFalse(FinderCut.appliesTo(bundleID: "com.apple.Safari", editingText: false))
        let taken: Set = ["untitled.txt", "untitled 2.txt"]
        XCTAssertEqual(FinderCut.freeName("untitled", extension: "txt", taken: taken.contains), "untitled 3.txt")
    }

    func testWhatPressesKeysWaitsForApproval() {
        XCTAssertTrue(Action.system(command: .finderCut).needsApproval)
        XCTAssertTrue(Action.system(command: .finderPaste).needsApproval)
        XCTAssertFalse(Action.system(command: .finderNewFile).needsApproval)
    }
}
