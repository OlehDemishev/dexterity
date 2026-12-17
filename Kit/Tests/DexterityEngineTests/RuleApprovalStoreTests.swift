import XCTest
import DexterityCore
@testable @_spi(KeychainProbe) import DexterityEngine

/// The approval store (ADR-0034, #38). No test here reads or writes the real keychain: the keychain store
/// runs on `FakeKeychain` (the `KeychainCalls` seam), or without an access group (then it never calls one).
final class RuleApprovalStoreTests: XCTestCase {
    private let a = RuleFingerprint(storedValue: "v1:" + String(repeating: "a", count: 64))!
    private let b = RuleFingerprint(storedValue: "v1:" + String(repeating: "b", count: 64))!
    private let group = "TEAMID1234.app.dexterity"

    /// Records every query and answers with the given status and result.
    private final class FakeKeychain {
        var queries: [(call: String, query: [String: Any])] = []
        var status: OSStatus = errSecSuccess
        var result: CFTypeRef?

        var calls: KeychainCalls {
            KeychainCalls(
                copyMatching: { query, result in
                    self.queries.append(("copyMatching", query))
                    result = self.result
                    return self.status
                },
                add: { query in self.queries.append(("add", query)); return self.status },
                delete: { query in self.queries.append(("delete", query)); return self.status }
            )
        }
    }

    private func store(_ fake: FakeKeychain, group: String? = "TEAMID1234.app.dexterity") -> KeychainRuleApprovalStore {
        KeychainRuleApprovalStore(service: KeychainRuleApprovalStore.service, accessGroup: group, calls: fake.calls)
    }

    private func items(_ accounts: [String]) -> CFTypeRef {
        accounts.map { [kSecAttrAccount as String: $0, kSecAttrService as String: "app.dexterity.rule-approvals"] } as CFArray
    }

    // MARK: Dependencies

    func testDefaultDependenciesNeverUseTheKeychain() {
        let dependencies = EngineDependencies(
            makeModules: { [] }, makeActionHandlers: { _ in [] },
            isAccessibilityTrusted: { false }, requestAccessibility: {}, loginItem: FakeLoginItem()
        )
        XCTAssertTrue(dependencies.ruleApprovals is InMemoryRuleApprovalStore)
        XCTAssertTrue(EngineDependencies.live.ruleApprovals is KeychainRuleApprovalStore)
    }

    // MARK: In memory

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

