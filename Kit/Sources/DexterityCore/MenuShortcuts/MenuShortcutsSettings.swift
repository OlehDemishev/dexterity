import Foundation

/// The module "Menu shortcuts" (#113, ADR-0057): its settings. Pure.

/// Which Command key opens the list when it is held.
public enum CommandSide: String, Codable, CaseIterable, Sendable {
    case either, left, right

    /// Virtual key codes of the keys that count.
    public var keyCodes: Set<UInt16> {
        switch self {
        case .either: return [54, 55]
        case .left: return [55]
        case .right: return [54]
        }
    }
}

public struct MenuShortcutsSettings: Codable, Hashable, Sendable {
    /// The module option that holds the settings as JSON (no schema change: options are strings).
    public static let optionKey = "menuShortcuts"
    public static let holdRange: ClosedRange<Double> = 0.5...3
    public static let defaultHold = 1.0

    /// How long Command is held alone before the list opens.
    public var holdSeconds: Double {
        didSet { holdSeconds = Self.clamped(holdSeconds) }
    }
    public var side: CommandSide
    public var showAppleMenu: Bool
    /// Bundle ids of apps in which holding Command does nothing.
    public var exceptions: [String]

    public init(holdSeconds: Double = defaultHold, side: CommandSide = .either, showAppleMenu: Bool = false,
                exceptions: [String] = []) {
        self.holdSeconds = Self.clamped(holdSeconds)
        self.side = side
        self.showAppleMenu = showAppleMenu
        self.exceptions = exceptions
    }

    private static func clamped(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return defaultHold }
        return min(max(seconds, holdRange.lowerBound), holdRange.upperBound)
    }

    private enum Key: String, CodingKey { case holdSeconds, side, showAppleMenu, exceptions }

    /// Lenient: a missing or unknown value is the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        /// One entry that is no text does not take the others with it.
        struct Lossy: Decodable {
            var value: String?
            init(from decoder: Decoder) throws { value = try? String(from: decoder) }
        }
        self.init(holdSeconds: (try? c.decodeIfPresent(Double.self, forKey: .holdSeconds)) ?? Self.defaultHold,
                  side: (try? c.decodeIfPresent(CommandSide.self, forKey: .side)) ?? .either,
                  showAppleMenu: (try? c.decodeIfPresent(Bool.self, forKey: .showAppleMenu)) ?? false,
                  exceptions: ((try? c.decodeIfPresent([Lossy].self, forKey: .exceptions)) ?? []).compactMap(\.value))
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(MenuShortcutsSettings.self, from: Data($0.utf8)) }
            ?? MenuShortcutsSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        if self == MenuShortcutsSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    public func isException(_ bundleID: String) -> Bool {
        exceptions.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}

/// `getMenuShortcutsSettings`: what the section Keyboard shows.
public struct MenuShortcutsSettingsState: Codable, Hashable, Sendable {
    public var settings: MenuShortcutsSettings
    public var enabled: Bool
    /// The keyboard module runs: without it holding Command is not seen.
    public var keyboardRunning: Bool

    public init(settings: MenuShortcutsSettings, enabled: Bool, keyboardRunning: Bool) {
        self.settings = settings
        self.enabled = enabled
        self.keyboardRunning = keyboardRunning
    }
}
