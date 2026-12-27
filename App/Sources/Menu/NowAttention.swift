import SwiftUI
import DexterityCore

/// The warnings of Now, one row each, in the look of `WarningLabel`: only the sign has the colour. Each leads where it helps.
struct NowAttention: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(MenuWarning.list(model: model, updater: updater), id: \.self) { warning in
            row(warning)
        }
        if let message = model.message, message == model.noticeMessage {
            dismissable {
                Label {
                    Text(verbatim: message)
                } icon: {
                    Image(systemName: "info.circle").accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private func row(_ warning: MenuWarning) -> some View {
        switch warning {
        case .gestureCheckHoldsRules:
            // Pause is off, yet no rule runs (#79): say why, or a check left open looks like a dead app.
            plain(WarningLabel(symbol: "hand.raised.slash") {
                Text("The gesture check is running: your rules are off until it ends or its window closes.",
                     comment: "Menu: shown while the gesture check in the Touch Visualizer holds the user's rules back.")
            })
        case .accessMissing:
            link(action: { model.access.allow { openWindow(id: AccessWindow.id) } }) {
                WarningLabel(symbol: "hand.raised.fill") {
                    Text(String(localized: "Allow Access…", comment: "Button: asks macOS for the permission Dexterity needs, and shows how to give it."))
                }
            }
        case .keyboardNeedsAccess:
            plain(WarningLabel {
                Text("Keyboard: needs “\(AccessibilityPane.current.name)”",
                     comment: "In the menu: the keyboard module needs the permission. The value is the name of the pane in System Settings → Privacy & Security.")
            })
        case .keyRemaps(let problem):
            // Key remaps that another app already maps, or a mapping that cannot be read (#67).
            plain(WarningLabel(problem))
        case .configError(let error):
            plain(WarningLabel.failure(error))
        case .unreadableRules(let lines):
            // Leads to the rules that could not be read in the Rules window (#26).
            link(action: {
                model.editor.selectFirstUnreadable()
                openWindow.front(RulesWindow.id)
            }) {
                WarningLabel {
                    Text("Could not read \(lines.count) rules; they are off and kept in the file. Show…")
                }
            }
            .help(Text(verbatim: lines.joined(separator: "\n")))
        case .waitingRules(let count):
            // Leads to the list of rules that wait for approval (ADR-0034). Never a pop-up of its own.
            link(action: {
                model.editor.selectWaitingList()
                openWindow.front(RulesWindow.id)
            }) {
                WarningLabel(symbol: "hand.raised.fill") {
                    Text("\(count) rules wait for your approval before they can run. Review…",
                         comment: "Link in the menu when rules wait for the user's approval (they were added or changed outside Dexterity). Opens the list. Plural.")
                }
            }
        case .waitingSnippets(let count):
            // By number only: the texts are shown in the Snippets window (ADR-0054 point 8).
            link(action: {
                model.snippets.request(.waiting)
                openWindow.front(SnippetsWindow.id)
            }) {
                WarningLabel(symbol: "hand.raised.fill") {
                    Text("\(count) snippets wait for your approval. Review…",
                         comment: "Link in the menu when snippets wait for the user's approval (they were added or changed outside Dexterity). Opens the list. Plural.")
                }
            }
        case .crashReport:
            link(action: { model.problemReport.present(byUser: true) { openWindow(id: ProblemReportWindow.id) } }) {
                WarningLabel {
                    Text("Dexterity quit unexpectedly last time. See the report…")
                }
            }
        case .updatesFailed(let reason):
            plain(WarningLabel(reason))
        case .keepAwakeRefused:
            // Said in the Keep Awake card.
            EmptyView()
        case .message(let message):
            dismissable { WarningLabel(message) }
        }
    }

    private func plain(_ label: some View) -> some View {
        label.fixedSize(horizontal: false, vertical: true).menuCard()
    }

    private func link(action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                label().multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(MenuLook.quiet).accessibilityHidden(true)
            }
            .menuCard(fill: .clear)
        }
        .buttonStyle(MenuButtonStyle(fill: MenuLook.card, radius: MenuLook.cardRadius))
    }

    private func dismissable(@ViewBuilder label: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            label().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                model.message = nil
            } label: {
                Image(systemName: "xmark").foregroundStyle(MenuLook.quiet).frame(width: 18, height: 18)
            }
            .buttonStyle(MenuButtonStyle())
            .help(Text("Dismiss"))
            .accessibilityLabel(Text("Dismiss"))
        }
        .menuCard()
    }
}
