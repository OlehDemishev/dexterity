import Foundation

/// A volume and an output of its own for an app (roadmap step 6): the module "App volume". Pure.
public struct AppVolumeSettings: Codable, Hashable, Sendable {
    public static let optionKey = "appVolume"
    public static let most = 40

    public struct App: Codable, Hashable, Sendable {
        /// 0 is silent, 1 is as the app plays it. Nothing louder: that needs a limiter.
        public var volume: Double
        /// The output device's UID; nil: the Mac's output.
        public var output: String?

        public init(volume: Double = 1, output: String? = nil) {
            self.volume = volume.isFinite ? min(1, max(0, volume)) : 1
            self.output = output
        }

        public var isDefault: Bool { volume >= 1 && output == nil }

        private enum Key: String, CodingKey { case volume, output }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            self.init(volume: (try? c.decode(Double.self, forKey: .volume)) ?? 1, output: try? c.decode(String.self, forKey: .output))
        }
    }

    /// By bundle identifier. An app as it plays by itself has no entry.
    public var apps: [String: App]

    public init(apps: [String: App] = [:]) { self.apps = apps }

    public mutating func set(_ app: App, for bundleID: String) {
        if app.isDefault {
            apps[bundleID] = nil
        } else if apps[bundleID] != nil || apps.count < Self.most {
            apps[bundleID] = app
        }
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(AppVolumeSettings.self, from: Data($0.utf8)) }
            ?? AppVolumeSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        settings.options[Self.optionKey] = apps.isEmpty ? nil : (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// An app that plays sound, or could: its audio processes (a browser has helpers).
public struct AudioApp: Codable, Hashable, Sendable, Identifiable {
    public var bundleID: String
    public var name: String
    public var processes: [UInt32]
    public var playing: Bool
    public var id: String { bundleID }

    public init(bundleID: String, name: String, processes: [UInt32], playing: Bool) {
        (self.bundleID, self.name, self.processes, self.playing) = (bundleID, name, processes, playing)
    }
}

public struct AudioOutput: Codable, Hashable, Sendable, Identifiable {
    public var uid: String
    public var name: String
    public var id: String { uid }

    public init(uid: String, name: String) { (self.uid, self.name) = (uid, name) }
}

/// What the page of the section System shows.
public struct AppVolumeState: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// False on macOS 14.0 and 14.1, which cannot do it.
    public var supported: Bool
    public var apps: [AudioApp]
    public var outputs: [AudioOutput]
    public var settings: AppVolumeSettings

    public init(enabled: Bool = false, supported: Bool = true, apps: [AudioApp] = [], outputs: [AudioOutput] = [],
                settings: AppVolumeSettings = AppVolumeSettings()) {
        (self.enabled, self.supported, self.apps, self.outputs, self.settings) = (enabled, supported, apps, outputs, settings)
    }
}
