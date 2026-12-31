import DexterityCore
import Foundation

/// The module "App volume" (roadmap step 6): an app can be quieter than the others, or play through another output. Off
/// until the user switches it on. An app's sound is taken only while it has a setting and plays. Main thread.
final class AppVolumeModule: DexterityModule {
    static let moduleID = "appvolume"

    let id = AppVolumeModule.moduleID
    var title: String { Loc.string("App volume", comment: "The name of the feature that gives each app its own volume and sound output.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    private let system: AppAudioSystem
    /// How long an app that fell silent stays taken: it may only have paused.
    private let linger: TimeInterval
    private var settings = AppVolumeSettings()
    private var taps: [String: (tap: AudioTap, processes: [UInt32], output: String)] = [:]
    private var releases: [String: DispatchWorkItem] = [:]

    init(system: AppAudioSystem = NoAppAudio(), linger: TimeInterval = 10) {
        (self.system, self.linger) = (system, linger)
    }

    func start(context: ModuleContext) -> Bool {
        begin(AppVolumeSettings(settings: context.settings))
        return true
    }

    func begin(_ settings: AppVolumeSettings) {
        isRunning = true
        self.settings = settings
        system.watch { [weak self] in self?.reconcile() }
        reconcile()
    }

    func stop() {
        isRunning = false
        system.watch(nil)
        releases.values.forEach { $0.cancel() }
        releases = [:]
        for taken in taps.values { taken.tap.stop() }
        taps = [:]
    }

    /// New settings while it runs.
    func apply(_ new: AppVolumeSettings) {
        settings = new
        if isRunning { reconcile() }
    }

    func state(enabled: Bool, settings: AppVolumeSettings) -> AppVolumeState {
        AppVolumeState(enabled: enabled, supported: system.isSupported,
                       apps: system.apps().filter { $0.playing || settings.apps[$0.bundleID] != nil },
                       outputs: system.outputs(), settings: settings)
    }

    private func reconcile() {
        guard isRunning else { return }
        let apps = settings.apps.isEmpty ? [] : system.apps()
        let outputs = settings.apps.isEmpty ? [] : Set(system.outputs().map(\.uid))
        let usual = settings.apps.isEmpty ? nil : system.defaultOutput()
        for (bundleID, taken) in taps where settings.apps[bundleID] == nil || !apps.contains(where: { $0.bundleID == bundleID }) {
            taken.tap.stop()
            taps[bundleID] = nil
        }
        for app in apps {
            guard let wanted = settings.apps[app.bundleID] else { continue }
            // A device that is gone: the Mac's output until it is back.
            guard let output = wanted.output.flatMap({ outputs.contains($0) ? $0 : nil }) ?? usual else { continue }
            if app.playing {
                releases.removeValue(forKey: app.bundleID)?.cancel()
            } else if taps[app.bundleID] != nil, releases[app.bundleID] == nil {
                let release = DispatchWorkItem { [weak self] in
                    self?.releases[app.bundleID] = nil
                    self?.taps.removeValue(forKey: app.bundleID)?.tap.stop()
                }
                releases[app.bundleID] = release
                DispatchQueue.main.asyncAfter(deadline: .now() + linger, execute: release)
            }
            if let taken = taps[app.bundleID] {
                if taken.processes == app.processes, taken.output == output {
                    taken.tap.setGain(Float(wanted.volume))
                    continue
                }
                taken.tap.stop()
                taps[app.bundleID] = nil
            }
            guard app.playing, let tap = system.tap(processes: app.processes, output: output, gain: Float(wanted.volume)) else { continue }
            taps[app.bundleID] = (tap, app.processes, output)
        }
    }
}
