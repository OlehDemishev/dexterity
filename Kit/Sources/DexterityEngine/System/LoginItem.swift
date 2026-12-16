import DexterityCore
import ServiceManagement

/// Opening Dexterity at login (issue #8). Behind a protocol so tests and CI never register a real
/// login item; the engine gets `SystemLoginItem` by default.
public protocol LoginItemControlling: AnyObject {
    /// The current state, read from the system every time.
    var state: LaunchAtLoginState { get }
    func register() throws
    func unregister() throws
}

/// `SMAppService.mainApp`: the app itself as a login item (macOS 13+).
public final class SystemLoginItem: LoginItemControlling {
    public init() {}

    public var state: LaunchAtLoginState {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .disabled
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    /// Opens System Settings → General → Login Items, where the user approves or removes the item.
    public static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
