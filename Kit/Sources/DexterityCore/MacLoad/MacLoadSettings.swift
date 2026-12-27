import Foundation

/// What a notification of "Mac load" can be about.
public enum MacAlertKind: String, Codable, CaseIterable, Hashable, Sendable {
    case processor, memory, swap, disk, battery
}

/// The settings of the module "Mac load" (#172): numbers in the menu bar and notifications. Both off until switched on.
public struct MacLoadSettings: Codable, Hashable, Sendable {
    /// The module option that holds the settings as JSON.
    public static let optionKey = "macLoad"
    public static let diskLimitRange = 1...1000
    public static let defaultDiskLimit = 10

    public var menuBarProcessor: Bool
    public var menuBarMemory: Bool
    public var notifications: Bool
    /// The kinds the user switched off; a kind that is new is on.
    public var mutedKinds: Set<MacAlertKind>
    /// Free space under this many GB is little.
    public var diskLimitGB: Int

    public init(menuBarProcessor: Bool = false, menuBarMemory: Bool = false, notifications: Bool = false,
                mutedKinds: Set<MacAlertKind> = [], diskLimitGB: Int = MacLoadSettings.defaultDiskLimit) {
        self.menuBarProcessor = menuBarProcessor
        self.menuBarMemory = menuBarMemory
        self.notifications = notifications
        self.mutedKinds = mutedKinds
        self.diskLimitGB = min(max(diskLimitGB, Self.diskLimitRange.lowerBound), Self.diskLimitRange.upperBound)
    }

    public var showsInMenuBar: Bool { menuBarProcessor || menuBarMemory }

    /// The kinds that are asked for now.
    public var kinds: Set<MacAlertKind> { notifications ? Set(MacAlertKind.allCases).subtracting(mutedKinds) : [] }

    public var notifies: Bool { !kinds.isEmpty }

    private enum Key: String, CodingKey { case menuBarProcessor, menuBarMemory, notifications, mutedKinds, diskLimitGB }

    /// Lenient (ADR-0004): a missing or unreadable value takes its default, an unknown kind is dropped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(menuBarProcessor: (try? c.decodeIfPresent(Bool.self, forKey: .menuBarProcessor)) ?? false,
                  menuBarMemory: (try? c.decodeIfPresent(Bool.self, forKey: .menuBarMemory)) ?? false,
                  notifications: (try? c.decodeIfPresent(Bool.self, forKey: .notifications)) ?? false,
                  mutedKinds: Set(((try? c.decodeIfPresent([String].self, forKey: .mutedKinds)) ?? [])
                      .compactMap(MacAlertKind.init(rawValue:))),
                  diskLimitGB: (try? c.decodeIfPresent(Int.self, forKey: .diskLimitGB)) ?? Self.defaultDiskLimit)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(menuBarProcessor, forKey: .menuBarProcessor)
        try c.encode(menuBarMemory, forKey: .menuBarMemory)
        try c.encode(notifications, forKey: .notifications)
        try c.encode(mutedKinds.map(\.rawValue).sorted(), forKey: .mutedKinds)
        try c.encode(diskLimitGB, forKey: .diskLimitGB)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(MacLoadSettings.self, from: Data($0.utf8)) }
            ?? MacLoadSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        if self == MacLoadSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }
}
