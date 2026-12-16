import AppKit
import DexterityCore
import UniformTypeIdentifiers

/// Finds installed apps for the app picker (#6). The scan runs on a background queue, never on main;
/// the picker shows a spinner until it is done. Icons are read on main, lazily, and cached.
final class InstalledApps: ObservableObject {
    @Published private(set) var catalog = AppCatalog.empty
    @Published private(set) var isScanning = false

    private let icons = NSCache<NSString, NSImage>()
    /// Bundle IDs already looked up through Launch Services without success, until the next scan.
    private var notFound = Set<String>()

    /// Folders scanned for .app bundles, preferred first (a duplicate bundle ID keeps the first copy).
    /// One level of subfolders is searched too (/Applications/Utilities, /System/Applications/Utilities,
    /// /Applications/Setapp).
    private static var folders: [URL] {
        [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications")]
            + FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask)
    }

    /// Scans the app folders on a background queue. Called each time the Rules window opens, so an app
    /// installed meanwhile shows up. `extraBundleIDs`: IDs used in rules, looked up by bundle ID on main
    /// after the scan if they are not in the usual folders (Finder lives in /System/Library/CoreServices).
    func scan(extraBundleIDs: [String]) {
        guard !isScanning else { return }
        isScanning = true
        // Running apps are read here on main (AppKit only on main, CLAUDE.md rule 1).
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> InstalledApp? in
                guard let id = app.bundleIdentifier else { return nil }
                return InstalledApp(bundleID: id, name: app.localizedName ?? id, path: app.bundleURL?.path)
            }
        // Plain file system work only on the background queue: FileManager and Bundle.
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.scan(Self.folders) + running
            DispatchQueue.main.async {
                self.catalog = AppCatalog(apps: found)
                self.notFound = []
                self.icons.removeAllObjects()
                self.isScanning = false
                self.resolve(extraBundleIDs + ["com.apple.finder"])
            }
        }
    }

    /// Looks up bundle IDs that are not in the catalogue through Launch Services. Main thread; each ID
    /// is tried once per scan, so this is cheap to call whenever the rules change.
    func resolve(_ bundleIDs: [String]) {
        guard !isScanning, !catalog.apps.isEmpty else { return }
        let missing = catalog.missing(bundleIDs).filter { !notFound.contains($0.lowercased()) }
        guard !missing.isEmpty else { return }
        var found: [InstalledApp] = []
        for id in missing {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), let app = Self.app(at: url) {
                found.append(app)
            } else {
                notFound.insert(id.lowercased())
            }
        }
        if !found.isEmpty { catalog = catalog.adding(found) }
    }

    func icon(for bundleID: String) -> NSImage {
        if let cached = icons.object(forKey: bundleID as NSString) { return cached }
        guard let path = catalog.app(bundleID: bundleID)?.path else {
            // Not cached: the app may still be found, and must then get its own icon.
            return NSWorkspace.shared.icon(for: .applicationBundle)
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons.setObject(image, forKey: bundleID as NSString)
        return image
    }

    // MARK: - Background

    private static func scan(_ folders: [URL]) -> [InstalledApp] {
        var apps: [InstalledApp] = []
        for folder in folders {
            collect(in: folder, depth: 1, into: &apps)
        }
        return apps
    }

    private static func collect(in folder: URL, depth: Int, into apps: inout [InstalledApp]) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return }
        for item in items {
            if item.pathExtension == "app" {
                if let app = app(at: item) { apps.append(app) }
            } else if depth > 0, (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                collect(in: item, depth: depth - 1, into: &apps)
            }
        }
    }

    private static func app(at url: URL) -> InstalledApp? {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        let trimmed = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        return InstalledApp(bundleID: id, name: trimmed, path: url.path)
    }
}
