import Foundation

/// What the Rules window shows of a rule that waits for an approval (ADR-0034): every action that runs
/// code or presses keys, with its full text, where nothing can hide. Pure, so it is tested.
public enum ApprovalDisplay {
    public enum Kind: String, Hashable, Sendable {
        case shell, appleScript, link, keys
        /// The steps of a macro (#114): every one, with its app, place and pause.
        case macro
        /// The rule's conditions (#108, ADR-0053): a variable is, or is not, a value. The names and values come from a file.
        case conditions
        /// A variable that the rule sets or switches (#108, ADR-0053).
        case variable
        /// The abbreviation a rule's trigger is typed as (ADR-0054), and when it counts.
        case abbreviation, typingOptions
        /// The keyboard layout a rule switches to (#110): it needs no approval, but the waiting rule does it too.
        case layout
    }

    /// One action as the window shows it.
    public struct Item: Hashable, Sendable {
        public var kind: Kind
        /// `VisibleText.make` of the action's text: every character the action would use, none hidden.
        public var text: String
        /// Lines of the original text (a command of 1 line that shows as 3 is suspicious).
        public var lines: Int
        /// Characters of the original text.
        public var characters: Int
        /// The original text held characters that are invisible or change the reading direction.
        public var hasHiddenCharacters: Bool
        /// A name or value mixes letters of Latin, Cyrillic or Greek (#108): a look-alike letter passes for another. Said like hidden
        /// characters are (`mixesAlphabetsNote`).
        public var mixesAlphabets: Bool = false
    }

    /// The same beside a rule's abbreviation.
    public static var abbreviationMixesAlphabetsNote: String {
        Loc.string("This abbreviation mixes letters of different alphabets.", comment: "Shown for approval beside an abbreviation that mixes Latin, Cyrillic or Greek letters: one letter may look like another (a Cyrillic “а” for a Latin “a”).")
    }

    /// The short sentence shown beside an item with `mixesAlphabets`.
    public static var mixesAlphabetsNote: String {
        Loc.string("This name mixes letters of different alphabets.", comment: "Shown for approval beside a variable's name or value that mixes Latin, Cyrillic or Greek letters: one letter may look like another (a Cyrillic “а” for a Latin “a”).")
    }

    /// What a waiting rule does and when, in order: its conditions (all in one item, one per line), then the actions that need an
    /// approval and the ones that change a variable. Every name and value goes through `VisibleText`.
    public static func items(_ rule: Rule) -> [Item] {
        var list: [Item] = []
        // Each condition is an item of its own, and its name and its value are made visible one by one, before they are put into the
        // sentence: nothing a name holds can pass for the end of the quotation or for another condition.
        for condition in rule.conditions {
            let name = Self.oneLine(condition.variable)
            let value = Self.oneLine(condition.value)
            let shown = RuleCondition(variable: name.text, isNegated: condition.isNegated, value: value.text)
            list.append(Item(kind: .conditions, text: shown.phrase, lines: 1,
                             characters: condition.variable.unicodeScalars.count + condition.value.unicodeScalars.count,
                             hasHiddenCharacters: name.markedHidden || value.markedHidden,
                             mixesAlphabets: VariableRules.mixesAlphabets(condition.variable) || VariableRules.mixesAlphabets(condition.value)))
        }
        return list + typingItems(rule) + actionItems(rule)
    }

    /// The abbreviation alone in its item, so nothing it holds can pass for a sentence about it.
    private static func typingItems(_ rule: Rule) -> [Item] {
        guard let typed = rule.trigger.typedParts else { return [] }
        let text = Self.oneLine(typed.text)
        let word = typed.wordStart
            ? Loc.string("Only at the start of a word.", comment: "Shown for approval of a rule that typing an abbreviation runs: the abbreviation counts only when a word starts with it.")
            : Loc.string("Also inside a word.", comment: "Shown for approval of a rule that typing an abbreviation runs: the abbreviation also counts in the middle of a word.")
        let letters = typed.exactCase
            ? Loc.string("Capital letters must match.", comment: "Shown for approval of a rule that typing an abbreviation runs: “A” and “a” are different.")
            : Loc.string("Capital letters do not matter.", comment: "Shown for approval of a rule that typing an abbreviation runs: “A” and “a” are the same.")
        return [
            Item(kind: .abbreviation, text: text.text, lines: 1, characters: typed.text.unicodeScalars.count,
                 hasHiddenCharacters: text.markedHidden, mixesAlphabets: VariableRules.mixesAlphabets(typed.text)),
            Item(kind: .typingOptions, text: word + "\n" + letters, lines: 2, characters: 0, hasHiddenCharacters: false),
        ]
    }

