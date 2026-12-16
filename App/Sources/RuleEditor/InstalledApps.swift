import AppKit
import DexterityCore
import UniformTypeIdentifiers

/// Finds installed apps for the app picker (#6). The scan runs on a background queue, never on main;
/// the picker shows a spinner until it is done. Icons are read on main, lazily, and cached.
final class InstalledApps: ObservableObject {
    @Published private(set) var catalog = AppCatalog.empty
    @Published private(set) var isScanning = false

    private var scanned = false
    private let icons = NSCache<NSString, NSImage>()

    /// Folders scanned for .app bundles, preferred first (a duplicate bundle ID keeps the first copy).
    /// One level of subfolders is searched too (for example /Applications/Setapp).
    private static var folders: [URL] {
        let fm = FileManager.default
        var urls = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities")
        ]
        urls += fm.urls(for: .applicationDirectory, in: .userDomainMask)
        return urls
    }

    /// Scans once per launch. `extraBundleIDs`: IDs used in rules, looked up by bundle ID if they are not
    /// in the usual folders (Finder lives in /System/Library/CoreServices, for example).
    func scanIfNeeded(extraBundleIDs: [String]) {
        guard !scanned else { return }
        scanned = true
        isScanning = true
        // Running apps are read here on main; NSRunningApplication is cheap and main-friendly.
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> InstalledApp? in
                guard let id = app.bundleIdentifier else { return nil }
                return InstalledApp(bundleID: id, name: app.localizedName ?? id, path: app.bundleURL?.path)
            }
        DispatchQueue.global(qos: .userInitiated).async {
            var found = Self.scan(Self.folders)
            found += running
            let known = Set(found.map { $0.bundleID.lowercased() })
            for id in Set(extraBundleIDs + ["com.apple.finder"]) where !known.contains(id.lowercased()) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), let app = Self.app(at: url) {
                    found.append(app)
                }
            }
            let catalog = AppCatalog(apps: found)
            DispatchQueue.main.async {
                self.catalog = catalog
                self.isScanning = false
            }
        }
    }

    func icon(for bundleID: String) -> NSImage {
        if let cached = icons.object(forKey: bundleID as NSString) { return cached }
        let image: NSImage
        if let path = catalog.app(bundleID: bundleID)?.path {
            image = NSWorkspace.shared.icon(forFile: path)
        } else {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        // Not cached until the scan is done: an app found later must get its own icon.
        if !isScanning && !catalog.apps.isEmpty { icons.setObject(image, forKey: bundleID as NSString) }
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
