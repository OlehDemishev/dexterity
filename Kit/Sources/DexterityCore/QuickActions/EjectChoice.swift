import Foundation

/// A mounted volume, as far as "Eject disks" looks at it (#172).
public struct MountedVolume: Equatable, Sendable {
    public var path: String
    public var name: String
    /// nil: macOS did not say, which counts as no.
    public var isLocal: Bool?
    public var isEjectable: Bool?
    public var isRemovable: Bool?
    public var isInternal: Bool?
    /// Shown by Finder; a hidden volume is not one of the user's disks.
    public var isBrowsable: Bool?
    /// What the volume lies on: the whole disk of its BSD name and the device itself. Volumes of one disk share one.
    public var devices: Set<String>

    public init(path: String, name: String, isLocal: Bool? = true, isEjectable: Bool? = false, isRemovable: Bool? = false,
                isInternal: Bool? = nil, isBrowsable: Bool? = true, devices: Set<String> = []) {
        self.path = path
        self.name = name
        self.isLocal = isLocal
        self.isEjectable = isEjectable
        self.isRemovable = isRemovable
        self.isInternal = isInternal
        self.isBrowsable = isBrowsable
        self.devices = devices
    }
}

public enum EjectChoice {
    /// The volumes "Eject disks" ejects: local ones that are ejectable, removable or on an external device. Never the startup
    /// volume, never a volume that holds one of `protected` (the running app, the config folder) and never a volume on the
    /// same disk as one of these (another volume of the startup disk, a second partition beside the app's), never a hidden one.
    /// `protected` are paths; the volume of each is the longest mount point it lies on.
    public static func choose(_ volumes: [MountedVolume], protected: [String]) -> [MountedVolume] {
        var guarded = volumes.filter { $0.path == "/" }
        for path in protected {
            let holding = volumes.filter { holds($0.path, path) }
            if let volume = holding.max(by: { $0.path.count < $1.path.count }) { guarded.append(volume) }
        }
        let guardedPaths = Set(guarded.map(\.path))
        let guardedDevices = guarded.reduce(into: Set<String>()) { $0.formUnion($1.devices) }
        return volumes.filter { volume in
            guard volume.path != "/", !guardedPaths.contains(volume.path), volume.devices.isDisjoint(with: guardedDevices) else {
                return false
            }
            guard volume.isLocal == true, volume.isBrowsable == true else { return false }
            return volume.isEjectable == true || volume.isRemovable == true || volume.isInternal == false
        }
    }

    /// The whole disk of a BSD name as `statfs` gives it: "/dev/disk3s1s1" is "disk3". nil for anything else (a network share).
    public static func wholeDisk(_ mountedFrom: String) -> String? {
        let prefix = "/dev/disk"
        guard mountedFrom.hasPrefix(prefix) else { return nil }
        let digits = mountedFrom.dropFirst(prefix.count).prefix { $0.isNumber }
        return digits.isEmpty ? nil : "disk" + digits
    }

    /// Upper and lower case are the same, as on most disks: where they are not, a disk too many stays, never one too few.
    private static func holds(_ mount: String, _ path: String) -> Bool {
        let mount = mount.precomposedStringWithCanonicalMapping.lowercased()
        let path = path.precomposedStringWithCanonicalMapping.lowercased()
        return mount == "/" || path == mount || path.hasPrefix(mount + "/")
    }
}
