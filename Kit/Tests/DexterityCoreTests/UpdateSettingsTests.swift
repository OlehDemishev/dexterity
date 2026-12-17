import XCTest
@testable import DexterityCore

final class UpdateSettingsTests: XCTestCase {
    /// 32 bytes of "A", base64: has the shape of an EdDSA public key, is not one.
    private let fakeKey = Data(repeating: 0x41, count: 32).base64EncodedString()

    // MARK: Channels (ADR-0032)

    func testStableUsersNeverSeeBetaItems() {
        // Sparkle always reads the default channel; stable allows nothing else.
        XCTAssertEqual(UpdateChannel.stable.sparkleChannels, [])
    }

    func testBetaUsersSeeBetaItemsAndStableOnes() {
        XCTAssertEqual(UpdateChannel.beta.sparkleChannels, ["beta"])
        XCTAssertEqual(UpdateConfiguration.betaChannelName, "beta")
    }

    func testUserChoiceWins() {
        XCTAssertEqual(UpdateConfiguration.channel(stored: "stable", buildChannel: "beta"), .stable)
        XCTAssertEqual(UpdateConfiguration.channel(stored: "beta", buildChannel: "stable"), .beta)
    }

    func testWithoutAChoiceTheBuildChannelIsUsed() {
        XCTAssertEqual(UpdateConfiguration.channel(stored: nil, buildChannel: "beta"), .beta)
        XCTAssertEqual(UpdateConfiguration.channel(stored: nil, buildChannel: "stable"), .stable)
    }

    func testUnknownValuesMeanStable() {
        XCTAssertEqual(UpdateConfiguration.channel(stored: nil, buildChannel: nil), .stable)
        XCTAssertEqual(UpdateConfiguration.channel(stored: "nightly", buildChannel: "nightly"), .stable)
        XCTAssertEqual(UpdateConfiguration.channel(stored: "Beta", buildChannel: ""), .stable)
        XCTAssertEqual(UpdateConfiguration.channel(stored: nil, buildChannel: "$(DEXTERITY_BUILD_CHANNEL)"), .stable)
        // A broken stored value falls back to the build channel, not to beta.
        XCTAssertEqual(UpdateConfiguration.channel(stored: "garbage", buildChannel: "stable"), .stable)
    }

    func testRemembersTheChannelOnlyWhenNothingValidIsStored() {
        XCTAssertTrue(UpdateConfiguration.shouldRemember(stored: nil))
        XCTAssertTrue(UpdateConfiguration.shouldRemember(stored: "garbage"))
        XCTAssertFalse(UpdateConfiguration.shouldRemember(stored: "stable"))
        XCTAssertFalse(UpdateConfiguration.shouldRemember(stored: "beta"))
    }

    // MARK: Availability

    func testDebugBuildsNeverUpdate() {
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: fakeKey, isDebugBuild: true), .debugBuild)
        XCTAssertFalse(UpdaterAvailability.debugBuild.isReady)
    }

    func testMissingKeyDisablesTheUpdater() {
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: nil, isDebugBuild: false), .missingPublicKey)
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: "", isDebugBuild: false), .missingPublicKey)
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: "  \n", isDebugBuild: false), .missingPublicKey)
        XCTAssertEqual(
            UpdateConfiguration.availability(publicKey: "$(SPARKLE_PUBLIC_ED_KEY)", isDebugBuild: false),
            .missingPublicKey
        )
    }

    func testMalformedKeyDisablesTheUpdater() {
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: "not base64!", isDebugBuild: false), .invalidPublicKey)
        let short = Data(repeating: 0x41, count: 16).base64EncodedString()
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: short, isDebugBuild: false), .invalidPublicKey)
    }

    func testValidKeyAndHTTPSFeedAreReady() {
        XCTAssertEqual(UpdateConfiguration.availability(publicKey: fakeKey, isDebugBuild: false), .ready)
        XCTAssertNil(UpdaterAvailability.ready.explanation)
    }

    func testPlainHTTPFeedIsRefused() {
        let http = URL(string: "http://example.com/appcast.xml")!
        XCTAssertEqual(
            UpdateConfiguration.availability(publicKey: fakeKey, feedURL: http, isDebugBuild: false),
            .insecureFeed
        )
    }

    func testTheRealFeedIsHTTPSOnGitHubPages() {
        let url = UpdateConfiguration.feedURL
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "olehdemishev.github.io")
        XCTAssertEqual(url.lastPathComponent, "appcast.xml")
    }

    func testEveryUnavailableStateExplainsItself() {
        let states: [UpdaterAvailability] = [
            .debugBuild, .missingPublicKey, .invalidPublicKey, .insecureFeed, .failedToStart("x")
        ]
        for state in states {
            XCTAssertFalse(state.isReady)
            XCTAssertFalse(state.explanation?.isEmpty ?? true, "\(state)")
        }
    }
}
