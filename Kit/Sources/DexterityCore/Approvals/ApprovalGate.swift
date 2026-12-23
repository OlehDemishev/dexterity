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

    /// Whether this rule may run: it needs no approval, or what it does was approved. Hashes the rule.
    public func allows(_ rule: Rule) -> Bool {
        guard rule.needsApproval else { return true }
        return approved.contains(rule.fingerprint)
    }

    /// The same with the fingerprint worked out before (`RuleIndex.fingerprint(of:)`), so the input thread
    /// only looks it up. No fingerprint for a rule that needs one: it does not run.
    public func allows(_ rule: Rule, fingerprint: RuleFingerprint?) -> Bool {
        guard rule.needsApproval else { return true }
        guard let fingerprint else { return false }
        return approved.contains(fingerprint)
    }

    /// A snippet types into whatever app is in front: it runs only once what it does was approved (ADR-0054 point 8).
    public func allows(_ snippet: Snippet) -> Bool { approved.contains(snippet.fingerprint) }

    /// The same with the fingerprint worked out before (`SnippetFingerprints`).
    public func allows(_ fingerprint: RuleFingerprint) -> Bool { approved.contains(fingerprint) }

    /// The snippets that wait for an approval, in file order.
    public func waiting(in snippets: [Snippet]) -> [Snippet] {
        snippets.filter { !allows($0) }
    }

    /// The rules that wait for an approval, in file order.
    public func waiting(in rules: [Rule]) -> [Rule] {
        rules.filter { !allows($0) }
    }

    /// The waiting rules as the Rules window lists them, each with its place in the file.
    public func waitingEntries(in rules: [Rule]) -> [WaitingRule] {
        rules.enumerated().compactMap { position, rule in
            allows(rule) ? nil : WaitingRule(rule: rule, position: position)
        }
    }
}

/// The fingerprints of the loaded snippets, computed once per snippet and again only when it changed: hashing 5,000 of
/// them at every publish would stall the main thread.
public struct SnippetFingerprints {
    private var known: [String: (snippet: Snippet, fingerprint: RuleFingerprint)] = [:]
    /// Tests: how many were worked out.
    public private(set) var computed = 0

    public init() {}

    public mutating func of(_ snippet: Snippet) -> RuleFingerprint {
        if let entry = known[snippet.id], entry.snippet == snippet { return entry.fingerprint }
        computed += 1
        let fingerprint = snippet.fingerprint
        known[snippet.id] = (snippet, fingerprint)
        return fingerprint
    }

    /// Forgets what is not in the file any more: no text stays in memory for a deleted snippet.
    public mutating func keep(only snippets: [Snippet]) {
        let ids = Set(snippets.map(\.id))
        known = known.filter { ids.contains($0.key) }
    }
}

/// A rule that waits for an approval, with the fingerprint the Rules window shows and sends back with
/// `approveRules` (`RuleFingerprint.value`). If the rule changes before the user clicks, the fingerprint
/// no longer matches and the changed rule keeps waiting.
///
/// Its identity in a list is its place in the file and its fingerprint, never the rule's id alone: a
/// list keyed by an id two entries share would show one of them twice and hide the other.
public struct WaitingRule: Codable, Hashable, Sendable, Identifiable {
    public var rule: Rule
    public var fingerprint: String
    /// Index among the readable rules of the file.
    public var position: Int
    public var id: String { "\(position)/\(fingerprint)" }

    public init(rule: Rule, position: Int) {
        self.rule = rule
        fingerprint = rule.fingerprint.value
        self.position = position
    }
}
