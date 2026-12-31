import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// `AppCheck --render DIR styles`: the pictures to compare with the drawings (ADR-0070). Off screen there is no desktop behind a
/// window, so a drawn one stands in for it. Not part of the checks.
@MainActor
func renderStyles(into directory: String) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let editor = app.editor
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }
    let updater = UpdaterModel()
    LookStore.shared.pictureWallpaper = (light: [0xFFD0AE, 0xB7C6FF, 0xA5E0E6], dark: [0x8A4A35, 0x3A459C, 0x0F5A66])

    func draw(_ name: String, _ size: NSSize, dark: Bool, @ViewBuilder _ view: () -> some View) {
        let content = view()
            .environmentObject(app)
            .environmentObject(editor)
            .environmentObject(editor.apps)
            .environmentObject(appearance)
            .environmentObject(updater)
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor)))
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
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
            print("drawn \(name)")
        }
        window.contentView = nil
    }

    for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }
    let swipe = Rule(name: "Show all windows", trigger: .trackpadSwipe(fingers: 3, direction: .up),
                     actions: [.system(command: .missionControl)])
    for rule in [swipe, Rule(name: "Volume at the edge", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .volume)]),
                 Rule(name: "Window to the left", trigger: .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])),
                      actions: [.snapWindow(position: .leftHalf)])] {
        app.run(.upsertRule(rule: rule), quiet: true)
    }
    let modules = ["trackpad", "keyboard", "layouts", "menushortcuts", "keepawake", "macload", "quickactions", "windows", "mouse"].map {
        ModuleInfo(id: $0, title: $0.capitalized, enabled: true, running: true, missingPermissions: [])
    }
    let full = NSSize(width: 1230, height: 800)
    let menu = NSSize(width: MenuLook.size.width, height: MenuLook.size.height)
    harness.pump(0.5)

    for choice in LookStyleChoice.allCases {
        LookStore.shared.choose(choice)
        for dark in [false, true] {
            let end = "\(choice.rawValue)-\(dark ? "dark" : "light")"
            func window(_ name: String) {
                app.showForRender({
                    $0.accessibilityGranted = true
                    $0.keyboardTapActive = true
                    $0.trackpadDevices = 1
                    $0.lastEvent = "3-Finger Swipe Up → Mission Control"
                }, modules: modules)
                app.message = nil
                draw("\(name)-\(end)", full, dark: dark) { MainWindow(window: app.mainWindow) }
            }
            app.mainWindow.showOverview()
            app.overview.setOpen(true)
            app.overview.setWatched(true)
            window("overview")
            app.mainWindow.showRules()
            editor.selection = swipe.id
            window("rules")
            app.mainWindow.choose(.trackpad)
            window("trackpad")
            app.mainWindow.choose(.general)
            window("general")
            draw("menu-\(end)", menu, dark: dark) { MenuView() }
        }
    }
    return 0
}
