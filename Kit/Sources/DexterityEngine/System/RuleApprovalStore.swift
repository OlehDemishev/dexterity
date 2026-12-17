import DexterityCore
import Foundation
import Security

/// Where approved rule fingerprints are kept (ADR-0034). `KeychainRuleApprovalStore` is the real one;
/// `InMemoryRuleApprovalStore` is the default outside `EngineDependencies.live`, so a test never touches
/// the real keychain. Not used by the engine yet (#38, step 2).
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
final class InMemoryRuleApprovalStore: RuleApprovalStoring {
    private let lock = NSLock()
    private var approved: Set<RuleFingerprint>
    var unreadableReason: String?

    init(approved: Set<RuleFingerprint> = [], unreadableReason: String? = nil) {
        self.approved = approved
        self.unreadableReason = unreadableReason
    }

    func load() -> RuleApprovals {
        lock.lock(); defer { lock.unlock() }
        if let unreadableReason { return .unreadable(reason: unreadableReason) }
        return .loaded(approved)
    }

    func approve(_ fingerprint: RuleFingerprint) throws {
        lock.lock(); defer { lock.unlock() }
        if let unreadableReason { throw RuleApprovalStoreError(description: unreadableReason) }
        approved.insert(fingerprint)
    }

    func revoke(_ fingerprint: RuleFingerprint) throws {
        lock.lock(); defer { lock.unlock() }
        if let unreadableReason { throw RuleApprovalStoreError(description: unreadableReason) }
        approved.remove(fingerprint)
    }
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

    public init(service: String = KeychainRuleApprovalStore.service,
         accessGroup: String? = KeychainRuleApprovalStore.entitledAccessGroup()) {
        self.service = service
        self.accessGroup = accessGroup
    }

    /// Our keychain group from this process's own signature, e.g. "TEAMID.app.dexterity".
    public static func entitledAccessGroup() -> String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil),
              let groups = value as? [String]
        else { return nil }
        return groups.first { $0.hasSuffix(groupSuffix) }
    }

    static let noGroupReason = "This build has no keychain group for rule approvals (not signed by the Dexterity team)."

    public func load() -> RuleApprovals {
        guard var query = baseQuery() else { return .unreadable(reason: Self.noGroupReason) }
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            let items = result as? [[String: Any]] ?? []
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
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw RuleApprovalStoreError(description: Self.message(status))
        }
    }

    public func revoke(_ fingerprint: RuleFingerprint) throws {
        guard let query = baseQuery(account: fingerprint.value) else {
            throw RuleApprovalStoreError(description: Self.noGroupReason)
        }
        let status = SecItemDelete(query as CFDictionary)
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
