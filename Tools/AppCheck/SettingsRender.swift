import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR settings`: the sections System, General and Permissions (#180) in the main window, at its
/// default and smallest size, with a made-up Mac. Not part of the checks.
@MainActor
func renderSettingsSections(into directory: String, dark: Bool) -> Int32 {
    var inputMonitoring = false
    var language: [String]?
    var system = AppSystem()
    system.inputMonitoringGranted = { inputMonitoring }
    system.language = LanguageStore(stored: { language }, global: { ["en"] }, write: { language = $0 })
    let harness = Harness(system: system)
    defer { harness.tearDown() }
    let app = harness.app
    let window = app.mainWindow
    let locale = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let appearance = AppearanceModel(defaults: UserDefaults(suiteName: "app.dexterity.appcheck.render")!) { _ in }
    let updater = UpdaterModel()

    let usual = [("", NSSize(width: 1230, height: 720)), ("-small", NSSize(width: 940, height: 540))]

    func draw(_ name: String, sizes: [(String, NSSize)]? = nil, prepare: () -> Void = {}) {
        for (suffix, size) in sizes ?? usual {
            let content = MainWindow(window: window)
                .environmentObject(app).environmentObject(app.editor).environmentObject(app.editor.apps)
                .environmentObject(appearance).environmentObject(updater)
                .environment(\.locale, Loc.locale)
            let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
                .background(Color(nsColor: .windowBackgroundColor)))
            // Never ordered in: only a place for the views to be laid out and drawn.
            let place = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                                 backing: .buffered, defer: false)
            place.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            place.contentView = host
            host.frame = NSRect(origin: .zero, size: size)
            func settle() {
                for _ in 0..<5 {
                    host.layoutSubtreeIfNeeded()
                    harness.pump(0.1)
                }
            }
            settle()
            prepare()
            settle()
            guard let rep = pictureRep(size) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            let file = "settings-\(name)\(suffix)-\(locale)\(dark ? "-dark" : "")"
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(file).png"))
                print("drawn \(file)")
            }
            place.contentView = nil
        }
    }

    harness.fake.hasBattery = false
    for id in ["keepawake", "macload", "quickactions"] { app.run(.setModuleEnabled(moduleID: id, enabled: true), quiet: true) }
    app.keepAwake.change { $0 = KeepAwakeSettings(whileOnPower: true, whileApps: ["com.apple.TextEdit"]) }
    app.message = nil
    window.windowOpened()

    for (name, page) in [("system-keepawake", SystemPage.keepAwake), ("system-macload", .macLoad), ("system-quickactions", .quickActions)] {
        window.showSystem(page)
        for _ in 0..<50 where app.systemSection.apps.isScanning { harness.pump(0.1) }
        draw(name)
    }
    window.showSystem(.macLoad)
    draw("system-macload-denied") { app.macLoad.permissionForRender(.denied) }

    window.showGeneral()
    draw("general")
    // The whole page, so that what is below the fold (updates, files) is seen too.
    draw("general-whole", sizes: [("", NSSize(width: 940, height: 1150))])
    harness.fake.loginItemState = .requiresApproval
    language = ["de"]
    app.refreshStatus()
    app.language.refresh()
    draw("general-waiting") {
        app.message = "Another app already uses this file, so the change was not saved. Try again in a moment."
    }
    app.message = nil

    for (name, access, monitoring) in [("permissions-granted", AccessibilityAccess.all, true),
                                       ("permissions-missing", .none, false), ("permissions-some", .someApps, false)] {
        window.showOverview()
        inputMonitoring = monitoring
        window.choose(.permissions)
        draw(name) {
            app.showForRender {
                $0.accessibility = access
                $0.accessibilityGranted = access == .all
            }
        }
    }
    window.windowClosed()
    return 0
}
