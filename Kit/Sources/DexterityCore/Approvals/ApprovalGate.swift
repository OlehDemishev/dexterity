import Foundation

/// Which rules may run (ADR-0034): a rule that needs an approval runs only if its fingerprint is approved.
/// The engine keeps one in an `Atomic` and asks it before every run of a rule, from any trigger or transport.
///
/// Approved are: what the store holds, what the user approved this session when the store could not keep
/// it (`session`), and the rules Dexterity itself writes on the first start (`builtIn`). The built-in ones
/// come from the code, never from a file: another program can only "use" them by writing exactly those
/// rules, which are Dexterity's own.
public struct ApprovalGate: Sendable {
    public let approved: Set<RuleFingerprint>

    /// The fingerprints of `RuleFile.defaultRules`, from the code. Names are not part of a fingerprint, so
    /// the language the names were written in does not matter.
    public static let builtIn: Set<RuleFingerprint> = Set(RuleFile.defaultRules.rules.map(\.fingerprint))

    public init(stored: RuleApprovals = .loaded([]), session: Set<RuleFingerprint> = []) {
        var all = Self.builtIn.union(session)
        if case .loaded(let set) = stored { all.formUnion(set) }
        approved = all
    }

    /// Whether this rule may run: it needs no approval, or what it does was approved.
    public func allows(_ rule: Rule) -> Bool {
        guard rule.needsApproval else { return true }
        return approved.contains(rule.fingerprint)
    }

    /// The rules that wait for an approval, in file order.
    public func waiting(in rules: [Rule]) -> [Rule] {
        rules.filter { !allows($0) }
    }
}

/// A rule that waits for an approval, with the fingerprint the Rules window shows and sends back with
/// `approveRules` (`RuleFingerprint.value`). If the rule changes before the user clicks, the fingerprint
/// no longer matches and the changed rule keeps waiting.
public struct WaitingRule: Codable, Hashable, Sendable, Identifiable {
    public var rule: Rule
    public var fingerprint: String
    public var id: UUID { rule.id }

    public init(rule: Rule) {
        self.rule = rule
        fingerprint = rule.fingerprint.value
    }
}
