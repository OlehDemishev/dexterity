import XCTest
import DexterityCore

final class DexterityLinkTests: XCTestCase {
    private func command(_ text: String) -> Command? { URL(string: text).flatMap(DexterityLink.command(for:)) }

    func testOnlyRunningOneRuleByName() {
        XCTAssertEqual(command("dexterity://run?rule=Left%20half"), .runRule(name: "Left half"))
        for text in ["dexterity://run", "dexterity://run?rule=", "dexterity://delete?rule=a", "dexterity://run?rule=a&rule=b",
                     "dexterity://run?rule=a&x=1", "dexterity://run/a?rule=a", "https://run?rule=a"] {
            XCTAssertNil(command(text), text)
        }
    }

    func testAMadeLinkIsReadBack() throws {
        for name in ["Left half", "a+b & c=d#e?", "Ärger/ß"] {
            let url = try XCTUnwrap(DexterityLink.run(name))
            XCTAssertEqual(DexterityLink.command(for: url), .runRule(name: name), url.absoluteString)
        }
    }
}
