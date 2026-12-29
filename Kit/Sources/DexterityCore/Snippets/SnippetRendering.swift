import Foundation

/// The variables of a snippet's text (ADR-0054 point 7): `{date}`, `{time}` (each with an optional format, `{date:yyyy}`),
/// `{clipboard}`, `{cursor}` and `{{` for a brace. Anything else in braces stays as it is. No scripts.
public enum SnippetTemplate {
    public static let maxFormatLength = 100
    /// The longest text that is inserted, variables included.
    public static let maxRenderedLength = 100_000
    /// The most presses of the Left arrow that put the cursor at `{cursor}`; further back it stays at the end.
    public static let maxCursorMoves = 200

    public struct Rendered: Hashable, Sendable {
        public var text: String
        /// Presses of Left that bring the cursor from the end of the text to where `{cursor}` was.
        public var cursorMoves: Int
    }

    private enum Piece {
        case text(Substring)
        case date(format: String?)
        case time(format: String?)
        case clipboard
        case cursor
    }

    /// The most scalars between a brace and the one that closes it: the longest format, however its characters are spelled.
    /// Without a bound a text of many braces would be scanned once per brace.
    private static let maxBodyScalars = 600

    /// How many `{date}` and `{time}` the text holds: each costs a moment to write.
    public static func dateCount(_ text: String) -> Int {
        parse(text).reduce(0) { count, piece in
            switch piece {
            case .date, .time: return count + 1
            default: return count
            }
        }
    }

    private static func parse(_ text: String) -> [Piece] {
        var pieces: [Piece] = []
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            guard text.unicodeScalars[index] == "{" else {
                text.unicodeScalars.formIndex(after: &index)
                continue
            }
            let next = text.unicodeScalars.index(after: index)
            if next < text.endIndex, text.unicodeScalars[next] == "{" {
                pieces.append(.text(text[start..<next]))
                start = text.unicodeScalars.index(after: next)
                index = start
                continue
            }
            guard let close = text.unicodeScalars[next...].prefix(maxBodyScalars).firstIndex(of: "}"),
                  let piece = variable(text[next..<close]) else {
                index = next
                continue
            }
            pieces.append(.text(text[start..<index]))
            pieces.append(piece)
            start = text.unicodeScalars.index(after: close)
            index = start
        }
        pieces.append(.text(text[start...]))
        return pieces
    }

    private static func variable(_ body: Substring) -> Piece? {
        switch body {
        case "date": return .date(format: nil)
        case "time": return .time(format: nil)
        case "clipboard": return .clipboard
        case "cursor": return .cursor
        default:
            for (name, make) in [("date:", { Piece.date(format: $0) }), ("time:", { Piece.time(format: $0) })] where body.hasPrefix(name) {
                let format = String(body.dropFirst(name.count))
                guard !format.isEmpty, format.count <= maxFormatLength, !format.contains("{") else { return nil }
                return make(format)
            }
            return nil
        }
    }

    /// Whether the clipboard must be read for this text (only then it is).
    public static func readsClipboard(_ text: String) -> Bool {
        parse(text).contains { if case .clipboard = $0 { return true } else { return false } }
    }

    /// The text to insert. `locale` is the app's language. nil: longer than `maxRenderedLength`.
    public static func render(_ text: String, date: Date, locale: Locale, timeZone: TimeZone = .current,
                              clipboard: () -> String = { "" }) -> Rendered? {
        // Each distinct style or format is written once per text.
        var written: [String: String] = [:]
        func formatted(_ format: String?, dateStyle: DateFormatter.Style, timeStyle: DateFormatter.Style) -> String {
            let key = format.map { "f\($0)" } ?? "s\(dateStyle.rawValue)/\(timeStyle.rawValue)"
            if let known = written[key] { return known }
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            if let format {
                formatter.dateFormat = format
            } else {
                formatter.dateStyle = dateStyle
                formatter.timeStyle = timeStyle
            }
            let result = formatter.string(from: date)
            written[key] = result
            return result
        }
        var out = ""
        var cursor: String.Index?
        var cursorOffset: Int?
        var clipboardText: String?
        for piece in parse(text) {
            switch piece {
            case .text(let part): out += part
            case .date(let format): out += formatted(format, dateStyle: .medium, timeStyle: .none)
            case .time(let format): out += formatted(format, dateStyle: .none, timeStyle: .short)
            case .clipboard:
                let value = clipboardText ?? clipboard()
                clipboardText = value
                out += value
            case .cursor:
                // Only the first one counts; the others are left out.
                if cursorOffset == nil { cursorOffset = out.utf8.count }
            }
            if out.utf8.count > maxRenderedLength * 4 { return nil }
        }
        guard out.count <= maxRenderedLength else { return nil }
        var moves = 0
        if let cursorOffset {
            cursor = out.utf8.index(out.startIndex, offsetBy: cursorOffset)
            let tail = out[cursor!...]
            // The cursor moves over one character (grapheme cluster) at a time, and Left is the other way in text written
            // right to left: there it is left at the end rather than put in a wrong place.
            if !tail.unicodeScalars.contains(where: VisibleText.isRightToLeft) {
                moves = tail.count
                if moves > maxCursorMoves { moves = 0 }
            }
        }
        return Rendered(text: out, cursorMoves: moves)
    }

    /// Whether the text is typed as key events rather than pasted (ADR-0054 point 6). Typed text never holds Return, Tab or
    /// any other control character, whatever the snippet asks for. A text longer than `SnippetLimits.maxTypedLength` is pasted
    /// too: typing it would keep the key tap busy. So is one with U+F700 to U+F8FE, which AppKit takes for function and cursor
    /// keys (U+F8FF, the Apple logo, is typed).
    /// The most UTF-16 units one key event carries; macOS cuts off the rest.
    public static let maxChunkUnits = 20

    public static func isTyped(_ rendered: String, insert: SnippetInsertion) -> Bool {
        if insert == .paste || rendered.utf16.count > SnippetLimits.maxTypedLength { return false }
        if rendered.contains(where: { $0.utf16.count > maxChunkUnits }) { return false }
        for scalar in rendered.unicodeScalars {
            if (0xF700...0xF8FE).contains(scalar.value) { return false }
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return false
            default: continue
            }
        }
        return insert == .type || rendered.count <= SnippetLimits.automaticTypedLength
    }

    /// The text in pieces for key events of at most `maxUnits` UTF-16 units, never splitting a character (a longer one is
    /// a piece of its own).
    public static func chunks(_ text: String, maxUnits: Int = maxChunkUnits) -> [String] {
        var chunks: [String] = []
        var current = ""
        var units = 0
        for character in text {
            let count = character.utf16.count
            if units + count > maxUnits, !current.isEmpty {
                chunks.append(current)
                current = ""
                units = 0
            }
            current.append(character)
            units += count
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
