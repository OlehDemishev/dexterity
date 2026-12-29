import Foundation

/// The permission Dexterity calls Accessibility in code, as System Settings → Privacy & Security names it. macOS 27 renamed the
/// pane twice (#156), and 27.3 also has a pane still called "Accessibility" that is only for assistive apps: a text that names the
/// wrong one leads the user nowhere.
public enum AccessibilityPane: Hashable, Sendable, CaseIterable {
    /// Before macOS 27.
    case accessibility
    /// macOS 27.0 to 27.2.
    case deviceControl
    /// macOS 27.3 and later: a list with + and −, and an app is allowed for every app or only for single ones.
    case protectionOverride

    public init(version: OperatingSystemVersion) {
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _): self = .accessibility
        case (27, ..<3): self = .deviceControl
        default: self = .protectionOverride
        }
    }

    /// The pane while `$override.withValue(…) { … }` runs: tests and pictures, which must not depend on the Mac they run on.
    @TaskLocal public static var override: AccessibilityPane?

    /// The pane of this Mac.
    public static var current: AccessibilityPane { override ?? running }

    private static let running = AccessibilityPane(version: ProcessInfo.processInfo.operatingSystemVersion)

    /// macOS's own name of the pane, in the app's language.
    public var name: String {
        switch self {
        case .accessibility: return Loc.string("Accessibility", comment: "Name of the pane in System Settings → Privacy & Security before macOS 27. Use the macOS name.")
        case .deviceControl: return Loc.string("Device Control and Data Access", comment: "Name of the pane in System Settings → Privacy & Security on macOS 27.0 to 27.2. Use the macOS name.")
        case .protectionOverride: return Loc.string("System & App Protection Override", comment: "Name of the pane in System Settings → Privacy & Security on macOS 27.3 and later. Use the macOS name.")
        }
    }
}

/// The controls of the macOS 27.3 pane, word for word as macOS writes them: the steps of Dexterity's window name them.
public enum AccessibilityPaneControl: CaseIterable, Sendable {
    /// Items of the menu behind "+".
    case chooseApp, recentlyRequested
    /// The two buttons of the sheet: the one that is needed, and the blue default that is not enough.
    case overrideProtections, chooseApps
    /// The last button.
    case allow

    public var title: String {
        switch self {
        case .chooseApp: return Loc.string("Choose App…", comment: "Item of the menu behind + in System Settings → Privacy & Security → System & App Protection Override. Use the macOS text.")
        case .recentlyRequested: return Loc.string("Recently Requested", comment: "Heading in the menu behind + in System Settings → Privacy & Security → System & App Protection Override. Use the macOS text.")
        case .overrideProtections: return Loc.string("Override System Protections", comment: "Button of the macOS sheet that allows an app in every app. Use the macOS text.")
        case .chooseApps: return Loc.string("Choose Apps", comment: "Button of the macOS sheet that allows an app only in single apps. Use the macOS text.")
        case .allow: return Loc.string("Allow System & App Protection Override", comment: "Last button of the macOS sheets that allow an app. Use the macOS text.")
        }
    }
}

/// How far Dexterity is allowed. macOS 27.3 can allow an app for single apps only, which is not enough: keys are needed in every app.
public enum AccessibilityAccess: String, Codable, Hashable, Sendable {
    case none, someApps, all

    /// - Parameters:
    ///   - full: the check for every application; nil where macOS has no such check.
    ///   - plain: `AXIsProcessTrusted()`, true already when a single app may be allowed. Not asked if `full` is true.
    public init(full: Bool?, plain: () -> Bool) {
        switch full {
        case true?: self = .all
        case false?: self = plain() ? .someApps : .none
        case nil: self = plain() ? .all : .none
        }
    }

    /// A value from a newer version reads as not allowed.
    public init(from decoder: Decoder) throws {
        self = AccessibilityAccess(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
    }
}
