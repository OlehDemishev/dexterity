import DexterityCore
import Foundation

/// What the Homebrew window reads and does (ADR-0075). The default finds no Homebrew and runs nothing.
public struct BrewAccess: Sendable {
    /// `done` comes on any thread. Nil: no Homebrew here, or it did not answer.
    public var list: @Sendable (@escaping @Sendable ([BrewPackage]?) -> Void) -> Void
    /// `done`: whether it ended well, and the end of what it said.
    public var run: @Sendable (BrewOperation, @escaping @Sendable (Bool, String) -> Void) -> Void

    public init(list: @escaping @Sendable (@escaping @Sendable ([BrewPackage]?) -> Void) -> Void = { $0(nil) },
                run: @escaping @Sendable (BrewOperation, @escaping @Sendable (Bool, String) -> Void) -> Void = { _, done in done(false, "") }) {
        (self.list, self.run) = (list, run)
    }

    public static let live = BrewAccess(list: { done in
        guard let brew = executable() else { return done(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let formulae = read(brew, ["list", "--formula", "--versions"]),
                  let casks = read(brew, ["list", "--cask", "--versions"]) else { return done(nil) }
            let installed = BrewList.installed(formulae, isCask: false) + BrewList.installed(casks, isCask: true)
            done(BrewList.marking(installed, outdated: read(brew, ["outdated", "--json=v2"]) ?? ""))
        }
    }, run: { operation, done in
        guard let brew = executable(), let arguments = operation.arguments else { return done(false, "") }
        CommandOutput.run(brew, arguments, limit: 1800, keepErrors: true, environment: environment()) { run in
            done(run.status == 0, String((run.output + run.errorOutput).suffix(4000)))
        }
    })

    private static func executable() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// An app has launchd's environment: `brew` needs at least a home and a path.
    private static func environment() -> [String: String] {
        let mine = ProcessInfo.processInfo.environment
        var kept = mine.filter { $0.key.hasPrefix("HOMEBREW_") || $0.key.lowercased().hasSuffix("_proxy") }
        kept["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        kept["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        kept["LC_ALL"] = "en_US.UTF-8"
        return kept
    }

    /// Reading never updates Homebrew by itself.
    private static func read(_ brew: String, _ arguments: [String]) -> String? {
        let done = DispatchSemaphore(value: 0)
        let box = Atomic<String?>(nil)
        var quiet = environment()
        quiet["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        CommandOutput.run(brew, arguments, limit: 120, environment: quiet) { run in
            box.set(run.status == 0 ? run.output : nil)
            done.signal()
        }
        done.wait()
        return box.value
    }
}