    /// The reason is behind the same lock as the approvals (ADR-0006): flipping it while others load is safe.
    func testInMemoryReasonCanBeFlippedFromAnyThread() {
        let store = InMemoryRuleApprovalStore(approved: [a])
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            if i % 2 == 0 {
                store.unreadableReason = i % 4 == 0 ? "locked" : nil
            } else {
                let loaded = store.load()
                XCTAssertTrue(loaded == .loaded([a]) || loaded == .unreadable(reason: "locked"))
            }
        }
    }

    // MARK: Keychain store: group

    func testGroupSelection() {
        typealias S = KeychainRuleApprovalStore
        XCTAssertEqual(S.accessGroup(in: ["TEAMID1234.app.dexterity"]), "TEAMID1234.app.dexterity")
        XCTAssertEqual(S.accessGroup(in: ["TEAMID1234.other", "TEAMID1234.app.dexterity"]), "TEAMID1234.app.dexterity")
        XCTAssertNil(S.accessGroup(in: []))
        XCTAssertNil(S.accessGroup(in: [".app.dexterity"]), "a group without a team prefix")
        XCTAssertNil(S.accessGroup(in: ["TEAMID1234.app.dexterity.other", "TEAMID1234.*"]))
        XCTAssertNil(S.accessGroup(in: ["app.dexterity"]))
    }

    /// Unsigned builds (CI) and builds without the team have no group: unreadable, never empty, no keychain call.
    func testWithoutGroupNothingIsCalled() {
        let fake = FakeKeychain()
        let store = store(fake, group: nil)
        XCTAssertNil(store.baseQuery())
        XCTAssertEqual(store.load(), .unreadable(reason: KeychainRuleApprovalStore.noGroupReason))
        XCTAssertThrowsError(try store.approve(a))
        XCTAssertThrowsError(try store.revoke(a))
        XCTAssertTrue(fake.queries.isEmpty)
        // The public initializer without a group behaves the same and never reaches a keychain.
        XCTAssertEqual(KeychainRuleApprovalStore(accessGroup: nil).load(), .unreadable(reason: KeychainRuleApprovalStore.noGroupReason))
    }

    // MARK: Keychain store: queries

    /// Every query names our group, our service and the data protection keychain: an item another program
    /// left in its own group, or in the file-based login keychain, is never read as an approval.
    private func assertConfined(_ query: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String, file: file, line: line)
        XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, group, file: file, line: line)
        XCTAssertEqual(query[kSecUseDataProtectionKeychain as String] as? Bool, true, file: file, line: line)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "app.dexterity.rule-approvals", file: file, line: line)
    }

    func testLoadQuery() {
        let fake = FakeKeychain()
        fake.status = errSecItemNotFound
        _ = store(fake).load()
        XCTAssertEqual(fake.queries.map(\.call), ["copyMatching"])
        let query = fake.queries[0].query
        assertConfined(query)
        XCTAssertEqual(query[kSecMatchLimit as String] as? String, kSecMatchLimitAll as String)
        XCTAssertEqual(query[kSecReturnAttributes as String] as? Bool, true)
        XCTAssertNil(query[kSecReturnData as String], "approvals are read from the account names only")
        XCTAssertNil(query[kSecAttrAccount as String])
    }

    func testApproveQuery() throws {
        let fake = FakeKeychain()
        try store(fake).approve(a)
        XCTAssertEqual(fake.queries.map(\.call), ["add"])
        let query = fake.queries[0].query
        assertConfined(query)
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, a.value)
        XCTAssertEqual(query[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotNil(query[kSecValueData as String] as? Data)
        XCTAssertNil(query[kSecAttrSynchronizable as String], "never synchronized to other devices")
    }

    func testRevokeQuery() throws {
        let fake = FakeKeychain()
        try store(fake).revoke(b)
        XCTAssertEqual(fake.queries.map(\.call), ["delete"])
        let query = fake.queries[0].query
        assertConfined(query)
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, b.value)
        XCTAssertNil(query[kSecMatchLimit as String], "deletes only the one item")
    }

    // MARK: Keychain store: every status

    func testLoadStatuses() {
        let fake = FakeKeychain()
        let store = store(fake)

        fake.status = errSecSuccess
        fake.result = items([a.value, b.value, a.value])
        XCTAssertEqual(store.load(), .loaded([a, b]))

        fake.result = items([a.value, "v1:not-a-fingerprint", "", "v2:" + String(repeating: "c", count: 64)])
        XCTAssertEqual(store.load(), .loaded([a]), "accounts that are not fingerprints are ignored")

        fake.result = items([])
        XCTAssertEqual(store.load(), .loaded([]))

        fake.status = errSecItemNotFound
        fake.result = nil
        XCTAssertEqual(store.load(), .loaded([]), "no item at all is an empty, readable store")

        for status in [errSecMissingEntitlement, errSecInteractionNotAllowed, errSecAuthFailed, errSecNotAvailable, errSecParam] {
            fake.status = status
            fake.result = items([a.value])
            let loaded = store.load()
            XCTAssertFalse(loaded.isReadable, "status \(status)")
            XCTAssertFalse(loaded.contains(a), "status \(status)")
            XCTAssertEqual(loaded, .unreadable(reason: KeychainRuleApprovalStore.message(status)))
        }
    }

    /// Success with anything but a list of attribute dictionaries is unreadable, not empty.
    func testUnexpectedResultIsUnreadable() {
        let fake = FakeKeychain()
        let store = store(fake)
        fake.status = errSecSuccess
        let odd: [CFTypeRef?] = [nil, Data("x".utf8) as CFData, "v1:abc" as CFString,
                                 [kSecAttrAccount as String: a.value] as CFDictionary, [a.value] as CFArray]
        for result in odd {
            fake.result = result
            XCTAssertEqual(store.load(), .unreadable(reason: KeychainRuleApprovalStore.unexpectedResultReason),
                           "\(String(describing: result))")
        }
    }

    func testApproveStatuses() {
        let fake = FakeKeychain()
        let store = store(fake)
        for ok in [errSecSuccess, errSecDuplicateItem] {
            fake.status = ok
            XCTAssertNoThrow(try store.approve(a), "status \(ok)")
        }
        for bad in [errSecMissingEntitlement, errSecInteractionNotAllowed, errSecItemNotFound, errSecParam] {
            fake.status = bad
            XCTAssertThrowsError(try store.approve(a), "status \(bad)") { error in
                XCTAssertEqual(error as? RuleApprovalStoreError, RuleApprovalStoreError(description: KeychainRuleApprovalStore.message(bad)))
            }
        }
    }

    func testRevokeStatuses() {
        let fake = FakeKeychain()
        let store = store(fake)
        for ok in [errSecSuccess, errSecItemNotFound] {
            fake.status = ok
            XCTAssertNoThrow(try store.revoke(a), "status \(ok)")
        }
        for bad in [errSecMissingEntitlement, errSecInteractionNotAllowed, errSecDuplicateItem, errSecParam] {
            fake.status = bad
            XCTAssertThrowsError(try store.revoke(a), "status \(bad)")
        }
    }

    func testErrorMessagesCarryTheStatus() {
        XCTAssertTrue(KeychainRuleApprovalStore.message(errSecMissingEntitlement).contains("-34018"))
    }
}
