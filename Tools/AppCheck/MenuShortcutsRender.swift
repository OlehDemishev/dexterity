import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR` (alone: `--render DIR menushortcuts`): the page Menu Shortcuts in the real main window at both
/// sizes, the panel (made-up menus) and the tile, drawn off screen on the engine of fakes. Not part of the checks.
@MainActor
func renderMenuShortcuts(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let updater = UpdaterModel()
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize) {
        let content = view
            .environmentObject(app)
            .environmentObject(app.editor)
            .environmentObject(app.editor.apps)
            .environmentObject(updater)
            .environmentObject(appearance)
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        // Never ordered in: only a place for the views to be laid out and drawn.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            harness.pump(0.1)
        }
        guard let rep = pictureRep(size) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(language)\(dark ? "-dark" : "").png"))
            print("drawn \(name)-\(language)\(dark ? "-dark" : "")")
        }
        window.contentView = nil
    }

    app.mainWindow.windowOpened()
    app.menuShortcuts.setEnabled(true)
    app.menuShortcuts.change { $0.exceptions = ["com.apple.Safari", "com.example.game"] }
    app.message = nil
    app.mainWindow.showKeyboard(.menus)
    let full = NSSize(width: 1230, height: 820)
    let small = NSSize(width: MainWindow.minimumSize.width, height: MainWindow.minimumSize.height)
    draw("menus-settings", MainWindow(window: app.mainWindow), full)
    draw("menus-settings-small", MainWindow(window: app.mainWindow), small)
    app.mainWindow.showOverview()
    app.overview.setOpen(true)
    draw("menus-overview", MainWindow(window: app.mainWindow), full)
    app.mainWindow.windowClosed()

    for (name, content) in renderedMenus() {
        let fit = MenuShortcutsPanel.fit(content, area: CGRect(x: 0, y: 0, width: 1512, height: 900))
        draw("menus-panel-\(name)", fit.host.rootView, fit.size)
    }
    return 0
}

/// Made-up menus: few, many, incomplete and off items.
private func renderedMenus() -> [(String, MenuPanelContent)] {
    func row(_ title: String, _ keys: String, _ path: [String] = [], on: Bool = true) -> MenuShortcutRow {
        MenuShortcutRow(path: path, title: title, keys: keys, enabled: on)
    }
    let file = MenuShortcutSection(title: "File", rows: [row("New Window", "⌘N"), row("Open…", "⌘O"), row("Save", "⌘S"),
                                                         row("As PDF…", "⌥⌘P", ["Export"]), row("Close Window", "⇧⌘W")])
    let edit = MenuShortcutSection(title: "Edit", rows: [row("Undo", "⌘Z"), row("Redo", "⇧⌘Z", on: false), row("Cut", "⌘X", on: false),
                                                         row("Copy", "⌘C", on: false), row("Paste", "⌘V"),
                                                         row("Find and Replace in All Open Documents…", "⌃⌥⌘F", ["Find"])])
    let many = (1...14).map { number in
        MenuShortcutSection(title: "Menu \(number)", rows: (1...(4 + number % 9 * 2)).map { row("Menu item \($0)", "⇧⌘K") })
    }
    func content(_ menus: [MenuShortcutSection], complete: Bool = true) -> MenuPanelContent {
        MenuPanelContent(appName: "Made-up Editor", list: MenuShortcutList(menus: menus, complete: complete))
    }
    return [("few", content([file, edit])), ("many", content(many)), ("incomplete", content([file], complete: false)),
            ("off", content([edit]))]
}
