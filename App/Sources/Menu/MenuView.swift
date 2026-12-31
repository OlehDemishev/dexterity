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
                case .mac: MacSection(model: model.macLoad)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: MenuLook.size.width, height: MenuLook.size.height)
        .background(MenuLook.page)
        .lookRoot()
        // ⌘Q quits in every section while the window is in front; a shortcut on an item of a closed menu would not.
        .background {
            Button("Quit Dexterity") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
                .focusable(false)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// Opens one of Dexterity's windows and brings it to the front.
extension OpenWindowAction {
    func front(_ id: String) {
        self(id: id)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The same from the menu, which goes away as an ordinary menu does. SwiftUI closes it only by itself when another
    /// window takes the keyboard, and not always; ordering its panel out by hand would cost the icon's next click.
    func front(_ id: String, closing menu: DismissAction) {
        menu()
        front(id)
    }
}
