import SwiftUI
import DexterityCore

/// The strip of icons at the left: one per section, Settings (the section General of the main window) at its foot.
struct MenuStrip: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterModel
    @ObservedObject var menu: MenuModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown = menu.shown(model.modules)
        let attention = !MenuWarning.list(model: model, updater: updater).isEmpty
        VStack(spacing: 6) {
            ForEach(MenuSection.visible(model.modules), id: \.self) { section in
                button(section, chosen: section == shown, dot: section == .now && shown != .now && attention)
            }
            Spacer()
            Button {
                model.mainWindow.showGeneral()
                openWindow.front(MainWindow.id, closing: dismiss)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16))
                    .frame(width: 40, height: 38)
            }
            .buttonStyle(MenuButtonStyle())
            .keyboardShortcut(",", modifiers: .command)
            .help(Text("Settings…"))
            .accessibilityLabel(Text("Settings…"))
        }
        .padding(.vertical, 10)
        .frame(width: MenuLook.stripWidth)
    }

    private func button(_ section: MenuSection, chosen: Bool, dot: Bool) -> some View {
        Button {
            menu.section = section
        } label: {
            Image(systemName: section.symbol)
                .font(.system(size: 16))
                .foregroundStyle(chosen ? MenuLook.onAccent : Color.primary)
                .frame(width: 40, height: 38)
                .overlay(alignment: .topTrailing) {
                    if dot {
                        Circle().fill(Color.orange).frame(width: 8, height: 8).padding(4)
                    }
                }
        }
        .buttonStyle(MenuButtonStyle(fill: chosen ? MenuLook.accentFill : .clear, overFill: chosen))
        .help(section.title)
        .accessibilityLabel(section.title)
        .accessibilityValue(dot ? Text("Needs attention", comment: "VoiceOver, menu: added to the icon of the section “Now” while something there needs the user.") : Text(verbatim: ""))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

extension MenuSection {
    var symbol: String {
        switch self {
        case .now: return "rectangle.3.group"
        case .keyboard: return "keyboard"
        case .touches: return "dot.radiowaves.left.and.right"
        case .mac: return "gauge.with.dots.needle.50percent"
        }
    }

    var title: Text {
        switch self {
        case .now: return Text("Now", comment: "Menu: the section with what matters at this moment (pause, warnings, the last gesture).")
        case .keyboard: return Text("Keyboard", comment: "Menu: the section of the keyboard.")
        case .touches: return Text("Touches", comment: "Menu: the section of the trackpad: touches on it.")
        case .mac: return Text("Mac", comment: "Menu: the section of the Mac's load (processor, memory, disk …).")
        }
    }
}

extension MenuWarning {
    /// The list for what the app knows now.
    @MainActor static func list(model: AppModel, updater: UpdaterModel) -> [MenuWarning] {
        var failure: String?
        if case .failedToStart = updater.availability { failure = updater.availability.explanation }
        return list(status: model.status, modules: model.modules, message: model.message, notice: model.noticeMessage,
                    updaterFailure: failure)
    }
}
