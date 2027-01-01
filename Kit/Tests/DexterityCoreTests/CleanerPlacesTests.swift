import XCTest
@testable import DexterityCore

final class CleanerPlacesTests: XCTestCase {
    func testApplesAndDexteritysAreLeftAlone() {
        for entry in ["com.apple.Safari", "CloudKit", "app.dexterity", "Dexterity", ".DS_Store", "a/b"] {
            XCTAssertFalse(CleanerPlace.caches.mayOffer(entry), entry)
        }
        XCTAssertTrue(CleanerPlace.caches.mayOffer("org.mozilla.firefox"))
        XCTAssertTrue(CleanerPlace.logs.mayOffer("Homebrew"))
    }
}
