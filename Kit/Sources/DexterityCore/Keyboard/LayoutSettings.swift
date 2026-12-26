import Foundation

/// The module "Keyboard layouts" (#110, ADR-0055 points 5 to 9): its settings, what is wrong with them, and which layout an app that
/// comes to the front gets. Pure. Which layouts are used, for which apps and when is never logged, counted or reported (point 9).

/// One line of the list: this app gets this layout.
public struct AppLayout: Codable, Hashable, Sendable {
    /// Bundle id.
    public var app: String
    /// Input source id.
    public var layout: String

    public init(app: String, layout: String) {
        self.app = app
        self.layout = layout
    }

    private enum Key: String, CodingKey { case app, layout }

    /// A missing part stays empty: the line is kept and shown as a problem.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        app = (try? c.decodeIfPresent(String.self, forKey: .app)) ?? ""
        layout = (try? c.decodeIfPresent(String.self, forKey: .layout)) ?? ""
    }
}

/// Where the label with the layout's short name is shown after a change.
public enum LayoutLabelPlace: String, Codable, CaseIterable, Sendable {
    case textCursor, pointer, middle, off
}

public struct LayoutModuleSettings: Codable, Hashable, Sendable {
    /// The module option that holds the settings as JSON (no schema change: options are strings).
    public static let optionKey = "layouts"
    public static let labelSecondsRange: ClosedRange<Double> = 0.3...3
    public static let defaultLabelSeconds = 0.8

    public var apps: [AppLayout]
    /// The layout for every app that is not in the list; nil: leave it as it is.
    public var otherApps: String?
    /// "Remember the last layout of each app" (in memory only).
    public var remember: Bool
    public var labelPlace: LayoutLabelPlace
    public var labelSeconds: Double {
        didSet { labelSeconds = Self.clamped(labelSeconds) }
    }

    public init(apps: [AppLayout] = [], otherApps: String? = nil, remember: Bool = false,
                labelPlace: LayoutLabelPlace = .textCursor, labelSeconds: Double = defaultLabelSeconds) {
        self.apps = apps
        self.otherApps = otherApps?.isEmpty == true ? nil : otherApps
        self.remember = remember
        self.labelPlace = labelPlace
        self.labelSeconds = Self.clamped(labelSeconds)
    }

    private static func clamped(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return defaultLabelSeconds }
        return min(max(seconds, labelSecondsRange.lowerBound), labelSecondsRange.upperBound)
    }

    private enum Key: String, CodingKey { case apps, otherApps, remember, labelPlace, labelSeconds }

    /// Lenient: a missing or unknown value is the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        /// One entry that is no object does not take the others with it.
        struct Lossy: Decodable {
            var value: AppLayout?
            init(from decoder: Decoder) throws { value = try? AppLayout(from: decoder) }
        }
        self.init(apps: ((try? c.decodeIfPresent([Lossy].self, forKey: .apps)) ?? []).compactMap(\.value),
                  otherApps: (try? c.decodeIfPresent(String.self, forKey: .otherApps)) ?? nil,
                  remember: (try? c.decodeIfPresent(Bool.self, forKey: .remember)) ?? false,
                  labelPlace: (try? c.decodeIfPresent(LayoutLabelPlace.self, forKey: .labelPlace)) ?? .textCursor,
                  labelSeconds: (try? c.decodeIfPresent(Double.self, forKey: .labelSeconds)) ?? Self.defaultLabelSeconds)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(LayoutModuleSettings.self, from: Data($0.utf8)) }
            ?? LayoutModuleSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        if self == LayoutModuleSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    // MARK: - Which layout

    /// The line of the list that counts for `app`: the first complete one.
    private func listed(_ app: String) -> AppLayout? {
        apps.first { !$0.app.isEmpty && !$0.layout.isEmpty && $0.app.caseInsensitiveCompare(app) == .orderedSame }
    }

    /// The layout `app` gets as it comes to the front, or nil for "leave it". `available` are the ids that are switched on.
    ///
    /// A listed app always gets its layout, also with "remember" on; if that layout is gone, nothing is switched for it. Any other
    /// app gets the remembered one, if "remember" is on and it is still there, else the choice for all other apps.
    public func layout(for app: String, remembered: [String: String], available: Set<String>) -> String? {
        if let line = listed(app) { return available.contains(line.layout) ? line.layout : nil }
        if remember, let last = remembered[app], available.contains(last) { return last }
        return otherApps.flatMap { available.contains($0) ? $0 : nil }
    }

    // MARK: - Problems

    /// What does not work, shown in Settings and never fixed silently. With no layouts known at all (`available` empty) nothing is
    /// said to be gone.
    public func problems(available: Set<String>) -> [LayoutProblem] {
        var problems: [LayoutProblem] = []
        var seen: Set<String> = []
        var twice: Set<String> = []
        for line in apps {
            if line.app.isEmpty || line.layout.isEmpty {
                problems.append(.incomplete)
                continue
            }
            let key = line.app.lowercased()
            if !seen.insert(key).inserted {
                if twice.insert(key).inserted { problems.append(.listedTwice(app: line.app)) }
                continue
            }
            if !available.isEmpty, !available.contains(line.layout) { problems.append(.layoutMissing(app: line.app)) }
        }
        if let otherApps, !available.isEmpty, !available.contains(otherApps) { problems.append(.otherLayoutMissing) }
        return problems
    }
}

public enum LayoutProblem: Codable, Hashable, Sendable {
    case listedTwice(app: String)
    case layoutMissing(app: String)
    case otherLayoutMissing
    case incomplete

    /// The bundle id the problem is about, if it is about one app.
    public var app: String? {
        switch self {
        case .listedTwice(let app), .layoutMissing(let app): return app
        case .otherLayoutMissing, .incomplete: return nil
        }
    }

    /// `name`: the app's name, for the problems that are about one.
    public func message(appName name: String) -> String {
        switch self {
        case .listedTwice:
            return Loc.format("“%@” is in the list twice. Only the first line is used.", name, comment: "Settings → Keyboard → layouts: a problem with the list of apps and their keyboard layouts. %@ is the app's name.")
        case .layoutMissing:
            return Loc.format("The layout chosen for “%@” is not switched on in System Settings, so nothing is switched for it.", name, comment: "Settings → Keyboard → layouts: the keyboard layout (input source) chosen for an app is no longer switched on. %@ is the app's name.")
        case .otherLayoutMissing:
            return Loc.string("The layout chosen for all other apps is not switched on in System Settings, so nothing is switched for them.", comment: "Settings → Keyboard → layouts: the keyboard layout (input source) chosen for all apps not in the list is no longer switched on.")
        case .incomplete:
            return Loc.string("A line of the list in the settings file has no app or no layout and is not used.", comment: "Settings → Keyboard → layouts: a line of the list of apps with a keyboard layout, written by hand into the file, is incomplete.")
        }
    }
}

/// `getLayoutSettings`: what Settings shows.
public struct LayoutSettingsState: Codable, Hashable, Sendable {
    public var settings: LayoutModuleSettings
    public var problems: [LayoutProblem]
    /// The layouts switched on now.
    public var layouts: [KeyboardLayoutInfo]
    public var enabled: Bool

    public init(settings: LayoutModuleSettings, problems: [LayoutProblem], layouts: [KeyboardLayoutInfo], enabled: Bool) {
        self.settings = settings
        self.problems = problems
        self.layouts = layouts
        self.enabled = enabled
    }
}
