import SwiftUI
import DexterityCore

/// The window under the menu bar icon (#175, ADR-0063): a strip of sections and the chosen one, in one fixed size.
struct MenuView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        MenuShell(menu: model.menu)
    }
}

private struct MenuShell: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var menu: MenuModel

    var body: some View {
        HStack(spacing: 0) {
            MenuStrip(menu: menu)
            Divider()
            Group {
                switch menu.shown(model.modules) {
                case .now: NowSection()
                case .keyboard: KeyboardSection()
                case .touches: TouchesSection()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: MenuLook.size.width, height: MenuLook.size.height)
    }
}

/// Opens one of Dexterity's windows and brings it to the front.
extension OpenWindowAction {
    func front(_ id: String) {
        self(id: id)
        NSApp.activate(ignoringOtherApps: true)
    }
}
