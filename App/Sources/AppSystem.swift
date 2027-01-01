import Foundation
import DexterityEngine
import ServiceManagement

/// What the main window's sections do to the Mac itself, past the engine (#180): macOS's permissions and panes, the language
/// value and the restart. The default does nothing and reads nothing, so that a check opens no pane, changes no language and
/// quits nothing; only `DexterityApp` takes `.live`.
struct AppSystem {
    var inputMonitoringGranted: () -> Bool = { false }
    var requestInputMonitoring: () -> Void = {}
    var screenRecordingGranted: () -> Bool = { false }
    var openPrivacySettings: (Permission) -> Void = { _ in }
    var openLoginItemsSettings: () -> Void = {}
    var language = LanguageStore.inMemory()
    /// The socket of the `dex` command line (ADR-0069).
    var dex = DexAccess()
    /// What the clipboard history reads and writes (ADR-0075).
    var clipboard = ClipboardAccess()
    var ports = PortAccess()
    var uninstall = UninstallAccess()
    var cleaner = CleanerAccess()
    var brew = BrewAccess()
    var commandBar = CommandBarAccess()
    var utilityDefaults: UserDefaults?
    /// Where the Scratchpad keeps its text; nil keeps it in memory.
    var scratchpadFile: URL?
    /// Lets the Shortcuts actions reach the engine.
    var serveShortcuts: @MainActor (Engine) -> Void = { _ in }
    var restart: @MainActor (AppModel) -> Void = { _ in }

    /// Hands over the `dexterity://` links the app is opened with. By default none arrive.
    var receiveLinks: (@escaping @MainActor (URL) -> Void) -> Void = { _ in }

    static var live: AppSystem {
        AppSystem(inputMonitoringGranted: { Permissions.isInputMonitoringGranted },
                  requestInputMonitoring: { Permissions.requestInputMonitoring() },
                  screenRecordingGranted: { Permissions.isScreenRecordingGranted },
                  openPrivacySettings: { Permissions.openSettings(for: $0) },
                  openLoginItemsSettings: { SMAppService.openSystemSettingsLoginItems() },
                  language: .live,
                  dex: .live,
                  clipboard: .live,
                  ports: .live,
                  uninstall: .live(),
                  cleaner: .live(),
                  brew: .live,
                  commandBar: .live,
                  utilityDefaults: .standard,
                  scratchpadFile: ScratchpadModel.defaultFile,
                  serveShortcuts: { DexterityIntents.engine = $0 },
                  restart: { AppRestart.now(model: $0) },
                  receiveLinks: { take in MainActor.assumeIsolated { LinkDelegate.receive(take) } })
    }
}
