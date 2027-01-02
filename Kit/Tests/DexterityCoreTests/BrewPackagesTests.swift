import XCTest
@testable import DexterityCore

final class BrewPackagesTests: XCTestCase {
    func testListAndOutdatedAreRead() {
        let installed = BrewList.installed("git 2.47.0 2.46.0\nopenssl@3 3.4.0\n==> note\n-x 1\n", isCask: false)
            + BrewList.installed("git 1.0\n", isCask: true)
        XCTAssertEqual(installed.map(\.name), ["git", "openssl@3", "git"])
        XCTAssertEqual(installed[0].version, "2.47.0, 2.46.0")
        let marked = BrewList.marking(installed, outdated: #"{"formulae":[{"name":"git","current_version":"2.48.0"}],"casks":[]}"#)
        XCTAssertEqual(marked.map(\.newer), ["2.48.0", nil, nil])
        XCTAssertEqual(BrewList.marking(installed, outdated: "not json"), installed)
    }

    func testTheNewestInstalledVersionComesFirst() {
        let read = BrewList.installed("jpeg 4.0.0_1 4.1.1_1 4.1.0\n", isCask: false)
        XCTAssertEqual(read[0].version, "4.1.1_1, 4.1.0, 4.0.0_1")
        XCTAssertEqual(read[0].latest, "4.1.1_1")
    }

    func testANameIsNeverAnOption() {
        let bad = BrewPackage(name: "--force", version: "1", isCask: false)
        XCTAssertNil(BrewOperation.uninstall(bad).arguments)
        XCTAssertNil(BrewOperation.upgrade(BrewPackage(name: "a b", version: "1", isCask: false)).arguments)
        XCTAssertEqual(BrewOperation.uninstall(BrewPackage(name: "vlc", version: "3", isCask: true)).arguments,
                       ["uninstall", "--cask", "vlc"])
    }
}
