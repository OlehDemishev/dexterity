import AppKit
import SwiftUI
import DexterityCore

/// Part of `AppCheck --render DIR`: the card of "Quick actions" (#172), alone and in the menu, its failures, the section System
/// and the question about the Trash, off screen. Not part of the checks.
@MainActor
func renderQuickActions(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let updater = UpdaterModel()
    let model = app.quickActions

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize) {
        let content = view.environmentObject(app).environmentObject(updater).environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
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

    // The width of the card in the menu: the window less its strip.
    let width = MenuLook.size.width - MenuLook.stripWidth - 1
    let card = { QuickActionsCard(model: model).padding(.horizontal, MenuLook.padding).padding(.vertical, 8) }
    model.setEnabled(true)
    draw("quickactions-card", card(), NSSize(width: width, height: 170))
    model.perform(.darkMode)
    draw("quickactions-card-running", card(), NSSize(width: width, height: 170))
    harness.fake.answerQuickScript(QuickScriptRun(status: 1, errorOutput: "(-1743)"))
    harness.pump(0.3)
    model.load()
    draw("quickactions-card-refused", card(), NSSize(width: width, height: 290))
    harness.fake.setVolumes(["Backup of everything", "USB"].map {
        MountedVolume(path: "/Volumes/" + $0, name: $0, isEjectable: true, devices: [$0])
    }, inUse: ["/Volumes/Backup of everything", "/Volumes/USB"])
    model.perform(.ejectDisks)
    harness.pump(0.5)
    model.load()
    draw("quickactions-card-inuse", card(), NSSize(width: width, height: 250))
    model.dismissNotice()

    app.showForRender({
        $0.accessibilityGranted = true
        $0.keyboardTapActive = true
    }, modules: ["trackpad", "keyboard", "quickactions"].map {
        ModuleInfo(id: $0, title: $0, enabled: true, running: true, missingPermissions: [])
    })
    app.menu.section = .now
    draw("quickactions-menu", MenuView(), NSSize(width: MenuLook.size.width, height: MenuLook.size.height))
    draw("quickactions-settings", Form { QuickActionsSettingsSections(model: model) }.formStyle(.grouped), NSSize(width: 680, height: 420))
    let question = TrashQuestionView(cancel: {}, empty: {})
    let host = NSHostingView(rootView: question.environment(\.locale, Loc.locale))
    draw("quickactions-question", question, host.fittingSize)
    return 0
}
