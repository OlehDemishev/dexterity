import XCTest
@testable import DexterityCore

final class AppLeftoversTests: XCTestCase {
    private func match(_ entry: String) -> AppLeftovers.Match? {
        AppLeftovers.match(entry, bundleID: "com.vendor.Editor", appName: "Super Editor")
    }

    func testTheIdentifierIsExactAndAllElseIsNeverChosenByItself() {
        XCTAssertEqual(match("com.vendor.editor"), .exact)
        XCTAssertEqual(match("com.vendor.Editor.plist"), .exact)
        XCTAssertEqual(match("com.vendor.Editor.savedState"), .exact)
        XCTAssertEqual(match("com.vendor.Editor.0A1B2C3D-0000-1111-2222-333344445555.plist"), .exact)
        XCTAssertEqual(match("com.vendor.Editor.helper"), .related)
        XCTAssertEqual(match("Super Editor"), .related)
        XCTAssertNil(match("com.vendor.Editor2"))
        XCTAssertNil(match("com.vendor"))
        XCTAssertNil(match("Editor"))
        XCTAssertNil(match(".hidden"))
        XCTAssertNil(match("a/com.vendor.editor"))
        XCTAssertNil(AppLeftovers.match("com.vendor.other", bundleID: "com.vendor", appName: "X"))
    }

    func testAppleAndDexterityStay() {
        XCTAssertFalse(AppLeftovers.mayRemove(bundleID: "com.apple.Safari"))
        XCTAssertFalse(AppLeftovers.mayRemove(bundleID: "app.dexterity"))
        XCTAssertFalse(AppLeftovers.mayRemove(bundleID: nil))
        XCTAssertTrue(AppLeftovers.mayRemove(bundleID: "org.videolan.vlc"))
    }
}