    private static func actionItems(_ rule: Rule) -> [Item] {
        rule.actions.compactMap { action -> Item? in
            switch action {
            case .runShell(let command): return item(.shell, command)
            case .runAppleScript(let source): return item(.appleScript, source)
            case .openURL(let url): return action.executesCode ? item(.link, url) : nil
            case .sendShortcut(let combo):
                // The symbols as the editor shows them, then the key names, so "⌘Q" cannot pass for another key.
                let names = combo.modifiers.sorted().map(\.rawValue) + [combo.key]
                return item(.keys, combo.title + "   (" + names.joined(separator: " + ") + ")")
            case .pressKeys(let combos):
                // Every combination, in order, as symbols and then as key names.
                let lines = combos.enumerated().map { index, combo -> String in
                    let names = combo.modifiers.sorted().map(\.rawValue) + [combo.key]
                    return "\(index + 1). " + combo.title + "   (" + names.joined(separator: " + ") + ")"
                }
                return item(.keys, lines.joined(separator: "\n"))
            case .playMacro(let macro):
                return macroItem(macro)
            case .setVariable(let name, let value):
                let n = Self.oneLine(name), v = Self.oneLine(value)
                return Item(kind: .variable, text: Action.setVariable(name: n.text, value: v.text).title, lines: 1,
                            characters: name.unicodeScalars.count + value.unicodeScalars.count, hasHiddenCharacters: n.markedHidden || v.markedHidden,
                            mixesAlphabets: VariableRules.mixesAlphabets(name) || VariableRules.mixesAlphabets(value))
            case .toggleVariable(let name):
                let n = Self.oneLine(name)
                return Item(kind: .variable, text: Action.toggleVariable(name: n.text).title, lines: 1,
                            characters: name.unicodeScalars.count, hasHiddenCharacters: n.markedHidden,
                            mixesAlphabets: VariableRules.mixesAlphabets(name))
            case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
                 .openApp, .snapWindow, .snapToArea, .restoreLayout, .system, .showHUD, .delay, .adjustLevel, .switchWindows, .showSnippets,
                 .keepAwake, .showMenuShortcuts:
                return nil
            case .switchLayout(let target):
                // The identifier as it stands in the file, in one line; next and previous as the editor says them.
                guard case .chosen(let id) = target else { return item(.layout, action.title) }
                let shown = Self.oneLine(id)
                return Item(kind: .layout, text: shown.text, lines: 1, characters: id.unicodeScalars.count,
                            hasHiddenCharacters: shown.markedHidden)
            case .middleClick, .lockForCleaning:
                // No text to show: the rule sentence above names it (#56).
                return nil
            }
        }
    }

    /// Every step of a macro on a line of its own, numbered. Each text from the file (a key's name, an app) is made visible
    /// on its own, in quotation marks that nothing inside it can close (`oneLine`), so no step can pass for another or hide
    /// one.
    private static func macroItem(_ macro: Macro) -> Item {
        var hidden = false
        func safe(_ text: String) -> String {
            let visible = oneLine(text)
            hidden = hidden || visible.markedHidden
            return visible.text
        }
        func app(_ app: String?) -> String {
            guard let app else {
                return Loc.string("any app", comment: "Rule sentence, the apps part after “in”: the rule works in every app. Must fit the grammar of “in %2$@” in the rule sentence.")
            }
            return "“" + safe(app) + "”"
        }
        var lines = [Loc.format("Clicks are placed from: %@", macro.origin.title, comment: "Shown for approval of a macro, before its steps. %@ is a choice such as “Front window’s top left corner”.")]
        for (index, step) in macro.steps.enumerated() {
            let line: String
            switch step {
            case .key(let combo, let target):
                // The symbols only for a key Dexterity knows; the names always, so “⌘Q” cannot pass for another key.
                let modifiers = combo.modifiers.sorted().map(\.rawValue)
                let symbols = KeyCodes.code(for: combo.key) != nil ? combo.title + "   " : ""
                let names = "(" + (modifiers + ["“" + safe(combo.key) + "”"]).joined(separator: " + ") + ")"
                line = Loc.format("Press %1$@ in %2$@", symbols + names, app(target), comment: "Shown for approval, a step of a macro: press keys. %1$@ is the key combination, %2$@ the app (its identifier) or “any app”.")
            case .click(let click):
                line = Loc.format("%1$@ %2$lld× at %3$@, %4$@ in %5$@", click.button.macroTitle, click.count, Loc.number(click.x), Loc.number(click.y), app(click.app), comment: "Shown for approval, a step of a macro: a mouse click. %1$@ is “Left click”, “Right click” or “Middle click”, %2$lld how many times, %3$@ and %4$@ the place (points to the right and down), %5$@ the app (its identifier) or “any app”.")
            case .pause(let seconds):
                line = Loc.format("Wait %@ s", Loc.number(seconds), comment: "Action title: wait this many seconds, e.g. “Wait 0.5 s”. %@ is a number; “s” is the abbreviation for seconds.")
            }
            lines.append("\(index + 1). " + line)
        }
        let text = lines.joined(separator: "\n")
        return Item(kind: .macro, text: text, lines: lines.count, characters: text.unicodeScalars.count,
                    hasHiddenCharacters: hidden)
    }

