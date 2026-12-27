import AppKit
import DexterityCore
import DiskArbitration

// Adapted from AI Hub Bar (AIHubBar/Services/QuickTools.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// What "Quick actions" uses from the Mac (#172). The default (`NoQuickActionSystem`) does nothing: only
/// `EngineDependencies.live` scripts other apps, lists volumes and ejects one.
protocol QuickActionSystem: AnyObject {
    /// Main thread; returns at once. `done` comes later on any thread, or never.
    func run(_ script: QuickScript, done: @escaping (QuickScriptRun) -> Void)
    /// The mounted volumes, hidden ones too. Never called on main or the input thread.
    func volumes() -> [MountedVolume]
    /// Ejects as Finder does, never by force; false if macOS refused. May block for many seconds. Never on main.
    func eject(path: String) -> Bool
}

final class NoQuickActionSystem: QuickActionSystem {
    func run(_ script: QuickScript, done: @escaping (QuickScriptRun) -> Void) {}
    func volumes() -> [MountedVolume] { [] }
    func eject(path: String) -> Bool { false }
}

/// The real Mac.
final class LiveQuickActionSystem: QuickActionSystem {
    /// Long enough to read and answer the question of macOS about Automation at the first use.
    static let scriptLimit: TimeInterval = 60

    func run(_ script: QuickScript, done: @escaping (QuickScriptRun) -> Void) {
        CommandOutput.run("/usr/bin/osascript", ["-e", script.source], limit: Self.scriptLimit, keepErrors: true) {
            done(QuickScriptRun(status: $0.status, errorOutput: $0.errorOutput, timedOut: $0.timedOut))
        }
    }

    func volumes() -> [MountedVolume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
                                      .volumeIsInternalKey, .volumeIsBrowsableKey]
        let session = DASessionCreate(kCFAllocatorDefault)
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: []) ?? []).map { url in
            // Read anew: a volume that was just ejected must not be answered from the URL's own memory.
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let values = try? fresh.resourceValues(forKeys: Set(keys))
            return MountedVolume(path: url.path, name: values?.volumeName ?? url.lastPathComponent, isLocal: values?.volumeIsLocal,
                                 isEjectable: values?.volumeIsEjectable, isRemovable: values?.volumeIsRemovable,
                                 isInternal: values?.volumeIsInternal, isBrowsable: values?.volumeIsBrowsable,
                                 devices: Self.devices(of: url, session: session))
        }
    }

    func eject(path: String) -> Bool {
        (try? NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: path, isDirectory: true))) != nil
    }

    /// The whole disk the volume is mounted from, and the device that disk is on.
    private static func devices(of url: URL, session: DASession?) -> Set<String> {
        var devices: Set<String> = []
        var info = statfs()
        if url.withUnsafeFileSystemRepresentation({ path in path.map { statfs($0, &info) == 0 } ?? false }) {
            let from = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if let disk = EjectChoice.wholeDisk(from) { devices.insert(disk) }
        }
        if let session, let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
           let description = DADiskCopyDescription(disk) as? [String: Any],
           let device = description[kDADiskDescriptionDevicePathKey as String] as? String {
            devices.insert(device)
        }
        return devices
    }
}
