import Foundation

/// A formula or cask Homebrew has installed.
public struct BrewPackage: Identifiable, Equatable, Sendable {
    public let name: String
    public let version: String
    public let isCask: Bool
    /// The version an upgrade would bring; nil: up to date.
    public var newer: String?
    /// The newest of the installed versions, which `version` lists first.
    public var latest: String { version.components(separatedBy: ", ")[0] }
    public var id: String { (isCask ? "cask:" : "formula:") + name }

    public init(name: String, version: String, isCask: Bool, newer: String? = nil) {
        (self.name, self.version, self.isCask, self.newer) = (name, version, isCask, newer)
    }
}

/// What the Homebrew window asks of `brew` (ADR-0075).
public enum BrewOperation: Equatable, Sendable {
    /// Gets the news of Homebrew's list of packages.
    case update
    case upgrade(BrewPackage)
    case upgradeAll
    case uninstall(BrewPackage)

    /// Nil: a name that `brew` could take for an option is never passed on.
    public var arguments: [String]? {
        func named(_ verb: String, _ package: BrewPackage) -> [String]? {
            guard BrewList.isName(package.name) else { return nil }
            return [verb, package.isCask ? "--cask" : "--formula", package.name]
        }
        switch self {
        case .update: return ["update"]
        case .upgrade(let package): return named("upgrade", package)
        case .upgradeAll: return ["upgrade"]
        case .uninstall(let package): return named("uninstall", package)
        }
    }
}

public enum BrewList {
    static func isName(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first.isNumber else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "@+._-/".contains($0)) }
    }

    /// `brew list --versions`: a name and its versions per line.
    public static func installed(_ text: String, isCask: Bool) -> [BrewPackage] {
        text.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ").map(String.init)
            guard let name = words.first, isName(name), words.count > 1 else { return nil }
            return BrewPackage(name: name, version: words.dropFirst()
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }.joined(separator: ", "), isCask: isCask)
        }
    }

    /// `brew outdated --json=v2` marks what has a newer version.
    public static func marking(_ packages: [BrewPackage], outdated json: String) -> [BrewPackage] {
        struct Report: Decodable {
            struct Entry: Decodable {
                var name: String
                var current_version: String
            }
            var formulae: [Entry]?
            var casks: [Entry]?
        }
        guard let report = try? JSONDecoder().decode(Report.self, from: Data(json.utf8)) else { return packages }
        let formulae = Dictionary((report.formulae ?? []).map { ($0.name, $0.current_version) }) { first, _ in first }
        let casks = Dictionary((report.casks ?? []).map { ($0.name, $0.current_version) }) { first, _ in first }
        return packages.map { package in
            var marked = package
            marked.newer = (package.isCask ? casks : formulae)[package.name]
            return marked
        }
    }
}
