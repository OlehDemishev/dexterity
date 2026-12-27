import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR`: the menu in sections (#175) in its states, off screen on the engine of fakes. Not part of
/// the checks.
@MainActor
func renderMenu(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let updater = UpdaterModel()
    let model = app.keepAwake

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize = NSSize(width: MenuLook.size.width, height: MenuLook.size.height),
                       prepare: () -> Void = {}) {
        let content = view.environmentObject(app).environmentObject(updater).environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor)))
        // Never ordered in: only a place for the views to be laid out and drawn.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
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
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("menu-\(name)-\(language)\(dark ? "-dark" : "").png"))
            print("drawn menu-\(name)-\(language)\(dark ? "-dark" : "")")
        }
        window.contentView = nil
    }

    let modules = ["trackpad", "keyboard", "keepawake"].map {
        ModuleInfo(id: $0, title: $0, enabled: true, running: true, missingPermissions: [])
    }
    /// A status where nothing is wrong, with what the pictures show.
    func well(_ edit: (inout EngineStatus) -> Void = { _ in }) {
        app.showForRender({
            $0.accessibilityGranted = true
            $0.keyboardTapActive = true
            $0.trackpadDevices = 1
            $0.lastEvent = Loc.string("4-Finger Tap", comment: "") + "\n" + "Quit app"
            edit(&$0)
        }, modules: modules)
    }

    harness.fake.hasBattery = false
    model.setEnabled(true)
    app.message = nil

    draw("now-off", MenuView()) { well() }
    model.hold(.twoHours)
    draw("now-hand", MenuView()) { well() }
    draw("now-paused", MenuView()) { well { $0.paused = true } }
    model.release()
    model.hold(.untilOff)
    draw("now-until-off", MenuView()) { well() }
    model.release()
    harness.fake.runningApps = ["com.apple.TextEdit"]
    model.change { $0 = KeepAwakeSettings(whileApps: ["com.apple.TextEdit"]) }
    draw("now-app", MenuView()) { well() }
    model.change { $0 = KeepAwakeSettings() }
    harness.fake.runningApps = []

    app.run(.runActions(actions: [.toggleVariable(name: "navigation")]), quiet: true)
    harness.pump(0.3)
    app.message = nil
    draw("now-mode", MenuView()) { well() }

    updater.showWaitingForRender()
    draw("now-update", MenuView()) { well { $0.recordingTouches = true } }

    let wrong: (inout EngineStatus) -> Void = {
        $0.accessibilityGranted = false
        $0.keyboardTapActive = false
        $0.rulesHeldByGestureCheck = true
        $0.keyRemapProblem = Loc.format("Another app already remaps these keys, so Dexterity left them alone: %@", "⇪", comment: "")
        $0.configError = "rules/default.json: unexpected character at line 4"
        $0.unreadableRules = ["Rule 5 “From a newer version”"]
        $0.waitingRules = 2
        $0.waitingSnippets = 3
        $0.crashReportPending = true
    }
    app.message = "The file could not be saved."
    draw("now-wrong", MenuView()) { well(wrong) }
    // All of the rows, which scroll in the window.
    draw("attention-rows", VStack(spacing: 8) { NowAttention() }.padding(MenuLook.padding),
         NSSize(width: MenuLook.size.width - MenuLook.stripWidth, height: 900)) { well(wrong) }
    app.menu.section = .keyboard
    draw("keyboard", MenuView()) { well(wrong) }
    app.menu.section = .touches
    draw("touches", MenuView()) { well() }
    draw("touches-none", MenuView()) { well { $0.trackpadDevices = 0 } }
    app.message = nil
    app.menu.section = .now
    return 0
}
