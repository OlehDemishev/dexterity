import XCTest
import DexterityCore
@testable @_spi(KeychainProbe) import DexterityEngine

/// The approval store (ADR-0034, #38). No test here reads or writes the real keychain: the keychain store
/// is only checked without an access group (it then never calls the keychain) and by the queries it builds.
final class RuleApprovalStoreTests: XCTestCase {
    private let a = RuleFingerprint(storedValue: "v1:" + String(repeating: "a", count: 64))!
    private let b = RuleFingerprint(storedValue: "v1:" + String(repeating: "b", count: 64))!

    func testDefaultDependenciesNeverUseTheKeychain() {
        let dependencies = EngineDependencies(
            makeModules: { [] }, makeActionHandlers: { _ in [] },
            isAccessibilityTrusted: { false }, requestAccessibility: {}, loginItem: FakeLoginItem()
        )
        XCTAssertTrue(dependencies.ruleApprovals is InMemoryRuleApprovalStore)
        XCTAssertTrue(EngineDependencies.live.ruleApprovals is KeychainRuleApprovalStore)
    }

    func testInMemoryStore() throws {
        let store = InMemoryRuleApprovalStore()
        XCTAssertEqual(store.load(), .loaded([]))
        try store.approve(a)
        try store.approve(a)
        try store.approve(b)
        XCTAssertEqual(store.load(), .loaded([a, b]))
        try store.revoke(a)
        try store.revoke(a)
        XCTAssertEqual(store.load(), .loaded([b]))
    }

    func testUnreadableInMemoryStoreApprovesNothing() {
        let store = InMemoryRuleApprovalStore(approved: [a], unreadableReason: "locked")
        XCTAssertEqual(store.load(), .unreadable(reason: "locked"))
        XCTAssertFalse(store.load().contains(a))
        XCTAssertThrowsError(try store.approve(b))
        XCTAssertThrowsError(try store.revoke(a))
        store.unreadableReason = nil
        XCTAssertEqual(store.load(), .loaded([a]))
    }

    /// Unsigned builds (CI) and builds of another team have no group: unreadable, never empty, no crash.
    func testKeychainStoreWithoutGroupIsUnreadable() {
        let store = KeychainRuleApprovalStore(accessGroup: nil)
        XCTAssertNil(store.baseQuery())
        XCTAssertEqual(store.load(), .unreadable(reason: KeychainRuleApprovalStore.noGroupReason))
        XCTAssertThrowsError(try store.approve(a))
        XCTAssertThrowsError(try store.revoke(a))
    }

    /// Every query names our group and the data protection keychain: an item another program left in its
    /// own group, or in the file-based login keychain, is never read as an approval.
    func testQueriesAreConfinedToTheTeamGroup() throws {
        let store = KeychainRuleApprovalStore(accessGroup: "TEAMID.app.dexterity")
        let query = try XCTUnwrap(store.baseQuery(account: a.value))
        XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, "TEAMID.app.dexterity")
        XCTAssertEqual(query[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "app.dexterity.rule-approvals")
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, a.value)
        XCTAssertEqual(KeychainRuleApprovalStore.groupSuffix, ".app.dexterity")
    }

    func testErrorMessagesCarryTheStatus() {
        XCTAssertTrue(KeychainRuleApprovalStore.message(errSecMissingEntitlement).contains("-34018"))
    }
}
