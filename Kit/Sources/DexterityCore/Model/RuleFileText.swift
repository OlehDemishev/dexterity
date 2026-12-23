import Foundation

/// A rule holding a number no Swift type can hold (`1e999`) has no `RawJSON` to be written back from. Its text in the
/// file is kept instead (#137): the reader hands the file's bytes to the decoder, and the writer puts the text back
/// where the rule belongs.
extension CodingUserInfoKey {
    /// The `Data` being decoded.
    public static let ruleFileSource = CodingUserInfoKey(rawValue: "dexterity.ruleFileSource")!
    /// The `RuleTextPlaceholders` of the encoding under way (`RuleFile.fileData`).
    static let ruleTextPlaceholders = CodingUserInfoKey(rawValue: "dexterity.ruleTextPlaceholders")!
}

/// Stands for each kept text while the file is encoded: a JSON encoder cannot write bytes as they are.
final class RuleTextPlaceholders: @unchecked Sendable {
    private(set) var texts: [(token: String, text: String)] = []

    func add(_ text: String) -> String {
        let token = "dexterity-rule-" + UUID().uuidString
        texts.append((token, text))
        return token
    }
}

/// The text of each element of the top-level `rules` array. Only for a file the JSON decoder has already read, so it
/// finds where values end and checks nothing else.
struct RuleElementTexts {
    private let bytes: [UInt8]
    private var at = 0

    /// nil if it cannot be told for sure: not UTF-8, or `rules` is there twice.
    static func read(_ data: Data) -> [String]? {
        var scanner = RuleElementTexts(bytes: [UInt8](data))
        return scanner.rules()
    }

    private mutating func rules() -> [String]? {
        // UTF-16 and UTF-32 have zero bytes, UTF-8 JSON has none.
        guard !bytes.contains(0) else { return nil }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { at = 3 }
        guard next() == UInt8(ascii: "{") else { return nil }
        at += 1
        var found: [String]?
        while let byte = next(), byte != UInt8(ascii: "}") {
            let start = at
            skipValue()
            let quoted = Data(bytes[start..<at])
            guard let key = try? JSONDecoder().decode(String.self, from: quoted), next() == UInt8(ascii: ":") else { return nil }
            at += 1
            guard key == "rules" else {
                _ = next()
                skipValue()
                continue
            }
            guard found == nil, next() == UInt8(ascii: "[") else { return nil }
            at += 1
            var elements: [String] = []
            while let byte = next(), byte != UInt8(ascii: "]") {
                let start = at
                skipValue()
                guard at > start, let text = String(bytes: bytes[start..<at], encoding: .utf8) else { return nil }
                elements.append(text)
            }
            at += 1
            found = elements
        }
        return found
    }

    /// Skips spaces and commas; the byte then at hand.
    private mutating func next() -> UInt8? {
        while at < bytes.count, [0x20, 0x09, 0x0A, 0x0D, UInt8(ascii: ",")].contains(bytes[at]) { at += 1 }
        return at < bytes.count ? bytes[at] : nil
    }

    /// From the first byte of a value to the byte after it.
    private mutating func skipValue() {
        var depth = 0
        while at < bytes.count {
            switch bytes[at] {
            case UInt8(ascii: "\""):
                at += 1
                while at < bytes.count, bytes[at] != UInt8(ascii: "\"") { at += bytes[at] == UInt8(ascii: "\\") ? 2 : 1 }
                at += 1
                if depth == 0 { return }
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                at += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if depth == 0 { return }
                depth -= 1
                at += 1
                if depth == 0 { return }
            case 0x20, 0x09, 0x0A, 0x0D, UInt8(ascii: ","), UInt8(ascii: ":"):
                if depth == 0 { return }
                at += 1
            default:
                at += 1
            }
        }
    }
}
