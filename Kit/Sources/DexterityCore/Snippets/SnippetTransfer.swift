import Foundation

/// Import and export of snippets (ADR-0054 point 10), pure: the window reads and writes the files.
public enum SnippetTransfer {
    /// What a column of a CSV file holds.
    public enum Column: String, CaseIterable, Sendable { case name, abbreviation, text, ignored }

    public enum ImportError: Error, Hashable, Sendable {
        case tooLarge
        /// Not UTF-8, nor UTF-16 with a byte order mark.
        case encoding
        case tooManySnippets
        /// A quoted field that never ends, or text after a closing quote.
        case malformedCSV
        case notASnippetFile
        case noTextColumn
        case tooManyColumns

        public var message: String {
            switch self {
            case .tooLarge:
                return Loc.format("The file is larger than %lld MB, the most that can be imported.", SnippetLimits.maxImportBytes / (1024 * 1024), comment: "Error when importing snippets. %lld is a number of megabytes (5).")
            case .encoding:
                return Loc.string("The file is not text in UTF-8. Save it as UTF-8 and import it again.", comment: "Error when importing snippets from a CSV or JSON file. UTF-8 is a text encoding; do not translate it.")
            case .tooManySnippets:
                return Loc.format("The file holds more than %lld snippets, the most that can be imported.", SnippetLimits.maxSnippets, comment: "Error when importing snippets. %lld is a number (5000).")
            case .malformedCSV:
                return Loc.string("The file is not a correct CSV file: a quotation mark does not end its field.", comment: "Error when importing snippets from a CSV file.")
            case .notASnippetFile:
                return Loc.string("The file is not a snippets file exported by Dexterity.", comment: "Error when importing snippets from a JSON file.")
            case .tooManyColumns:
                return Loc.format("The file has more than %lld columns, the most that can be imported.", SnippetLimits.maxImportColumns, comment: "Error when importing snippets from a CSV file. %lld is a number (20).")
            case .noTextColumn:
                return Loc.string("Choose which column holds the text.", comment: "Error when importing snippets from a CSV file and no column was chosen as the text of the snippets.")
            }
        }
    }

    /// The rows that could be read, and how many could not (no text, a bad abbreviation, a text too long).
    public struct Parsed: Hashable, Sendable {
        public var snippets: [Snippet]
        public var rejected: Int
    }

