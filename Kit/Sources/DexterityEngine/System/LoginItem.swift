import DexterityCore
import ServiceManagement

/// Opening Dexterity at login (issue #8). Behind a protocol so tests and CI never register a real
/// login item; `EngineDependencies.live` uses `SystemLoginItem`.
protocol LoginItemControlling: AnyObject {
    /// The current state, read from the system every time.
    var state: LaunchAtLoginState { get }
    func register() throws
    func unregister() throws
}

/// `SMAppService.mainApp`: the app itself as a login item (macOS 13+).
final class SystemLoginItem: LoginItemControlling {

    var state: LaunchAtLoginState {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .disabled
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}
