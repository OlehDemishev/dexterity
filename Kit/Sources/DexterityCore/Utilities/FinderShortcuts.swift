import Foundation

/// Cut and paste of files in Finder (ADR-0075): Finder itself moves what was copied when ⌥⌘V is pressed, so a "cut" is a
/// copy that is remembered until something else is copied.
public struct FinderCut: Equatable, Sendable {
    /// The clipboard's change count right after the cut; nil: nothing is cut.
    private var cutAt: Int?

    public init() {}

    /// Files are only cut in Finder's list, never while a name or a field is typed into.
    public static func appliesTo(bundleID: String?, editingText: Bool) -> Bool {
        bundleID == "com.apple.finder" && !editingText
    }

    /// After ⌘C: `before` and `after` are the clipboard's change counts around it. Nothing copied: nothing is cut.
    public mutating func copied(before: Int, after: Int) { cutAt = after != before ? after : nil }

    public mutating func forget() { cutAt = nil }

    /// What to press to paste: move (⌥⌘V) if the clipboard still holds the cut files. The cut is used up.
    public mutating func paste(changeCount: Int) -> KeyCombo {
        let move = cutAt == changeCount
        cutAt = nil
        return KeyCombo(key: "v", modifiers: move ? [.cmd, .alt] : [.cmd])
    }

    /// A name for a new text file that is not taken: “untitled.txt”, “untitled 2.txt”, …
    public static func freeName(_ base: String, extension ext: String, taken: (String) -> Bool) -> String {
        var name = "\(base).\(ext)"
        var number = 2
        while taken(name) {
            name = "\(base) \(number).\(ext)"
            number += 1
        }
        return name
    }
}
