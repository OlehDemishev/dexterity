import Foundation

/// What the Rules window shows of a rule that waits for an approval (ADR-0034): every action that runs
/// code or presses keys, with its full text, where nothing can hide. Pure, so it is tested.
public enum ApprovalDisplay {
    public enum Kind: String, Hashable, Sendable {
        case shell, appleScript, link, keys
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
    }

    /// The actions of `rule` that need an approval, in order.
    public static func items(_ rule: Rule) -> [Item] {
        rule.actions.compactMap { action -> Item? in
            switch action {
            case .runShell(let command): return item(.shell, command)
            case .runAppleScript(let source): return item(.appleScript, source)
            case .openURL(let url): return action.executesCode ? item(.link, url) : nil
            case .sendShortcut(let combo):
                // The symbols as the editor shows them, then the key names, so "⌘Q" cannot pass for another key.
                let names = combo.modifiers.sorted().map(\.rawValue) + [combo.key]
                return item(.keys, combo.title + "   (" + names.joined(separator: " + ") + ")")
            case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
                 .openApp, .snapWindow, .system, .showHUD, .delay:
                return nil
            }
        }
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
        // The last thing written was a letter or symbol that may carry one combining mark, and how many
        // it carries. "ü" written as u + U+0308 stays as it is; a second mark on the same letter, a mark
        // with nothing under it, and every enclosing mark are shown as code points.
        var base = false
        var marksOnBase = 0

        func flushSpaces() {
            guard spaces > 0 else { return }
            if spaces >= longSpaceRun {
                emit("⟨␣×\(spaces)⟩")
                hidden = true
            } else {
                emit(String(repeating: " ", count: spaces))
            }
            spaces = 0
            base = false
        }

        for scalar in text.unicodeScalars {
            defer { previousWasCR = scalar == "\r" }
            if scalar == " " {
                spaces += 1
                continue
            }
            // A run of right-to-left text is marked and isolated (FSI … PDI, added here, never taken from
            // the file), so it cannot reorder the text around it. Spaces between two such words stay inside.
            let rtl = isRightToLeft(scalar)
            if rtl && !inRTL {
                flushSpaces()
                emit("⟨RTL \u{2068}")
                hidden = true
            } else if !rtl && inRTL {
                emit("\u{2069}⟩")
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
            case "\t":
                emit("⇥\t")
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
        return Result(text: String(out), markedHidden: hidden)
    }

    /// Scripts written right to left, as whole Unicode blocks: Hebrew, Arabic, Syriac, Thaana, N'Ko,
    /// Samaritan, Mandaic, their presentation forms, and the historic and Arabic-math blocks of plane 1.
    /// Swift and Foundation do not expose the bidi class of a character, so the blocks are taken whole:
    /// punctuation such as the Hebrew maqaf or the Arabic question mark is right-to-left too.
    static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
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
