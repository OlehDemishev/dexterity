import Foundation

/// Folder layout in ~/Library/Application Support/Dexterity/ (ADR-0004):
///   config.json            — AppSettings
///   modules/<id>.json      — ModuleSettings
///   rules/<profile>.json   — RuleFile
///   backups/               — copies taken before every write
///   recordings/            — touch recordings (ADR-0007)
/// Every file carries `schemaVersion`. Bump it and add a migration in ConfigMigrations when the format changes.
public enum ConfigSchema {
    public static let currentVersion = 1
}

/// Thresholds in normalized trackpad units (0…1) and seconds.
public struct GestureSettings: Codable, Hashable, Sendable {
    public var tapMaxDuration: Double
    public var tapMaxMovement: Double
    public var swipeMinDistance: Double
    public var pinchMinRatioChange: Double
    public var invertY: Bool

    public init(
        tapMaxDuration: Double = 0.25,
        tapMaxMovement: Double = 0.04,
        swipeMinDistance: Double = 0.12,
        pinchMinRatioChange: Double = 0.35,
        invertY: Bool = false
    ) {
        self.tapMaxDuration = tapMaxDuration
        self.tapMaxMovement = tapMaxMovement
        self.swipeMinDistance = swipeMinDistance
        self.pinchMinRatioChange = pinchMinRatioChange
        self.invertY = invertY
    }

    enum CodingKeys: String, CodingKey {
        case tapMaxDuration, tapMaxMovement, swipeMinDistance, pinchMinRatioChange, invertY
    }

    public init(from decoder: Decoder) throws {
        let d = GestureSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tapMaxDuration = try c.decodeIfPresent(Double.self, forKey: .tapMaxDuration) ?? d.tapMaxDuration
        tapMaxMovement = try c.decodeIfPresent(Double.self, forKey: .tapMaxMovement) ?? d.tapMaxMovement
        swipeMinDistance = try c.decodeIfPresent(Double.self, forKey: .swipeMinDistance) ?? d.swipeMinDistance
        pinchMinRatioChange = try c.decodeIfPresent(Double.self, forKey: .pinchMinRatioChange) ?? d.pinchMinRatioChange
        invertY = try c.decodeIfPresent(Bool.self, forKey: .invertY) ?? d.invertY
    }
}

/// config.json
public struct AppSettings: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var activeProfile: String
    public var showHUD: Bool
    /// Bundle IDs where Dexterity does nothing at all (games, remote desktop).
    public var excludedApps: [String]
    public var gestures: GestureSettings
    /// True once launch at login was turned on by default after the first successful setup
    /// (LaunchAtLoginDefault), or once the user chose for themselves. Never auto-enabled again after that.
    /// The on/off state itself is not stored here: the system owns it.
    public var launchAtLoginDefaultApplied: Bool

    public init(
        schemaVersion: Int = ConfigSchema.currentVersion,
        activeProfile: String = "default",
        showHUD: Bool = true,
        excludedApps: [String] = [],
        gestures: GestureSettings = GestureSettings(),
        launchAtLoginDefaultApplied: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.activeProfile = activeProfile
        self.showHUD = showHUD
        self.excludedApps = excludedApps
        self.gestures = gestures
        self.launchAtLoginDefaultApplied = launchAtLoginDefaultApplied
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, activeProfile, showHUD, excludedApps, gestures, launchAtLoginDefaultApplied
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        activeProfile = try c.decodeIfPresent(String.self, forKey: .activeProfile) ?? "default"
        showHUD = try c.decodeIfPresent(Bool.self, forKey: .showHUD) ?? true
        excludedApps = try c.decodeIfPresent([String].self, forKey: .excludedApps) ?? []
        gestures = try c.decodeIfPresent(GestureSettings.self, forKey: .gestures) ?? GestureSettings()
        // Added after schema version 1 as an optional key: a missing key means "not yet applied".
        launchAtLoginDefaultApplied = try c.decodeIfPresent(Bool.self, forKey: .launchAtLoginDefaultApplied) ?? false
    }
}

/// modules/<id>.json
public struct ModuleSettings: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var enabled: Bool
    /// Module-specific options. Typed decoding is the module's job.
    public var options: [String: String]

    public init(schemaVersion: Int = ConfigSchema.currentVersion, enabled: Bool = true, options: [String: String] = [:]) {
        self.schemaVersion = schemaVersion
        self.enabled = enabled
        self.options = options
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, enabled, options }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        options = try c.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }
}

/// rules/<profile>.json
public struct RuleFile: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var profile: String
    public var rules: [Rule]

    public init(schemaVersion: Int = ConfigSchema.currentVersion, profile: String, rules: [Rule]) {
        self.schemaVersion = schemaVersion
        self.profile = profile
        self.rules = rules
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, profile, rules }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        profile = try c.decodeIfPresent(String.self, forKey: .profile) ?? "default"
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
    }

    /// Rules on first launch.
    public static var defaultRules: RuleFile {
        RuleFile(profile: "default", rules: [
            Rule(
                name: "Quit app",
                trigger: .trackpadTap(fingers: 4),
                exceptApps: ["com.apple.finder"],
                actions: [.quitFrontApp]
            ),
            Rule(
                name: "Close window",
                // Off: a 4-finger swipe down is often taken by App Exposé.
                enabled: false,
                trigger: .trackpadSwipe(fingers: 4, direction: .down),
                actions: [.closeFrontWindow]
            ),
            Rule(
                name: "Window left half",
                trigger: .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .leftHalf)]
            ),
            Rule(
                name: "Window right half",
                trigger: .keyboardShortcut(combo: KeyCombo(key: "right", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .rightHalf)]
            ),
            Rule(
                name: "Maximize window",
                trigger: .keyboardShortcut(combo: KeyCombo(key: "return", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .maximize)]
            ),
            Rule(
                name: "Center window",
                trigger: .keyboardShortcut(combo: KeyCombo(key: "c", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .center)]
            )
        ])
    }
}

/// Upgrades older files. Each step takes raw JSON of version N and returns version N+1.
public enum ConfigMigrations {
    public typealias Step = (_ json: [String: Any]) -> [String: Any]

    /// steps[n] migrates version n -> n+1. Empty while we are at version 1.
    public static let steps: [Int: Step] = [:]

    public static func migrate(_ json: [String: Any]) -> [String: Any] {
        var current = json
        var version = current["schemaVersion"] as? Int ?? 1
        while version < ConfigSchema.currentVersion, let step = steps[version] {
            current = step(current)
            version += 1
            current["schemaVersion"] = version
        }
        return current
    }
}
