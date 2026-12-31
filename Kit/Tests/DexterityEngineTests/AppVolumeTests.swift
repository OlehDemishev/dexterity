import XCTest
import DexterityCore
@testable import DexterityEngine

/// "App volume" (roadmap step 6) with a fake system: no test reads this Mac's audio processes or takes a sound.
final class AppVolumeTests: XCTestCase {
    private final class Tap: AudioTap {
        var gain: Float
        var stopped = false
        let output: String
        init(gain: Float, output: String) { (self.gain, self.output) = (gain, output) }
        func setGain(_ gain: Float) { self.gain = gain }
        func stop() { stopped = true }
    }

    private final class System: AppAudioSystem {
        var isSupported = true
        var running = [AudioApp(bundleID: "test.player", name: "Player", processes: [7], playing: true)]
        var taps: [Tap] = []
        var changed: (() -> Void)?
        func apps() -> [AudioApp] { running }
        func outputs() -> [AudioOutput] { [AudioOutput(uid: "speakers", name: "Speakers"), AudioOutput(uid: "phones", name: "Phones")] }
        func defaultOutput() -> String? { "speakers" }
        func tap(processes: [UInt32], output: String, gain: Float) -> AudioTap? {
            taps.append(Tap(gain: gain, output: output))
            return taps.last
        }
        func watch(_ changed: (() -> Void)?) { self.changed = changed }
    }

    private let system = System()

    private func module() -> AppVolumeModule {
        let module = AppVolumeModule(system: system, linger: 0)
        module.begin(AppVolumeSettings())
        return module
    }

    func testOnlyAChangedAppIsTakenAndItsSoundComesBack() {
        let module = module()
        XCTAssertTrue(system.taps.isEmpty)
        module.apply(AppVolumeSettings(apps: ["test.player": .init(volume: 0.5)]))
        XCTAssertEqual(system.taps.map(\.gain), [0.5])
        module.apply(AppVolumeSettings(apps: ["test.player": .init(volume: 0.25)]))
        XCTAssertEqual(system.taps.map(\.gain), [0.25], "the same tap, another volume")
        module.apply(AppVolumeSettings(apps: ["test.player": .init(volume: 0.25, output: "phones")]))
        XCTAssertEqual(system.taps.map(\.output), ["speakers", "phones"])
        XCTAssertTrue(system.taps[0].stopped)
        module.apply(AppVolumeSettings())
        XCTAssertTrue(system.taps[1].stopped)
        module.apply(AppVolumeSettings(apps: ["test.player": .init(volume: 0)]))
        module.stop()
        XCTAssertTrue(system.taps.allSatisfy(\.stopped))
        XCTAssertNil(system.changed)
    }

    func testAnAppThatFellSilentIsLetGoAndAGoneOutputFallsBack() {
        let module = module()
        module.apply(AppVolumeSettings(apps: ["test.player": .init(volume: 0.5, output: "gone")]))
        XCTAssertEqual(system.taps.map(\.output), ["speakers"])
        system.running[0].playing = false
        system.changed?()
        let later = expectation(description: "released")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { later.fulfill() }
        wait(for: [later], timeout: 5)
        XCTAssertTrue(system.taps[0].stopped)
        module.stop()
    }

    func testTheSettingsKeepOnlyWhatDiffersAndNeverAboveFull() {
        var settings = AppVolumeSettings()
        settings.set(.init(volume: 3), for: "a")
        XCTAssertTrue(settings.apps.isEmpty)
        settings.set(.init(volume: -1), for: "a")
        var stored = ModuleSettings()
        settings.write(into: &stored)
        XCTAssertEqual(AppVolumeSettings(settings: stored).apps["a"]?.volume, 0)
    }
}
