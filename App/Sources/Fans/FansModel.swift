import Combine
import DexterityCore

/// Fans and temperatures (ADR-0065). Holds the newest reading only, and only while the page is on screen.
final class FansModel: ObservableObject {
    @Published private(set) var state = FansState()
    private unowned let app: AppModel
    private var watching = false

    init(app: AppModel) {
        self.app = app
    }

    func load() {
        if case .fans(let state) = app.run(.getFans) { self.state = state }
    }

    func receive(_ state: FansState) {
        self.state = state
    }

    func setEnabled(_ enabled: Bool) {
        // Switching the module off removes the helper too.
        if !enabled && state.control.enabled { app.run(.setFanControl(enabled: false)) }
        app.run(.setModuleEnabled(moduleID: "fans", enabled: enabled))
        load()
    }

    func setControl(_ enabled: Bool) {
        app.run(.setFanControl(enabled: enabled))
        load()
    }

    func choose(_ profile: FanProfile) {
        app.run(.setFanProfile(profile))
        load()
    }

    func save(_ preset: FanPreset) {
        var presets = state.presets
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        app.run(.saveFanPresets(presets))
        load()
    }

    func delete(_ preset: FanPreset) {
        app.run(.saveFanPresets(state.presets.filter { $0.id != preset.id }))
        load()
    }

    func toggleBoost() {
        app.run(.toggleFanBoost)
        load()
    }

    func check() {
        app.run(.checkFans)
        load()
    }

    func allowHelper() {
        app.run(.allowFanHelper)
        load()
    }

    /// From the page's view. The window keeps its views when it goes, so the view also watches the window.
    func setOnScreen(_ active: Bool) {
        guard active != watching else { return }
        watching = active
        app.run(.setFansOnScreen(active: active))
        if !active { state.reading = nil }
    }
}
