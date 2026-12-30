import Combine
import Foundation
import DexterityCore

/// Mac load (#172, ADR-0062), for the menu, the menu bar and the section System. It only sends commands (ADR-0003): `getMacLoad`
/// reads what the engine has, `saveMacLoad`, `setMacSectionOnScreen` and `setModuleEnabled` change it; the readings themselves
/// come from `Engine.onMacLoad`. They are shown and forgotten (ADR-0015).
final class MacLoadModel: ObservableObject {
    static let moduleID = "macload"

    @Published private(set) var state = MacLoadState()
    @Published private(set) var permission = NotificationPermission.notAsked
    /// Who has the readings on screen: the engine is told of the first and the last.
    enum Viewer: Hashable { case menu, overview }
    private(set) var viewers: Set<Viewer> = []

    private unowned let app: AppModel
    private let notifications: NotificationSending
    private var cancellables: Set<AnyCancellable> = []

    init(app: AppModel, notifications: NotificationSending) {
        self.app = app
        self.notifications = notifications
        app.$modules.removeDuplicates().map { _ in () }
            .merge(with: app.$status.map(\.macLoadRevision).removeDuplicates().map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.load() } }
            .store(in: &cancellables)
        load()
    }

    var settings: MacLoadSettings { state.settings }

    #if DEBUG
    /// For `AppCheck --render` only.
    func permissionForRender(_ answer: NotificationPermission) { permission = answer }
    #endif
    var menuBarText: String? { MacLoadText.menuBar(state) }

    func load() {
        guard case .macLoad(let next) = app.engine.execute(.getMacLoad, from: .ui) else { return }
        receive(next)
    }

    /// A reading from the engine.
    func receive(_ next: MacLoadState) {
        if next != state { state = next }
    }

    func alert(_ alert: MacAlert) {
        let text = MacLoadText.notification(alert)
        notifications.send(id: "app.dexterity.mac-load.\(alert.kind.rawValue)", title: text.title, body: text.body)
        // Refused meanwhile: the switch goes off, and with it the reading for notifications nobody gets.
        refreshPermission()
    }

    /// The menu's section.
    func sectionVisible(_ visible: Bool) { setViewer(.menu, visible) }

    func setViewer(_ viewer: Viewer, _ visible: Bool) {
        let watched = !viewers.isEmpty
        if visible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        guard watched != !viewers.isEmpty else { return }
        _ = app.engine.execute(.setMacSectionOnScreen(active: !viewers.isEmpty), from: .ui)
        load()
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: Self.moduleID, enabled: enabled))
        load()
    }

    func change(_ edit: (inout MacLoadSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        app.run(.saveMacLoad(settings: next))
        load()
    }

    /// Switching notifications on asks macOS first; the switch goes on only if it says yes.
    func setNotifications(_ on: Bool) {
        guard on else { return change { $0.notifications = false } }
        notifications.request { [weak self] answer in
            guard let self else { return }
            permission = answer
            if answer == .allowed { change { $0.notifications = true } }
        }
    }

    /// When the section System shows it: macOS may have been told something else meanwhile. A switch that cannot work goes off.
    func refreshPermission() {
        notifications.permission { [weak self] answer in
            guard let self else { return }
            permission = answer
            // Not asked: a config folder from another Mac, or the permission was reset. Switching it on asks.
            if answer != .allowed, settings.notifications { change { $0.notifications = false } }
        }
    }

    static let notificationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=app.dexterity")
}