    /// A name or value of a variable made safe to put between quotation marks in one line: `VisibleText`, then no line break (the
    /// mark "↵" stays) and every quotation mark shown as its code point, so nothing in it can end the quotation or start another
    /// item. A file can no longer hold such a name (`VariableRules.isValid`); this is the second layer.
    static func oneLine(_ text: String) -> VisibleText.Result {
        var result = VisibleText.make(text)
        var out = ""
        let scalars = Array(result.text.unicodeScalars).filter { $0 != "\n" }
        func isLetter(_ scalar: Unicode.Scalar) -> Bool {
            [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter].contains(scalar.properties.generalCategory)
        }
        for (index, scalar) in scalars.enumerated() {
            let category = scalar.properties.generalCategory
            let isQuote = category == .initialPunctuation || category == .finalPunctuation || scalar == "\"" || scalar == "'" || scalar == "`"
            // The three apostrophes a name may hold, between two letters, are shown as they are (and need no note).
            let apostrophe = VariableRules.apostrophes.contains(scalar) && index > 0 && index + 1 < scalars.count
                && isLetter(scalars[index - 1]) && isLetter(scalars[index + 1])
            if isQuote && !apostrophe {
                out += "⟨U+" + String(scalar.value, radix: 16, uppercase: true) + "⟩"
                result.markedHidden = true
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        result.text = out
        return result
    }

    private static func item(_ kind: Kind, _ text: String) -> Item {
        let visible = VisibleText.make(text)
        return Item(
            kind: kind, text: visible.text,
            lines: text.isEmpty ? 0 : text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count,
            characters: text.unicodeScalars.count,
            hasHiddenCharacters: visible.markedHidden
        )
    }
}

/// Text from a rules file made safe to read: every character that is invisible, that changes the
/// reading direction or that breaks a line in an unusual way is replaced by a visible mark, so a
/// command cannot look shorter, reordered or harmless on screen. Ordinary line breaks stay, after a
/// visible "↵", so a multi-line script still reads as one.
public enum VisibleText {
    public struct Result: Hashable, Sendable {
        public var text: String
        /// Something other than a plain line break or tab was marked.
        public var markedHidden: Bool
    }

    /// From this many spaces in a row on, the run is shown as "⟨␣×N⟩": hundreds of spaces could push the
    /// rest of a command out of sight.
    public static let longSpaceRun = 8
    /// The same for tabs: each tab shows as one "⇥", never as a raw tab, whose width depends on where it is.
    public static let longTabRun = 4
    /// From this many empty lines in a row on, they are shown as one line "⟨↵×N⟩": many empty lines could
    /// push a command below the visible part of the box.
    public static let longBlankLineRun = 3

    public static func make(_ text: String) -> Result {
        var out = String.UnicodeScalarView()
        var hidden = false
        func emit(_ string: String) { out.append(contentsOf: string.unicodeScalars) }
        func mark(_ scalar: Unicode.Scalar) {
            emit("⟨U+\(String(scalar.value, radix: 16, uppercase: true).leftPadded(4))⟩")
            hidden = true
        }
        var previousWasCR = false
        var inRTL = false
        var spaces = 0
        var tabs = 0
        // The last thing written was a letter or symbol that may carry one combining mark, and how many
        // it carries. "ü" written as u + U+0308 stays as it is; a second mark on the same letter, a mark
        // with nothing under it, and every enclosing mark are shown as code points.
        var base = false
        var marksOnBase = 0

        func flushSpaces() {
            if spaces > 0 {
                if spaces >= longSpaceRun {
                    emit("⟨␣×\(spaces)⟩")
                    hidden = true
                } else {
                    emit(String(repeating: " ", count: spaces))
                }
                spaces = 0
                base = false
            }
            if tabs > 0 {
                if tabs >= longTabRun {
                    emit("⟨⇥×\(tabs)⟩")
                    hidden = true
                } else {
                    emit(String(repeating: "⇥", count: tabs))
                }
                tabs = 0
                base = false
            }
        }

        for scalar in text.unicodeScalars {
            defer { previousWasCR = scalar == "\r" }
            // Runs of one kind: a space after tabs (or a tab after spaces) ends the run before it.
            if scalar == " " {
                if tabs > 0 { flushSpaces() }
                spaces += 1
                continue
            }
            if scalar == "\t" {
                if spaces > 0 { flushSpaces() }
                tabs += 1
                continue
            }
            // A run of right-to-left text is marked and isolated (FSI … PDI, added here, never taken from
            // the file), so it cannot reorder the text around it. Spaces between two such words stay inside.
            let rtl = isRightToLeft(scalar)
            if rtl && !inRTL {
                flushSpaces()
                emit("⟨RTL \u{2068}")
                hidden = true
                base = false
            } else if !rtl && inRTL {
                emit("\u{2069}⟩")
                base = false
                flushSpaces()
            } else {
                flushSpaces()
            }
            inRTL = rtl
            switch scalar {
            case "\n":
                // A CR LF pair already showed its mark and its line break.
                if !previousWasCR { emit("↵\n") }
                base = false
            case "\r":
                emit("⟨CR⟩↵\n")
                hidden = true
                base = false
            default:
                switch kind(of: scalar) {
                case .hidden:
                    mark(scalar)
                    base = false
                case .combining:
                    if base && marksOnBase == 0 {
                        out.append(scalar)
                        marksOnBase = 1
                    } else {
                        mark(scalar)
                        base = false
                    }
                case .plain:
                    out.append(scalar)
                    base = true
                    marksOnBase = 0
                }
            }
        }
        if inRTL { emit("\u{2069}⟩") }
        flushSpaces()
        let lines = collapsingBlankLines(String(out))
        return Result(text: lines.text, markedHidden: hidden || lines.collapsed)
    }

    /// Runs of `longBlankLineRun` or more lines that hold nothing but a line break (after the marks above,
    /// "↵", maybe with spaces or "⇥" before it) become one line "⟨↵×N⟩↵".
    private static func collapsingBlankLines(_ text: String) -> (text: String, collapsed: Bool) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        func isBlank(_ line: Substring) -> Bool {
            line.hasSuffix("↵") && line.dropLast().allSatisfy { $0 == " " || $0 == "⇥" }
        }
        var result: [Substring] = []
        var collapsed = false
        var i = 0
        while i < lines.count {
            var j = i
            while j < lines.count, isBlank(lines[j]) { j += 1 }
            if j - i >= longBlankLineRun {
                result.append("⟨↵×\(j - i)⟩↵")
                collapsed = true
                i = j
            } else if j > i {
                result.append(contentsOf: lines[i..<j])
                i = j
            } else {
                result.append(lines[i])
                i += 1
            }
        }
        return (result.joined(separator: "\n"), collapsed)
    }

    /// Scripts written right to left, as whole Unicode blocks: Hebrew, Arabic, Syriac, Thaana, N'Ko,
    /// Samaritan, Mandaic, their presentation forms, and the historic and Arabic-math blocks of plane 1.
    /// Swift and Foundation do not expose the bidi class of a character, so the blocks are taken whole:
    /// punctuation such as the Hebrew maqaf or the Arabic question mark is right-to-left too.
    static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        // FE70…FEFE: the BOM (FEFF) is not right-to-left, it is shown as a code point.
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFE, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
            return true
        default:
            return false
        }
    }

    enum Kind { case plain, combining, hidden }

    /// Control and format characters (bidi overrides and isolates, zero-width characters, the BOM), line
    /// and paragraph separators, unusual spaces, enclosing marks, variation selectors, tag, private-use and
    /// unassigned characters are hidden kinds: always shown as code points. Combining marks are allowed
    /// once per letter.
    static func kind(of scalar: Unicode.Scalar) -> Kind {
        let p = scalar.properties
        switch p.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator,
             .privateUse, .surrogate, .unassigned, .enclosingMark:
            return .hidden
        case .nonspacingMark, .spacingMark:
            return p.isVariationSelector || scalar.value >= 0xE0000 || p.isDefaultIgnorableCodePoint
                ? .hidden : .combining
        default:
            return p.isDefaultIgnorableCodePoint || p.isNoncharacterCodePoint ? .hidden : .plain
        }
    }

    /// Shown as a code point wherever it is (see `kind(of:)`); combining marks depend on what is before.
    static func isSuspicious(_ scalar: Unicode.Scalar) -> Bool {
        kind(of: scalar) == .hidden
    }
}

private extension String {
    func leftPadded(_ length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}
