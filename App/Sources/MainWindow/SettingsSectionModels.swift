import Combine
import DexterityCore

/// The section System (#180, ADR-0064): the chosen page, and what is read as it comes on screen and as the window comes to the
/// front. The settings are no viewer of the Mac's readings (`MacLoadRhythm`).
final class SystemSectionModel: SectionPages<SystemPage> {
    /// The apps of Keep Awake's list and picker.
    let apps = InstalledApps()

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        super.init(page: .keepAwake)
    }

    override func show() {
        read()
        if page == .keepAwake { apps.scan(extraBundleIDs: app.keepAwake.settings.whileApps) }
    }

    override func cameBack() { read() }

    private func read() {
        switch page {
        case .keepAwake: app.keepAwake.load()
        case .macLoad:
            app.macLoad.load()
            // Back from System Settings, where notifications may have been allowed or refused.
            app.macLoad.refreshPermission()
        case .fans: app.fans.load()
        case .quickActions: app.quickActions.load()
        case .radialMenu: app.radialMenu.load()
        case .sound:
            app.appVolume.load()
            app.microphone.load()
        }
    }
}

/// A section without pages.
enum OnePage: Hashable { case only }

/// The section General: the login item and the language may have been changed in System Settings meanwhile.
final class GeneralSectionModel: SectionPages<OnePage> {
    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        super.init(page: .only)
    }

    override func show() { read() }
    override func cameBack() { read() }

    private func read() {
        app.refreshStatus()
        // The main window's model says it, on the main thread.
        MainActor.assumeIsolated { app.language.refresh() }
    }
}

/// The section Permissions. Accessibility comes with the status; Input Monitoring is asked of macOS here.
final class PermissionsSectionModel: SectionPages<OnePage> {
    @Published private(set) var inputMonitoringGranted = false

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        super.init(page: .only)
    }

    override func show() { read() }
    override func cameBack() { read() }

    func requestInputMonitoring() {
        app.system.requestInputMonitoring()
        read()
    }

    private func read() {
        app.refreshStatus()
        inputMonitoringGranted = app.system.inputMonitoringGranted()
    }
}
