import Foundation
import DexterityCore

extension Engine {
    /// What the `dex` command line gets (ADR-0069). A rule is run as a `dexterity://` link would run it. `http` and `mcp`
    /// (ADR-0073) ask the same things; a request of an agent comes here only after the user's yes, so it runs as a link too.
    @MainActor public func answer(_ request: DexRequest, from origin: Transport = .cli) -> DexReply {
        let http = origin == .http
        func reply(_ result: CommandResult, _ done: String) -> DexReply {
            switch result {
            case .failed(let message): return DexReply(ok: false, text: message)
            case .denied(let reason): return DexReply(ok: false, text: reason)
            case .needsConfirmation(let summary): return DexReply(ok: false, text: summary)
            default: return DexReply(ok: true, text: done)
            }
        }
        switch request {
        case .status:
            guard case .status(let status) = execute(.getStatus, from: .cli) else { return DexReply(ok: false, text: "") }
            return DexReply(ok: true, text: status.paused ? "paused" : "running")
        case .list:
            guard case .rules(let rules) = execute(.listRules, from: .cli) else { return DexReply(ok: false, text: "") }
            // Names only, of the rules a link may run; a line break in a name must not look like a second rule.
            let names = rules.filter { $0.allowExternalRun && $0.enabled }
                .map { $0.name.components(separatedBy: .controlCharacters).joined(separator: " ") }
            return DexReply(ok: true, text: names.joined(separator: "\n"))
        case .run(let name):
            return reply(execute(.runRule(name: name), from: http ? .http : .url), "ok")
        case .awake(let duration):
            return reply(execute(.holdAwake(duration: duration), from: http ? .http : .cli), "awake")
        case .sleep:
            return reply(execute(.releaseAwake, from: http ? .http : .cli), "ok")
        }
    }
}
