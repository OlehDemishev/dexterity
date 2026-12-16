import Foundation

/// An installed app as the rule editor shows it. Rules store only `bundleID`.
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var bundleID: String
    public var name: String
    /// Path of the .app bundle, for its icon. nil if unknown.
    public var path: String?

    public init(bundleID: String, name: String, path: String? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }

    public var id: String { bundleID }
}

/// The list of installed apps for the app picker (#6). The scan itself needs the file system and lives in
/// the app; this type only merges, sorts, searches and names.
public struct AppCatalog: Sendable {
    public private(set) var apps: [InstalledApp]
    private var byBundleID: [String: InstalledApp]

    public static let empty = AppCatalog(apps: [])

    /// Duplicates (the same bundle ID in two folders) keep the first one given; scan the preferred
    /// folders first. Sorted by name.
    public init(apps: [InstalledApp]) {
        var seen: [String: InstalledApp] = [:]
        var unique: [InstalledApp] = []
        for app in apps where !app.bundleID.isEmpty {
            let key = app.bundleID.lowercased()
            guard seen[key] == nil else { continue }
            seen[key] = app
            unique.append(app)
        }
        self.apps = unique.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.byBundleID = seen
    }

    public func app(bundleID: String) -> InstalledApp? {
        byBundleID[bundleID.lowercased()]
    }

    /// The app's name, or the bundle ID itself if the app is not installed: a rule for an app that was
    /// removed still shows what it refers to.
    public func displayName(for bundleID: String) -> String {
        app(bundleID: bundleID)?.name ?? bundleID
    }

    public func isInstalled(_ bundleID: String) -> Bool {
        app(bundleID: bundleID) != nil
    }

    /// Apps matching `query` by name or bundle ID, leaving out `excluding` (already chosen ones).
    public func search(_ query: String, excluding: Set<String> = []) -> [InstalledApp] {
        let skip = Set(excluding.map { $0.lowercased() })
        return apps.filter { app in
            !skip.contains(app.bundleID.lowercased())
                && CatalogSearch.matches(query, title: app.name, keywords: [app.bundleID])
        }
    }
}
