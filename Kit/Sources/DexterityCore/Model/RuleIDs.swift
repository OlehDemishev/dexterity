import CryptoKit
import Foundation

extension Rule {
    /// The rules with every id once (ADR-0034, #38). A file written by hand or by another program can give
    /// two rules the same id; the editor, the waiting list, Approve and Delete all tell rules apart by id, so
    /// the second and later ones get a new id. It is derived from the old id and how many came before, so it
    /// stays the same on every read of an unchanged file, and it is written to the file on the next save.
    public static func withUniqueIDs(_ rules: [Rule]) -> [Rule] {
        var seen = Set<UUID>()
        var repeats: [UUID: Int] = [:]
        let all = Set(rules.map(\.id))
        return rules.map { rule in
            guard seen.contains(rule.id) else {
                seen.insert(rule.id)
                return rule
            }
            var copy = rule
            var n = repeats[rule.id, default: 0]
            repeat {
                n += 1
                copy.id = derivedID(from: rule.id, repeat: n)
            } while seen.contains(copy.id) || all.contains(copy.id)
            repeats[rule.id] = n
            seen.insert(copy.id)
            return copy
        }
    }

    private static func derivedID(from id: UUID, repeat n: Int) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("dexterity-rule-id:\(id.uuidString):\(n)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40 // version 4 layout
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
