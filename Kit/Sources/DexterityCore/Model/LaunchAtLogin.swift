import Foundation

/// Whether Dexterity starts at login. The system (SMAppService) is the source of truth: the user can
/// change it in System Settings → General → Login Items, so the engine never stores its own copy.
public enum LaunchAtLoginState: String, Codable, Hashable, Sendable {
    /// Registered and allowed to run at login.
    case enabled
    /// Not registered.
    case disabled
    /// Registered, but the user has to allow it in System Settings → Login Items.
    case requiresApproval
    /// The system cannot find the app to register (for example, it runs from an unusual location).
    case unavailable

    /// True when the toggle in the section General should show "on".
    public var isOn: Bool {
        self == .enabled || self == .requiresApproval
    }
}

/// Launch at login is turned on by default once, after the first successful setup
/// (the first time Accessibility is granted). After that it is the user's choice and is never changed
/// again, whether they turn it off in Dexterity or in System Settings.
public enum LaunchAtLoginDefault {
    public enum Decision: Equatable, Sendable {
        /// Nothing to do now: setup is not finished, the default was already applied,
        /// or auto-enabling is not allowed in this build.
        case wait
        /// Launch at login is already on (or waiting for approval): only remember that the default is applied.
        case markApplied
        /// Register the login item and remember that the default is applied.
        case enable
    }

    /// - Parameters:
    ///   - alreadyApplied: `AppSettings.launchAtLoginDefaultApplied`.
    ///   - accessibilityGranted: setup counts as successful once Accessibility is granted.
    ///   - autoEnableAllowed: false in Debug builds, so `make run` does not register build products.
    ///   - current: the state reported by the system.
    public static func decide(
        alreadyApplied: Bool,
        accessibilityGranted: Bool,
        autoEnableAllowed: Bool,
        current: LaunchAtLoginState
    ) -> Decision {
        guard !alreadyApplied, autoEnableAllowed, accessibilityGranted else { return .wait }
        return current.isOn ? .markApplied : .enable
    }
}
