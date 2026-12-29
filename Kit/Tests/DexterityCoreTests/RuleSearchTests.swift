import XCTest
@testable import DexterityCore

final class RuleSearchTests: XCTestCase {
    func testEveryTriggerOfTheCatalogueBelongsToOneChip() {
        for entry in TriggerCatalog.entries {
            let kinds = RuleFilter.allCases.filter { $0 != .all && $0.shows(entry.trigger) }
            XCTAssertEqual(kinds.count, 1, entry.title)
        }
        XCTAssertEqual(RuleFilter.kind(of: .trackpadShape(shape: "circle", fingers: 3)), .trackpad)
        XCTAssertEqual(RuleFilter.kind(of: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd]))), .keyboard)
        XCTAssertEqual(RuleFilter.kind(of: .modifierTap(key: .rightCommand)), .keyboard)
        XCTAssertEqual(RuleFilter.kind(of: .typed(";a")), .others)
        XCTAssertEqual(RuleFilter.kind(of: nil), .others)
        XCTAssertTrue(RuleFilter.all.shows(nil))
    }

    func testEveryWordMustBeFoundIgnoringCaseAndAccents() {
        let texts = ["Schließen", "When 4-finger tap in Safari, do Quit app"]
        XCTAssertTrue(RuleSearch.matches(RuleSearch.words(""), in: texts))
        XCTAssertTrue(RuleSearch.matches(RuleSearch.words("  safari   TAP "), in: texts))
        XCTAssertTrue(RuleSearch.matches(RuleSearch.words("schliessen quit"), in: texts))
        XCTAssertTrue(RuleSearch.matches(RuleSearch.words("finger"), in: texts))
        XCTAssertFalse(RuleSearch.matches(RuleSearch.words("safari swipe"), in: texts))
    }
}
