import XCTest
@testable import DexterityCore

final class ClipboardHistoryTests: XCTestCase {
    func testNewestFirstWithoutRepeatsUpToTheLimit() {
        var history = ClipboardHistory(limit: 20)
        for number in 1...25 { history.add("text \(number)") }
        XCTAssertEqual(history.entries.count, 20)
        history.add("text 10")
        XCTAssertEqual(history.entries.map(\.text).prefix(2), ["text 10", "text 25"])
        XCTAssertEqual(history.entries.count, 20)
        history.remove(history.entries[0].id)
        XCTAssertEqual(history.entries.first?.text, "text 25")
        history.clear()
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testBlankAndHugeTextsAndMarkedEntriesAreLeftOut() {
        var history = ClipboardHistory()
        history.add("  \n ")
        history.add(String(repeating: "a", count: ClipboardHistory.maxLength + 1))
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(ClipboardHistory.mayRead(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        XCTAssertFalse(ClipboardHistory.mayRead(types: ["org.nspasteboard.TransientType"]))
        XCTAssertTrue(ClipboardHistory.mayRead(types: ["public.utf8-plain-text"]))
    }

    func testTheCommandOpensItsWindow() {
        XCTAssertEqual(SystemCommand.showClipboardHistory.utility, .clipboardHistory)
        XCTAssertNil(SystemCommand.lockScreen.utility)
        XCTAssertFalse(Action.system(command: .showClipboardHistory).executesCode)
    }
}
