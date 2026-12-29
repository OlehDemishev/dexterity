import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR window`: the section Overview (#180) off screen, with made-up data: everything on, everything
/// off, many warnings, no access, the smallest window and a very wide one. Not part of the checks.
@MainActor
func renderOverview(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let overview = app.overview
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }
    let updater = UpdaterModel()
    let languageModel = LanguageModel()

    for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }
    func add(_ name: String, _ trigger: Trigger, _ actions: [Action]) {
        app.run(.upsertRule(rule: Rule(name: name, trigger: trigger, actions: actions)), quiet: true)
    }
    add("Show all windows", .trackpadSwipe(fingers: 3, direction: .up), [.system(command: .missionControl)])
    add("Volume at the edge", .trackpadEdgeSlide(edge: .left), [.adjustLevel(level: .volume)])
    add("Next layout", .modifierTap(key: .rightCommand), [.switchLayout(target: .next)])
    add("Window to the left", .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])), [.snapWindow(position: .leftHalf)])
    add("Window left again", .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])), [.hideFrontApp])
    app.run(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x39, toUsage: 0x29)]), quiet: true)
    for (abbreviation, name) in [(";addr", "Office address"), (";sig", "Signature with a rather long name that does not fit"), (";ty", "Thank you")] {
        app.run(.saveSnippet(snippet: Snippet(name: name, abbreviation: abbreviation, text: "made up")), quiet: true)
    }
    app.run(.saveSnippet(snippet: Snippet(name: "Date", abbreviation: ";d", text: "made up")), quiet: true)
    for id in ["layouts", "keepawake", "macload", "quickactions"] { app.run(.setModuleEnabled(moduleID: id, enabled: true), quiet: true) }
    app.layoutSettings.load()
    app.layoutSettings.change {
        $0.remember = true
        $0.labelPlace = .pointer
    }
    app.keepAwake.hold(.hour)
    app.keepAwake.change { $0 = KeepAwakeSettings(whileOnPower: true, whileExternalDisplay: true) }
    app.quitProtection.change { $0.quit = .hold }
    app.message = nil
    harness.pump(0.3)

    let snapshot = MacSnapshot(processor: 12, memoryUsed: 10_093_000_000, memoryTotal: 16 << 30, pressure: .normal, swapUsed: 0,
                               graphics: 7, diskFree: 112_000_000_000, diskTotal: 494_000_000_000, received: 1_250_000, sent: 32_000,
                               battery: nil)
    func modules(enabled: Bool, access: Bool = true) -> [ModuleInfo] {
        EngineForChecks.realModules.map { real in
            let blocked = !access && ["trackpad", "keyboard", "windows"].contains(real.id)
            return ModuleInfo(id: real.id, title: real.title, enabled: enabled, running: enabled && !blocked,
                              missingPermissions: blocked ? ["accessibility"] : [])
        }
    }

    func draw(_ name: String, _ size: NSSize, modules list: [ModuleInfo], status edit: @escaping (inout EngineStatus) -> Void = { _ in },
              load: Bool = true) {
        let content = MainWindow(window: app.mainWindow)
            .environmentObject(app)
            .environmentObject(app.editor)
            .environmentObject(app.editor.apps)
            .environmentObject(appearance)
            .environmentObject(updater)
            .environmentObject(languageModel)
            .environment(\.locale, Loc.locale)
        app.mainWindow.showOverview()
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
        app.showForRender({
            // Nothing of the picture before this one.
            $0.accessibilityGranted = true
            $0.paused = false
            $0.keyRemapProblem = nil
            $0.unreadableRules = []
            $0.waitingRules = 0
            $0.waitingSnippets = 0
            $0.trackpadDevices = 1
            $0.lastEvent = "3-finger swipe up → Show all windows"
            edit(&$0)
        }, modules: list)
        overview.setOpen(true)
        overview.setWatched(true)
        settle()
        // Last: the engine of the checks reads too, and would put its own reading over the made-up one.
        if load { app.macLoad.receive(MacLoadState(enabled: true, snapshot: snapshot, processes: [])) }
        host.layoutSubtreeIfNeeded()
        harness.pump(0.02)
        host.layoutSubtreeIfNeeded()
        guard let rep = pictureRep(size) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let file = "window-\(name)-\(language)\(dark ? "-dark" : "")"
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(file).png"))
            print("drawn \(file)")
        }
        window.contentView = nil
        overview.leave()
    }

    let full = NSSize(width: 1230, height: 720), small = NSSize(width: MainWindow.minimumSize.width, height: MainWindow.minimumSize.height)
    let on = modules(enabled: true)
    draw("overview", full, modules: on)
    draw("overview-tall", NSSize(width: 1230, height: 1150), modules: on)
    draw("overview-small", small, modules: on)
    draw("overview-small-tall", NSSize(width: small.width, height: 1500), modules: on)
    draw("overview-wide", NSSize(width: 1800, height: 900), modules: on)
    draw("overview-off", NSSize(width: 1230, height: 900), modules: modules(enabled: false), load: false)
    draw("overview-no-access", NSSize(width: 1230, height: 1150), modules: modules(enabled: true, access: false)) {
        $0.accessibilityGranted = false
        $0.trackpadDevices = 0
    }
    updater.showWaitingForRender()
    draw("overview-warnings", NSSize(width: 1230, height: 1150), modules: on) {
        $0.paused = true
        $0.keyRemapProblem = "Another app already changes a key that Dexterity is set to change, so it was left alone."
        $0.unreadableRules = ["Rule 5 “From a newer version”"]
        $0.waitingRules = 2
        $0.waitingSnippets = 3
    }
    return 0
}
