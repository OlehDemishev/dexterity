import DexterityCore
import Foundation
import Security

/// Where approved rule fingerprints are kept (ADR-0034). `KeychainRuleApprovalStore` is the real one;
/// `InMemoryRuleApprovalStore` is the default outside `EngineDependencies.live`, so a test never touches
/// the real keychain. The engine reads it on main, at start and on every reload (ADR-0006). It writes a few approvals
/// there too and many through `ApprovalWriter`'s queue (#109), so every implementation must be safe to call from both at
/// once: the in-memory one locks, the keychain one keeps nothing that changes and the keychain calls are thread-safe.
protocol RuleApprovalStoring: AnyObject {
    /// All approvals, or why they cannot be read. Never throws: unreadable approves nothing.
    func load() -> RuleApprovals
    /// Approving twice is not an error.
    func approve(_ fingerprint: RuleFingerprint) throws
    /// Revoking what was never approved is not an error.
    func revoke(_ fingerprint: RuleFingerprint) throws
}

public struct RuleApprovalStoreError: Error, Equatable, CustomStringConvertible {
    public let description: String
}

/// Approvals in memory. `unreadableReason` set: behaves like a keychain that cannot be read.
/// Every access, the reason included, goes through one lock, so tests may flip it from any thread.
final class InMemoryRuleApprovalStore: RuleApprovalStoring {
    private let lock = NSLock()
    private var approved: Set<RuleFingerprint>
    private var _unreadableReason: String?

    var unreadableReason: String? {
        get { lock.lock(); defer { lock.unlock() }; return _unreadableReason }
        set { lock.lock(); defer { lock.unlock() }; _unreadableReason = newValue }
    }

    /// Set: reading works, but approving and revoking throw this, like a keychain that refuses to write.
    private var _writeFailure: String?
    var writeFailure: String? {
        get { lock.lock(); defer { lock.unlock() }; return _writeFailure }
        set { lock.lock(); defer { lock.unlock() }; _writeFailure = newValue }
    }

    /// What is stored now, for tests.
    var stored: Set<RuleFingerprint> {
        lock.lock(); defer { lock.unlock() }
        return approved
    }

    init(approved: Set<RuleFingerprint> = [], unreadableReason: String? = nil) {
        self.approved = approved
        _unreadableReason = unreadableReason
    }

    func load() -> RuleApprovals {
        lock.lock(); defer { lock.unlock() }
        if let reason = _unreadableReason { return .unreadable(reason: reason) }
        return .loaded(approved)
    }

    func approve(_ fingerprint: RuleFingerprint) throws {
        lock.lock(); defer { lock.unlock() }
        if let reason = _unreadableReason { throw RuleApprovalStoreError(description: reason) }
        if let failure = _writeFailure { throw RuleApprovalStoreError(description: failure) }
        approved.insert(fingerprint)
    }

    func revoke(_ fingerprint: RuleFingerprint) throws {
        lock.lock(); defer { lock.unlock() }
        if let reason = _unreadableReason { throw RuleApprovalStoreError(description: reason) }
        if let failure = _writeFailure { throw RuleApprovalStoreError(description: failure) }
        approved.remove(fingerprint)
    }
}

/// The three keychain calls the store makes. `.system` calls the real ones; tests pass fakes, so they
/// check every status and every query without touching the real keychain.
@_spi(KeychainProbe)
public struct KeychainCalls {
    var copyMatching: (_ query: [String: Any], _ result: inout CFTypeRef?) -> OSStatus
    var add: (_ query: [String: Any]) -> OSStatus
    var delete: (_ query: [String: Any]) -> OSStatus

    public static let system = KeychainCalls(
        copyMatching: { query, result in SecItemCopyMatching(query as CFDictionary, &result) },
        add: { query in SecItemAdd(query as CFDictionary, nil) },
        delete: { query in SecItemDelete(query as CFDictionary) }
    )
}

