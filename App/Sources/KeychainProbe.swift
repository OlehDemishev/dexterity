#if DEXTERITY_KEYCHAIN_PROBE
// Proof for ADR-0034 / #38: can this build write, read and delete an item in the data protection keychain,
// in the team's access group? Compiled ONLY when DEXTERITY_KEYCHAIN_PROBE is set on the xcodebuild command
// line (see "Keychain probe" in CLAUDE.md); no release ever sets it. It runs before the app model exists, so it
// starts no engine, installs no event tap and never touches the config folder, then exits.
//
//   Dexterity.app/Contents/MacOS/Dexterity --keychain-probe <write|read|delete|roundtrip> <account> [value] [--group G]
//   Dexterity.app/Contents/MacOS/Dexterity --keychain-probe store <any>   KeychainRuleApprovalStore, probe service
//
// Items: generic passwords of service "app.dexterity.keychain-probe" only. Nothing else is read or listed.
import DexterityCore
@_spi(KeychainProbe) import DexterityEngine
import Foundation
import Security

enum KeychainProbe {
    static let service = "app.dexterity.keychain-probe"

    /// Runs the probe and exits if the arguments ask for it; otherwise returns at once.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard let index = arguments.firstIndex(of: "--keychain-probe") else { return }
        var rest = Array(arguments[(index + 1)...])
        var group = entitledGroup()
        var explicitGroup: String?
        if let g = rest.firstIndex(of: "--group"), g + 1 < rest.count {
            group = rest[g + 1]
            explicitGroup = group
            rest.removeSubrange(g...(g + 1))
        }
        guard rest.count >= 2 else {
            print("usage: --keychain-probe write|read|delete|roundtrip <account> [value] [--group G]")
            exit(2)
        }
        let op = rest[0], account = rest[1], value = rest.count > 2 ? rest[2] : "probe-value"
        print("probe group=\(group ?? "<none>") entitled=\(entitledGroup() ?? "<none>") account=\(account)")
        var failed = false
        func report(_ name: String, _ status: OSStatus, _ extra: String = "") {
            let message = (SecCopyErrorMessageString(status, nil) as String?) ?? "?"
            print("\(name) status=\(status) (\(message))\(extra)")
            if status != errSecSuccess { failed = true }
        }
        switch op {
        case "write": report("write", write(account, value, group))
        case "read":
            let (status, got) = read(account, group)
            report("read", status, got.map { " value=\($0)" } ?? "")
        case "delete": report("delete", delete(account, group))
        case "roundtrip":
            report("write", write(account, value, group))
            let (status, got) = read(account, group)
            report("read", status, got.map { " value=\($0)" } ?? "")
            if status == errSecSuccess, got != value { print("read value mismatch"); failed = true }
            report("delete", delete(account, group))
            let (after, _) = read(account, group)
            report("read-after-delete", after == errSecItemNotFound ? errSecSuccess : after,
                   after == errSecItemNotFound ? " (item gone)" : " (item still there)")
        case "store": failed = !storeRoundtrip(explicitGroup)
        default:
            print("unknown operation \(op)")
            exit(2)
        }
        exit(failed ? 1 : 0)
    }

    /// The engine's real approval store, on the probe service: approve, load, approve again, revoke, load.
    /// Without --group the store finds its group itself (`entitledAccessGroup`), as the app will.
    static func storeRoundtrip(_ explicitGroup: String?) -> Bool {
        let store = explicitGroup.map { KeychainRuleApprovalStore(service: service, accessGroup: $0) }
            ?? KeychainRuleApprovalStore(service: service)
        print("store group=\(store.accessGroup ?? "<none>")")
        let fingerprint = RuleFingerprint(storedValue: "v1:" + String(repeating: "0", count: 63) + "1")!
        var ok = true
        func step(_ name: String, _ body: () throws -> Void) {
            do { try body(); print("store \(name) ok") } catch { print("store \(name) failed: \(error)"); ok = false }
        }
        print("store load before: \(store.load())")
        step("approve") { try store.approve(fingerprint) }
        step("approve again") { try store.approve(fingerprint) }
        let loaded = store.load()
        print("store load after approve: contains=\(loaded.contains(fingerprint)) readable=\(loaded.isReadable)")
        if !loaded.contains(fingerprint) { ok = false }
        step("revoke") { try store.revoke(fingerprint) }
        step("revoke again") { try store.revoke(fingerprint) }
        let after = store.load()
        print("store load after revoke: contains=\(after.contains(fingerprint)) \(after)")
        if after.contains(fingerprint) || !after.isReadable { ok = false }
        return ok
    }

    /// The first keychain access group this process is entitled to, from its own signature.
    static func entitledGroup() -> String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil)
        else { return nil }
        return (value as? [String])?.first
    }

    private static func base(_ account: String, _ group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    static func write(_ account: String, _ value: String, _ group: String?) -> OSStatus {
        var query = base(account, group)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(query as CFDictionary, nil)
    }

    static func read(_ account: String, _ group: String?) -> (OSStatus, String?) {
        var query = base(account, group)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, (result as? Data).flatMap { String(data: $0, encoding: .utf8) })
    }

    static func delete(_ account: String, _ group: String?) -> OSStatus {
        SecItemDelete(base(account, group) as CFDictionary)
    }
}
#endif
