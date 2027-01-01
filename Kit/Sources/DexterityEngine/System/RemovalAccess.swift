import AppKit
import DexterityCore
import Foundation

/// An app that can be removed.
public struct RemovableApp: Identifiable, Equatable, Sendable {
    public let url: URL
    public let name: String
    public let bundleID: String
    public var id: String { url.path }

    public init(url: URL, name: String, bundleID: String) { (self.url, self.name, self.bundleID) = (url, name, bundleID) }
}

/// A file or folder that may go to the Trash.
public struct RemovableItem: Identifiable, Equatable, Sendable {
    public let url: URL
    public let bytes: Int64
    /// Chosen unless the user says otherwise.
    public let chosen: Bool
    public var id: String { url.path }

    public init(url: URL, bytes: Int64, chosen: Bool) { (self.url, self.bytes, self.chosen) = (url, bytes, chosen) }
}

/// What the Uninstaller reads and does (ADR-0075). Nothing is ever deleted: things go to the Trash. The default finds
/// and moves nothing. Every call may take long and is made off main.
public struct UninstallAccess: Sendable {
    public var apps: @Sendable () -> [RemovableApp]
    public var items: @Sendable (RemovableApp) -> [RemovableItem]
    public var isRunning: @Sendable (RemovableApp) -> Bool
    /// Returns what could not be moved.
    public var trash: @Sendable ([URL]) -> [URL]

    public init(apps: @escaping @Sendable () -> [RemovableApp] = { [] },
                items: @escaping @Sendable (RemovableApp) -> [RemovableItem] = { _ in [] },
                isRunning: @escaping @Sendable (RemovableApp) -> Bool = { _ in false },
                trash: @escaping @Sendable ([URL]) -> [URL] = { $0 }) {
        (self.apps, self.items, self.isRunning, self.trash) = (apps, items, isRunning, trash)
    }

    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> UninstallAccess {
        UninstallAccess(
            apps: { installedApps(in: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]) },
            items: { leftovers(of: $0, library: home.appendingPathComponent("Library")) },
            isRunning: { app in
                NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty == false
            },
            trash: { FileRemoval.trash($0) })
    }

    static func installedApps(in folders: [URL]) -> [RemovableApp] {
        var found: [RemovableApp] = []
        for folder in folders {
            let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                        options: .skipsHiddenFiles)) ?? []
            for url in entries where url.pathExtension == "app" {
                let id = Bundle(url: url)?.bundleIdentifier
                guard AppLeftovers.mayRemove(bundleID: id), let id else { continue }
                found.append(RemovableApp(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: id))
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The app itself first, then what of the Library matches it.
    static func leftovers(of app: RemovableApp, library: URL) -> [RemovableItem] {
        var items = [RemovableItem(url: app.url, bytes: FileRemoval.size(app.url), chosen: true)]
        for folder in AppLeftovers.folders {
            let url = library.appendingPathComponent(folder)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] {
                guard let match = AppLeftovers.match(name, bundleID: app.bundleID, appName: app.name) else { continue }
                let item = url.appendingPathComponent(name)
                items.append(RemovableItem(url: item, bytes: FileRemoval.size(item), chosen: match == .exact))
            }
        }
        return items
    }
}

/// Sizes and the way to the Trash, shared by the Uninstaller and the Cleaner.
enum FileRemoval {
    /// What is allocated on disk; links are counted as links, never followed.
    static func size(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func own(_ url: URL) -> Int64 {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        var total = own(url)
        if let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) {
            for case let file as URL in walk { total += own(file) }
        }
        return total
    }

    static func trash(_ urls: [URL]) -> [URL] {
        urls.filter { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) == nil }
    }
}