/// Approvals in the data protection keychain, in the team's access group (ADR-0034): one generic password
/// per approved fingerprint (account = the fingerprint), so two approvals never overwrite each other.
/// A program signed by anyone else gets errSecMissingEntitlement on reading, writing and deleting.
///
/// Every query names the access group and the data protection keychain, so an item another program
/// left in its own group or in the file-based login keychain is never read as an approval. Items are
/// `ThisDeviceOnly`: approvals do not move to another Mac (they are asked again there).
///
/// `@_spi(KeychainProbe)`: only the ADR-0034 proof build of the app (`DEXTERITY_KEYCHAIN_PROBE`) uses it
/// directly; the UI never does (ADR-0003).
@_spi(KeychainProbe)
public final class KeychainRuleApprovalStore: RuleApprovalStoring {
    public static let service = "app.dexterity.rule-approvals"
    /// The group in `App/Resources/Dexterity.entitlements`, without the team prefix.
    static let groupSuffix = ".app.dexterity"

    let service: String
    /// nil: this build has no keychain group (unsigned, or signed by another team): nothing can be read.
    public let accessGroup: String?
    private let calls: KeychainCalls

    public convenience init(service: String = KeychainRuleApprovalStore.service,
                            accessGroup: String? = KeychainRuleApprovalStore.entitledAccessGroup()) {
        self.init(service: service, accessGroup: accessGroup, calls: .system)
    }

    init(service: String, accessGroup: String?, calls: KeychainCalls) {
        self.service = service
        self.accessGroup = accessGroup
        self.calls = calls
    }

    /// Our keychain group from this process's own signature, e.g. "TEAMID.app.dexterity".
    public static func entitledAccessGroup() -> String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil)
        else { return nil }
        return accessGroup(in: value as? [String] ?? [])
    }

    /// The first group that is a team prefix followed by ".app.dexterity" (not the suffix alone).
    static func accessGroup(in groups: [String]) -> String? {
        groups.first { $0.count > groupSuffix.count && $0.hasSuffix(groupSuffix) }
    }

    static let noGroupReason = "This build has no keychain group for rule approvals (not signed by the Dexterity team)."
    static let unexpectedResultReason = "The keychain answered with something that is not a list of items."

    public func load() -> RuleApprovals {
        guard var query = baseQuery() else { return .unreadable(reason: Self.noGroupReason) }
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = calls.copyMatching(query, &result)
        switch status {
        case errSecSuccess:
            // Anything but a list of attribute dictionaries is a store we cannot read, never an empty one.
            guard let items = result as? [[String: Any]] else {
                return .unreadable(reason: Self.unexpectedResultReason)
            }
            // An item whose account is not a fingerprint of this version is not an approval: ignored.
            let accounts = items.compactMap { $0[kSecAttrAccount as String] as? String }
            return .loaded(Set(accounts.compactMap(RuleFingerprint.init(storedValue:))))
        case errSecItemNotFound:
            return .loaded([])
        default:
            return .unreadable(reason: Self.message(status))
        }
    }

    public func approve(_ fingerprint: RuleFingerprint) throws {
        guard var query = baseQuery(account: fingerprint.value) else {
            throw RuleApprovalStoreError(description: Self.noGroupReason)
        }
        query[kSecValueData as String] = Data(ISO8601DateFormatter().string(from: Date()).utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = calls.add(query)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw RuleApprovalStoreError(description: Self.message(status))
        }
    }

    public func revoke(_ fingerprint: RuleFingerprint) throws {
        guard let query = baseQuery(account: fingerprint.value) else {
            throw RuleApprovalStoreError(description: Self.noGroupReason)
        }
        let status = calls.delete(query)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw RuleApprovalStoreError(description: Self.message(status))
        }
    }

    /// nil without an access group. Internal so that tests can check it without calling the keychain.
    func baseQuery(account: String? = nil) -> [String: Any]? {
        guard let accessGroup else { return nil }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccessGroup as String: accessGroup,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    static func message(_ status: OSStatus) -> String {
        let text = (SecCopyErrorMessageString(status, nil) as String?) ?? "unknown error"
        return "Keychain error \(status): \(text)"
    }
}
