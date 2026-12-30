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
        app.run(.setModuleEnabled(moduleID: "fans", enabled: enabled))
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
