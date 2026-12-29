import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR`: the main window (#180) with made-up rules, at its default and smallest size, the editor
/// with a long rule, nothing selected, nothing found, the waiting list and the appearance picker. Not part of the checks.
@MainActor
func renderMainWindow(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let editor = app.editor
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }
    let updater = UpdaterModel()
    let languageModel = LanguageModel()

    func draw(_ name: String, _ size: NSSize, @ViewBuilder _ view: () -> some View) {
        let content = view()
            .environmentObject(app)
            .environmentObject(editor)
            .environmentObject(editor.apps)
            .environmentObject(appearance)
            .environmentObject(updater)
            .environmentObject(languageModel)
            .environment(\.locale, Loc.locale)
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
        let file = "window-\(name)-\(language)\(dark ? "-dark" : "")"
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(file).png"))
            print("drawn \(file)")
        }
        window.contentView = nil
    }

    // Only the made-up rules: the rules of a first launch go.
    for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }

    func add(_ name: String, _ trigger: Trigger, _ actions: [Action], enabled: Bool = true, except: [String]? = nil) -> UUID {
        let rule = Rule(name: name, enabled: enabled, trigger: trigger, exceptApps: except, actions: actions)
        app.run(.upsertRule(rule: rule), quiet: true)
        return rule.id
    }

    // macOS's defaults open Mission Control with three fingers up: the swipe shows a conflict.
    let close = add("Quit the app", .trackpadTap(fingers: 4, zone: .upper),
                    [.sendShortcut(combo: KeyCombo(key: "s", modifiers: [.cmd])), .quitFrontApp], except: ["com.apple.finder"])
    _ = add("Show all windows", .trackpadSwipe(fingers: 3, direction: .up), [.system(command: .missionControl)])
    _ = add("Volume at the edge", .trackpadEdgeSlide(edge: .left), [.adjustLevel(level: .volume)])
    _ = add("Window to the left", .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])),
            [.snapWindow(position: .leftHalf)])
    _ = add("Next layout", .modifierTap(key: .rightCommand), [.switchLayout(target: .next)])
    _ = add("Office address", .typed(";addr"), [.showHUD(text: "12 Main Street")], enabled: false)
    let long = Rule(name: "Morning setup of the writing desk", trigger: .trackpadRotate(fingers: 3, direction: .clockwise),
                    onlyInApps: ["com.apple.TextEdit", "com.apple.Safari", "com.apple.Terminal", "com.example.a-very-long-editor"],
                    actions: [.playMacro(macro: Macro(steps: [
                        .key(combo: KeyCombo(key: "n", modifiers: [.cmd]), app: "com.apple.TextEdit"), .pause(seconds: 1),
                        .key(combo: KeyCombo(key: "v", modifiers: [.cmd]), app: nil)])),
                              .setVariable(name: "navigation", value: "on"), .showHUD(text: "Ready to write")],
                    conditions: [RuleCondition(variable: "navigation", value: "off"),
                                 RuleCondition(variable: "focus mode", isNegated: true, value: "writing")])
    app.run(.upsertRule(rule: long), quiet: true)

    // One added from outside (waiting) and one that cannot be read.
    let rulesURL = harness.fake.root.appendingPathComponent("rules/default.json")
    let outside = [Rule(name: "Tidy the desktop", trigger: .doublePress("command"), actions: [.runShell(command: "echo made up")])]
    if let data = try? Data(contentsOf: rulesURL), var file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       let added = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(outside)) as? [Any] {
        let unknown: [String: Any] = ["id": UUID().uuidString, "name": "From a newer version", "trigger": ["teleport": [String: Any]()],
                                      "actions": [Any]()]
        file["rules"] = (file["rules"] as? [Any] ?? []) + added + [unknown]
        try? JSONSerialization.data(withJSONObject: file).write(to: rulesURL)
        app.run(.reloadConfig, quiet: true)
        harness.pump(0.3)
    }
    editor.refreshSystemGestures()
    app.message = nil

    let full = NSSize(width: 1230, height: 720), small = NSSize(width: MainWindow.minimumSize.width, height: MainWindow.minimumSize.height)
    func window(_ name: String, _ size: NSSize) {
        draw(name, size) { MainWindow(window: app.mainWindow) }
    }

    app.mainWindow.showRules()
    editor.selection = close
    editor.update(close) { $0.name = "Quit the app now" }
    window("rules", full)
    window("rules-small", small)
    editor.discardChanges(close)
    editor.selection = long.id
    window("long", full)
    window("long-small", small)
    draw("long-tall", NSSize(width: 900, height: 1500)) { RuleDetailView(ruleID: long.id) }
    // The editor as narrow as it gets: the smallest window with the list at its default width.
    draw("long-narrow", NSSize(width: 395, height: 2400)) { RuleDetailView(ruleID: long.id) }
    editor.selection = nil
    window("nothing-selected", full)
    editor.selection = close
    editor.search = "qqqq"
    window("nothing-found", small)
    editor.clearFilter()
    editor.selectWaitingList()
    window("waiting", full)
    if let waiting = app.waitingRules.first {
        editor.selection = waiting.rule.id
        window("waiting-rule", small)
    }
    if let unreadable = app.unreadableRules.first {
        editor.unreadableSelection = unreadable.id
        window("unreadable", small)
    }
    draw("appearance", NSSize(width: 680, height: 620)) { GeneralTab() }
    return 0
}
