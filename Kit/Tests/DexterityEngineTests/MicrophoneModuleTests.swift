import XCTest
import DexterityCore
@testable import DexterityEngine

/// The sign and hold to talk with a fake microphone: no test mutes this Mac or watches its keys.
final class MicrophoneModuleTests: XCTestCase {
    private final class Fake: MicrophoneSystem {
        var muted: Bool? = false
        var changed: (() -> Void)?
        var key: ((Bool) -> Void)?
        func isMuted() -> Bool? { muted }
        func setMuted(_ value: Bool) { muted = value; changed?() }
        func watch(_ changed: (() -> Void)?) { self.changed = changed }
        func watch(key: MicrophoneSettings.HoldKey, _ changed: ((Bool) -> Void)?) { self.key = changed }
    }

    private let fake = Fake()
    private var signs: [Bool] = []

    private func module(_ settings: MicrophoneSettings) -> MicrophoneModule {
        let module = MicrophoneModule(system: fake)
        module.onSign = { [weak self] in self?.signs.append($0) }
        module.begin(settings)
        return module
    }

    func testTheSignFollowsTheMuteAndGoesWithTheModule() {
        let module = module(MicrophoneSettings())
        fake.setMuted(true)
        fake.setMuted(false)
        fake.setMuted(true)
        module.stop()
        XCTAssertEqual(signs, [false, true, false, true, false])
        XCTAssertEqual(fake.muted, true, "without hold to talk the mute is the user's own")
        XCTAssertNil(fake.changed)
    }

    func testHoldToTalkAndStoppingGivesBackWhatWas() {
        let module = module(MicrophoneSettings(sign: false, holdKey: .rightOption))
        XCTAssertEqual(fake.muted, true)
        fake.key?(true)
        XCTAssertEqual(fake.muted, false)
        fake.key?(false)
        XCTAssertEqual(fake.muted, true)
        module.apply(MicrophoneSettings(sign: false, holdKey: .function))
        module.stop()
        XCTAssertEqual(fake.muted, false)
        XCTAssertNil(fake.key)
        XCTAssertFalse(signs.contains(true))
    }

    func testAStoredSettingThatCannotBeReadIsTheDefault() {
        var settings = ModuleSettings()
        settings.options[MicrophoneSettings.optionKey] = "{\"holdKey\":\"space\"}"
        XCTAssertEqual(MicrophoneSettings(settings: settings), MicrophoneSettings())
    }
}
