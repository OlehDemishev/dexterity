import Foundation

/// Where the Cleaner looks: only files that programs make again by themselves (ADR-0075).
public enum CleanerPlace: String, CaseIterable, Sendable {
    case caches, logs, developerBuilds

    /// Under the home folder.
    public var folder: String {
        switch self {
        case .caches: return "Library/Caches"
        case .logs: return "Library/Logs"
        case .developerBuilds: return "Library/Developer/Xcode/DerivedData"
        }
    }

    /// Apple's own entries and Dexterity's are left alone.
    public func mayOffer(_ entry: String) -> Bool {
        let name = entry.lowercased()
        guard !name.hasPrefix("."), !name.contains("/") else { return false }
        return !name.hasPrefix("com.apple.") && name != "cloudkit" && name != "dexterity" && !name.hasPrefix("app.dexterity")
    }
}
