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

    public static func make(_ text: String) -> Result {
        var out = String.UnicodeScalarView()
        var hidden = false
        func mark(_ scalar: Unicode.Scalar) {
            out.append(contentsOf: "⟨U+\(String(scalar.value, radix: 16, uppercase: true).leftPadded(4))⟩".unicodeScalars)
        }
        var previousWasCR = false
        var inRTL = false
        // Spaces after right-to-left letters: inside the run if more such letters follow, else after it.
        var pendingSpaces = 0
        for scalar in text.unicodeScalars {
            defer { previousWasCR = scalar == "\r" }
            // A run of right-to-left letters is marked and isolated (FSI … PDI, added here, never taken
            // from the file), so it cannot reorder the text around it.
            if inRTL && scalar == " " {
                pendingSpaces += 1
                continue
            }
            let rtl = isRightToLeft(scalar)
            if rtl && !inRTL {
                out.append(contentsOf: "⟨RTL \u{2068}".unicodeScalars)
                hidden = true
            } else if !rtl && inRTL {
                out.append(contentsOf: "\u{2069}⟩".unicodeScalars)
            }
            out.append(contentsOf: String(repeating: " ", count: pendingSpaces).unicodeScalars)
            pendingSpaces = 0
            inRTL = rtl
            switch scalar {
            case "\n":
                // A CR LF pair already showed its mark and its line break.
                if !previousWasCR { out.append(contentsOf: "↵\n".unicodeScalars) }
            case "\r":
                out.append(contentsOf: "⟨CR⟩↵\n".unicodeScalars)
                hidden = true
            case "\t":
                out.append(contentsOf: "⇥".unicodeScalars)
                out.append("\t")
            case " ":
                out.append(scalar)
            default:
                if isSuspicious(scalar) {
                    mark(scalar)
                    hidden = true
                } else {
                    out.append(scalar)
                }
            }
        }
        if inRTL { out.append(contentsOf: "\u{2069}⟩".unicodeScalars) }
        out.append(contentsOf: String(repeating: " ", count: pendingSpaces).unicodeScalars)
        return Result(text: String(out), markedHidden: hidden)
    }

    /// Letters of scripts written right to left (Hebrew, Arabic, Syriac, Thaana, N'Ko and others).
    static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
            return scalar.properties.isAlphabetic || scalar.properties.generalCategory == .otherLetter
                || scalar.properties.generalCategory == .decimalNumber
        default:
            return false
        }
    }

    /// Control and format characters (bidi overrides and isolates, zero-width characters, the BOM), line
    /// and paragraph separators, unusual spaces, variation selectors and tag characters: all marked.
    static func isSuspicious(_ scalar: Unicode.Scalar) -> Bool {
        let p = scalar.properties
        switch p.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator,
             .privateUse, .surrogate, .unassigned:
            return true
        case .nonspacingMark, .enclosingMark, .spacingMark:
            // Combining marks on their own can stack over the text around them; shown as marks.
            return p.isVariationSelector || scalar.value >= 0xE0000
        default:
            // Right-to-left letters themselves are not hidden, but strong RTL characters reorder what
            // follows: they are kept and the text is shown left to right (the view sets that).
            return p.isDefaultIgnorableCodePoint || p.isNoncharacterCodePoint
        }
    }
}

private extension String {
    func leftPadded(_ length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}
