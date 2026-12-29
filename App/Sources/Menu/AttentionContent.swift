import SwiftUI
import DexterityCore

/// What one warning of `MenuWarning.list` says and where it leads, written once for the menu and the Overview of the main window.
/// The menu shows `sentence` and `link.title` as one text; the Overview shows the sentence and a button.
struct AttentionContent {
    struct Link {
        var title: Text
        /// `open` opens or fronts one of Dexterity's windows.
        var follow: (_ open: (String) -> Void) -> Void
    }

    var symbol = "exclamationmark.triangle.fill"
    var tint = Color.orange
    /// nil: the link says all of it (the menu); `overview` then has a sentence.
    var sentence: Text?
    var link: Link?
    /// What the Overview says where the menu has only the link.
    var overview: Text?
    var help: String?
    var dismiss: (() -> Void)?

    /// Sentence and link as the menu writes them.
    var menuText: Text {
        guard let sentence else { return link?.title ?? Text(verbatim: "") }
        guard let link else { return sentence }
        return sentence + Text(verbatim: " ") + link.title
    }

    static var pausedText: Text { Text("Paused: no rule runs.", comment: "Menu: shown while the user paused Dexterity.") }
    static var resumeText: Text { Text("Resume", comment: "Menu: button that ends the pause.") }
    static var updateText: Text { Text("Update available") }
    static var installText: Text { Text("Install Update…") }
}

extension MenuWarning {
    /// nil: said somewhere else (the Keep Awake card and tile).
    func content(model: AppModel) -> AttentionContent? {
        switch self {
        case .gestureCheckHoldsRules:
            // Pause is off, yet no rule runs (#79): say why, or a check left open looks like a dead app.
            return AttentionContent(symbol: "hand.raised.slash", sentence: Text("The gesture check is running: your rules are off until it ends or its window closes.",
                                                                                 comment: "Menu: shown while the gesture check in the Touch Visualizer holds the user's rules back."))
        case .accessMissing:
            let title = Text(String(localized: "Allow Access…", comment: "Button: asks macOS for the permission Dexterity needs, and shows how to give it."))
            return AttentionContent(symbol: "hand.raised.fill", link: AttentionContent.Link(title: title) { open in
                model.access.allow { open(AccessWindow.id) }
            }, overview: Text("Dexterity does not have the permission it needs.", comment: "Overview: a warning, with the button “Allow Access…” beside it."))
        case .keyboardNeedsAccess:
            return AttentionContent(sentence: Text("Keyboard: needs “\(AccessibilityPane.current.name)”",
                                                   comment: "In the menu: the keyboard module needs the permission. The value is the name of the pane in System Settings → Privacy & Security."))
        case .keyRemaps(let problem):
            // Key remaps that another app already maps, or a mapping that cannot be read (#67).
            return AttentionContent(sentence: Text(verbatim: problem))
        case .configError(let error):
            return AttentionContent(symbol: "exclamationmark.octagon.fill", tint: .red, sentence: Text(verbatim: error))
        case .unreadableRules(let lines):
            // Leads to the rules that could not be read in the Rules section (#26).
            return AttentionContent(sentence: Text("Could not read \(lines.count) rules; they are off and kept in the file.",
                                                   comment: "Warning when rules of the rules file cannot be read. Plural."),
                                    link: AttentionContent.Link(title: Text("Show…", comment: "Link or button after a warning: shows the rules it is about.")) { open in
                model.mainWindow.showRules()
                model.editor.selectFirstUnreadable()
                open(MainWindow.id)
            }, help: lines.joined(separator: "\n"))
        case .waitingRules(let count):
            // Leads to the list of rules that wait for approval (ADR-0034). Never a pop-up of its own.
            return AttentionContent(symbol: "hand.raised.fill", sentence: Text("\(count) rules wait for your approval before they can run.",
                                                                               comment: "Warning when rules wait for the user's approval (they were added or changed outside Dexterity). Plural."),
                                    link: AttentionContent.Link(title: Text("Review…")) { open in
                model.mainWindow.showRules()
                model.editor.selectWaitingList()
                open(MainWindow.id)
            })
        case .waitingSnippets(let count):
            // By number only: the texts are shown in the section Snippets (ADR-0054 point 8).
            return AttentionContent(symbol: "hand.raised.fill", sentence: Text("\(count) snippets wait for your approval.",
                                                                               comment: "Warning when snippets wait for the user's approval (they were added or changed outside Dexterity). Plural."),
                                    link: AttentionContent.Link(title: Text("Review…")) { open in
                model.mainWindow.showSnippets(review: true)
                open(MainWindow.id)
            })
        case .crashReport:
            return AttentionContent(sentence: Text("Dexterity quit unexpectedly last time.", comment: "Warning after a crash, before the link to the report."),
                                    link: AttentionContent.Link(title: Text("See the report…", comment: "Link or button after the warning that Dexterity quit unexpectedly.")) { open in
                model.problemReport.present(byUser: true) { open(ProblemReportWindow.id) }
            })
        case .updatesFailed(let reason):
            return AttentionContent(sentence: Text(verbatim: reason))
        case .keepAwakeRefused:
            return nil
        case .message(let message):
            return AttentionContent(sentence: Text(verbatim: message), dismiss: { model.message = nil })
        }
    }
}