    static func decodeText(_ data: Data) throws -> String {
        guard data.count <= SnippetLimits.maxImportBytes else { throw ImportError.tooLarge }
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        else if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            // A UTF-32 file begins the same way and reads as UTF-16 full of NULs.
            guard let text = String(data: data, encoding: .utf16), !text.unicodeScalars.contains("\0") else { throw ImportError.encoding }
            return text
        }
        guard let text = String(data: bytes, encoding: .utf8), !text.unicodeScalars.contains("\0") else { throw ImportError.encoding }
        return text
    }

    /// The rows of a CSV text (RFC 4180): quoted fields may hold the delimiter, quotes (doubled) and line breaks. The
    /// delimiter is the one of comma, semicolon and tab that the first line holds most often outside quotes.
    public static func csvRows(_ data: Data) throws -> [[String]] {
        let text = try decodeText(data)
        let scalars = Array(text.unicodeScalars)
        var counts: [Unicode.Scalar: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        var fieldStarts = true
        var place = 0
        while place < scalars.count {
            let scalar = scalars[place]
            // As below: a quotation mark opens a field only at its start; inside one a doubled one is text.
            if scalar == "\"", quoted, place + 1 < scalars.count, scalars[place + 1] == "\"" {
                place += 2
                continue
            }
            if scalar == "\"", quoted || fieldStarts { quoted.toggle() }
            fieldStarts = !quoted && counts[scalar] != nil
            if !quoted {
                if scalar == "\n" || scalar == "\r" { break }
                if counts[scalar] != nil { counts[scalar]! += 1 }
            }
            place += 1
        }
        var delimiter: Unicode.Scalar = ","
        for candidate: Unicode.Scalar in [";", "\t"] where counts[candidate]! > counts[delimiter]! { delimiter = candidate }

        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var index = 0
        var inQuotes = false
        var wasQuoted = false
        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
            wasQuoted = false
        }
        func endRow() throws {
            endField()
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
            // One more than the limit for a header row.
            if rows.count > SnippetLimits.maxSnippets + 1 { throw ImportError.tooManySnippets }
        }
        while index < scalars.count {
            let scalar = scalars[index]
            if inQuotes {
                if scalar == "\"" {
                    if index + 1 < scalars.count, scalars[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(scalar)
                }
            } else if scalar == "\"" && field.isEmpty && !wasQuoted {
                inQuotes = true
                wasQuoted = true
            } else if scalar == delimiter {
                endField()
                // Another field follows.
                if row.count >= SnippetLimits.maxImportColumns { throw ImportError.tooManyColumns }
            } else if scalar == "\n" || scalar == "\r" {
                if scalar == "\r", index + 1 < scalars.count, scalars[index + 1] == "\n" { index += 1 }
                try endRow()
            } else {
                // Text after a closing quote is a broken file, not part of the field.
                if wasQuoted { throw ImportError.malformedCSV }
                field.append(scalar)
            }
            index += 1
        }
        if inQuotes { throw ImportError.malformedCSV }
        if !field.isEmpty || !row.isEmpty || wasQuoted { try endRow() }
        return rows
    }

    /// Snippets of CSV rows, with the columns in the order given (the window asks for it).
    public static func snippets(rows: [[String]], columns: [Column], skipFirstRow: Bool) throws -> Parsed {
        guard columns.contains(.text) else { throw ImportError.noTextColumn }
        let rows = skipFirstRow ? Array(rows.dropFirst()) : rows
        guard rows.count <= SnippetLimits.maxSnippets else { throw ImportError.tooManySnippets }
        var parsed = Parsed(snippets: [], rejected: 0)
        for row in rows {
            var snippet = Snippet(text: "")
            for (index, column) in columns.enumerated() where index < row.count {
                switch column {
                case .name: snippet.name = OwnShape.clean(name: row[index])
                case .abbreviation: snippet.abbreviation = Abbreviation.canonical(row[index].trimmingCharacters(in: .whitespacesAndNewlines))
                case .text: snippet.text = row[index]
                case .ignored: break
                }
            }
            if snippet.problem == nil { parsed.snippets.append(snippet) } else { parsed.rejected += 1 }
        }
        return parsed
    }

    /// Snippets of Dexterity's own export.
    public static func snippets(json data: Data) throws -> Parsed {
        let text = try decodeText(data)
        let file: SnippetFile
        do {
            let decoder = JSONDecoder()
            decoder.userInfo[Snippet.newIDsKey] = true
            file = try decoder.decode(SnippetFile.self, from: Data(text.utf8))
        } catch {
            throw ImportError.notASnippetFile
        }
        guard file.snippets.count + file.unreadable.count <= SnippetLimits.maxSnippets else { throw ImportError.tooManySnippets }
        return Parsed(snippets: file.snippets, rejected: file.unreadable.count)
    }

    public static func export(_ snippets: [Snippet]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(SnippetFile(snippets: snippets))
    }

    /// What an import would do, before anything is changed: what is new, and what is already there (the same id, or the
    /// same abbreviation), which is never overwritten unless asked.
    public struct Plan: Hashable, Sendable {
        public struct Duplicate: Hashable, Sendable {
            public var imported: Snippet
            public var existing: Snippet
        }
        public var new: [Snippet]
        public var duplicates: [Duplicate]
    }

    public enum DuplicateChoice: Sendable { case skip, replace, keepBoth }

    public static func plan(_ imported: [Snippet], into existing: [Snippet]) -> Plan {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func key(_ snippet: Snippet) -> String? {
            snippet.abbreviation.isEmpty ? nil : Abbreviation.folded(snippet.abbreviation)
        }
        var byAbbreviation: [String: Snippet] = [:]
        for snippet in existing { if let k = key(snippet), byAbbreviation[k] == nil { byAbbreviation[k] = snippet } }
        var plan = Plan(new: [], duplicates: [])
        for snippet in imported {
            if let same = byID[snippet.id] ?? key(snippet).flatMap({ byAbbreviation[$0] }) {
                plan.duplicates.append(.init(imported: snippet, existing: same))
            } else {
                // Also a duplicate within the imported file.
                byID[snippet.id] = snippet
                if let k = key(snippet) { byAbbreviation[k] = snippet }
                plan.new.append(snippet)
            }
        }
        return plan
    }

    /// The snippets to save for a plan: the new ones, and the duplicates as chosen. A replacement keeps the existing id;
    /// one kept beside gets a new one.
    public static func resolve(_ plan: Plan, duplicates choice: DuplicateChoice) -> [Snippet] {
        var result = plan.new
        for duplicate in plan.duplicates {
            var snippet = duplicate.imported
            switch choice {
            case .skip: continue
            case .replace:
                snippet.id = duplicate.existing.id
                result.removeAll { $0.id == snippet.id }
            case .keepBoth: snippet.id = UUID().uuidString
            }
            result.append(snippet)
        }
        return result
    }
}
