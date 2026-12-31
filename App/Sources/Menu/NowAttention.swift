import SwiftUI
import DexterityCore

/// The warnings of Now, one row each, in the look of `WarningLabel`: only the sign has the colour. Each leads where it helps.
struct NowAttention: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var closeMenu

    var body: some View {
        ForEach(MenuWarning.list(model: model, updater: updater), id: \.self) { warning in
            row(warning)
        }
        if let message = model.message, message == model.noticeMessage {
            dismissable({ model.message = nil }) {
                Label {
                    Text(verbatim: message)
                } icon: {
                    Image(systemName: "info.circle").accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private func row(_ warning: MenuWarning) -> some View {
        if let content = warning.content(model: model) {
            if let link = content.link {
                linkRow(content, link)
            } else if let dismiss = content.dismiss {
                dismissable(dismiss) { label(content) }
            } else {
                plain(label(content))
            }
        }
    }

    private func label(_ content: AttentionContent) -> some View {
        var label = WarningLabel(symbol: content.symbol) { content.menuText }
        label.tint = content.tint
        return label
    }

    private func linkRow(_ content: AttentionContent, _ link: AttentionContent.Link) -> some View {
        linkCard(action: { link.follow { id in
            // The permission window and the report bring the app to the front themselves.
            if id == AccessWindow.id || id == ProblemReportWindow.id {
                closeMenu()
                openWindow(id: id)
            } else {
                openWindow.front(id, closing: closeMenu)
            }
        } }) { label(content) }
            .help(Text(verbatim: content.help ?? ""))
    }

    private func plain(_ label: some View) -> some View {
        label.fixedSize(horizontal: false, vertical: true).menuCard()
    }

    private func linkCard(action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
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

    private func dismissable(_ dismiss: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            label().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").foregroundStyle(MenuLook.quiet).frame(width: 18, height: 18)
            }
            .buttonStyle(MenuButtonStyle())
            .help(Text("Dismiss"))
            .accessibilityLabel(Text("Dismiss"))
        }
        .menuCard()
    }
}
