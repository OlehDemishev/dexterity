import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The section Overview (#180): its tiles, its notices, who must choose Rules, what it reads and drops, and that the Mac's load
/// is read only while somebody can see it.
private func module(_ id: String, enabled: Bool = true) -> ModuleInfo {
    ModuleInfo(id: id, title: id, enabled: enabled, running: enabled, missingPermissions: [])
}

/// Says what a check wants of it without ever being ordered on screen.
private final class SeenWindow: NSWindow {
    var shown = false
    var small = false
    var covered = false
    override var isVisible: Bool { shown }
    override var isMiniaturized: Bool { small }
    override var occlusionState: NSWindow.OcclusionState { covered ? [] : [.visible] }
}

@MainActor
private func openOverview(_ h: Harness, watched: Bool = true) -> OverviewModel {
    let overview = h.app.overview
    h.app.mainWindow.showOverview()
    overview.setOpen(true)
    overview.setWatched(watched)
    h.pump(0.2)
    return overview
}

let overviewChecks: [Check] = [
    Check(name: "overview: every module of the engine has exactly one tile, an unknown one too") { h in
        // The modules the real engine makes; asked of nothing that runs.
        let real = EngineForChecks.realModules.map(\.id)
        // As many as the real engine makes: a module added there is added to this list too.
        let source = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Kit/Sources/DexterityEngine/Core/EngineDependencies.swift")
        let text = (try? String(contentsOf: source.standardized, encoding: .utf8)) ?? ""
        let block = text.components(separatedBy: "makeModules: { [").dropFirst().first?.components(separatedBy: "] },").first ?? ""
        let made = block.components(separatedBy: "Module(").count - 1
        h.expect(made == real.count, "the engine makes \(made) modules, \(real.count) are known here")
        let modules = (real + ["made-up"]).map { module($0) }
        let tiles = OverviewTile.list(modules: modules)
        for info in modules {
            h.expect(tiles.filter { $0.moduleID == info.id }.count == 1, "\(info.id) has not exactly one tile")
        }
        h.expect(tiles.last == .other("made-up"), "no plain tile for an unknown module")
        h.expect(OverviewTile.other("made-up").title(modules: modules) == "made-up", "the unknown module has no name")
        h.expect(tiles.filter { $0.moduleID == nil } == [.snippets, .protection, .shortcuts], "the tiles without a module")
        h.expect(Array(tiles.prefix(3)) == [.trackpad, .keyboard, .layouts], "the order")
        h.expect(!OverviewTile.list(modules: []).contains(.trackpad), "a tile of a module that is not there")
        h.expect(OverviewSection.columns(940 - 208 - 44) == 2 && OverviewSection.columns(1230 - 208 - 44) == 3
                 && OverviewSection.columns(1800) == 4, "columns at the smallest, the default and a very wide window")
    },
    Check(name: "overview: a switch of a tile really switches its module") { h in
        let overview = openOverview(h)
        for tile in OverviewTile.list(modules: h.app.modules) {
            guard let id = tile.moduleID else { continue }
            for on in [false, true, false] {
                overview.setEnabled(tile, on)
                h.expect(h.app.modules.first { $0.id == id }?.enabled == on, "\(id) is not \(on ? "on" : "off")")
            }
        }
        h.expect(h.app.message == nil, "an error: \(h.app.message ?? "")")
    },
    Check(name: "overview: the notices are the menu's warnings, with Pause first and the update last") { h in
        let warnings: [MenuWarning] = [.accessMissing, .keepAwakeRefused, .waitingRules(2), .message("m")]
        let list = OverviewNotice.list(paused: true, warnings: warnings, updateWaiting: true)
        h.expect(list == [.paused, .warning(.accessMissing), .warning(.waitingRules(2)), .warning(.message("m")), .update], "\(list)")
        h.expect(OverviewNotice.list(paused: false, warnings: [.keepAwakeRefused], updateWaiting: false).isEmpty, "an empty row")
        // Every warning but the Keep Awake one has something to say, in both places.
        let all: [MenuWarning] = [.gestureCheckHoldsRules, .accessMissing, .keyboardNeedsAccess, .keyRemaps("p"), .configError("c"),
                                  .unreadableRules(["u"]), .waitingRules(1), .waitingSnippets(1), .crashReport, .updatesFailed("f"),
                                  .message("m")]
        for warning in all {
            let content = warning.content(model: h.app)
            h.expect(content != nil && (content?.sentence ?? content?.overview) != nil, "\(warning) says nothing in Overview")
        }
        h.expect(MenuWarning.keepAwakeRefused.content(model: h.app) == nil, "said twice")
    },
    Check(name: "overview: whoever opens the window to show rules chooses Rules") { h in
        let window = h.app.mainWindow
        @MainActor func check(_ who: String, _ act: () -> Void) {
            window.showOverview()
            act()
            h.expect(window.section == .rules, "\(who) does not choose Rules")
        }
        var opened: [String] = []
        for warning in [MenuWarning.unreadableRules(["u"]), .waitingRules(1)] {
            check("the warning \(warning)") { warning.content(model: h.app)?.link?.follow { opened.append($0) } }
        }
        h.expect(opened == [MainWindow.id, MainWindow.id], "the window was not opened: \(opened)")
        check("the Shortcuts window") { h.app.shortcuts.select(rule: UUID()) }
        for why in [KeyElsewhere.severalRules, .waiting, .unreadable] {
            check("the Keyboard section (\(why))") { h.app.keyboard.showInRules(.elsewhere(why, rule: UUID())) }
        }
        check("the menu's and Settings' buttons and Show Rule") { window.showRules() }
        window.showOverview()
        h.expect(window.section == .overview, "Open Dexterity does not show Overview")
        h.app.keyboard.showInRules(.elsewhere(.tapHold))
        h.expect(window.section == .overview, "a key set up elsewhere took the window to Rules")
    },
    Check(name: "overview: leaving Rules ends a recording, and nothing of Rules works from Overview") { h in
        let window = h.app.mainWindow
        window.showRules()
        let rule = h.savedRule().id
        h.editor.startRecording(.trigger(ruleID: rule))
        h.expect(h.engineRecording, "nothing records")
        h.resetCommands()
        window.showOverview()
        h.expect(!h.engineRecording && h.editor.recording == nil, "the recording went on in Overview")
        openOverview(h).setEnabled(.windows, false)
        h.expect(h.count { if case .approveRules = $0 { return true } else { return false } } == 0, "something was approved")
        h.expect(h.starts == 0, "a recording began")
    },
    Check(name: "overview: what it reads is read once for a change, and dropped as it goes") { h in
        var reads: [Set<OverviewModel.Part>] = []
        let overview = h.app.overview
        overview.onRead = { reads.append($0) }
        h.expect(overview.snippets == nil && overview.conflicts == nil, "read before it is on screen")
        h.app.run(.saveSnippet(snippet: Snippet(name: "Address", abbreviation: ";addr", text: "12 Main Street")), quiet: true)
        h.savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.ctrl])))
        h.pump(0.2)
        h.expect(reads.isEmpty, "read while it is not on screen: \(reads)")
        _ = openOverview(h)
        h.expect(reads == [Set(OverviewModel.Part.allCases)], "not read once as it came: \(reads)")
        reads = []
        h.pump(0.5)
        h.expect(reads.isEmpty, "read without a change: \(reads)")
        h.expect(overview.snippets?.count == 1 && overview.snippets?.lines.first?.abbreviation == ";addr",
                 "snippets: \(String(describing: overview.snippets))")
        h.expect(overview.conflicts != nil && overview.keyboard != nil, "not read")
        h.app.run(.saveSnippet(snippet: Snippet(name: "Sign", abbreviation: ";sig", text: "Regards")), quiet: true)
        h.pump(0.2)
        h.expect(overview.snippets?.count == 2, "a new snippet is not seen")
        h.expect(reads == [[.snippets, .shortcuts]], "one change is not read once: \(reads)")
        reads = []
        h.app.mainWindow.showRules()
        h.expect(!overview.isOpen && overview.snippets == nil && overview.conflicts == nil && overview.keyboard == nil,
                 "kept after the section was left")
        overview.setOpen(true)
        h.expect(!overview.isOpen, "a view on its way out opened it again")
        h.app.run(.saveSnippet(snippet: Snippet(name: "Late", abbreviation: ";late", text: "Later")), quiet: true)
        h.pump(0.2)
        h.expect(reads.isEmpty, "read from another section: \(reads)")
    },
    Check(name: "overview: a waiting snippet is never shown") { h in
        let folder = h.fake.root
        let file = #"{"snippets":[{"id":"0F8FAD5B-D9CB-469F-A165-70867728950E","abbreviation":";evil","name":"Outside","text":"made up","enabled":true}]}"#
        try? file.write(to: folder.appendingPathComponent("snippets.json"), atomically: true, encoding: .utf8)
        h.app.run(.reloadConfig, quiet: true)
        let overview = openOverview(h)
        h.expect(overview.snippets?.count == 1, "not read: \(String(describing: overview.snippets))")
        h.expect(overview.snippets?.lines.isEmpty == true, "a waiting snippet is shown")
    },
    Check(name: "overview: the Keyboard tile says roles in the Keyboard section's words") { h in
        h.app.run(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x39, toUsage: 0x29)]), quiet: true)
        h.app.run(.upsertRule(rule: Rule(name: "Next", trigger: .modifierTap(key: .rightCommand),
                                         actions: [.switchLayout(target: .next)])), quiet: true)
        let overview = openOverview(h)
        let keyboard = overview.keyboard
        h.expect(keyboard?.count == 2, "keys: \(String(describing: keyboard))")
        h.expect(keyboard?.lines.map(\.role).contains(keyRoleText(.role(.language))) == true, "the language is not said")
        h.expect(keyboard?.lines.map(\.role).contains(keyRoleText(.role(.otherKey(0x29)))) == true, "the remap is not said")
    },
    Check(name: "overview: the trackpad lights an edge only for an edge slide that is on") { h in
        for rule in h.app.rules { h.app.run(.deleteRule(id: rule.id), quiet: true) }
        let overview = openOverview(h)
        h.expect(overview.trackpad == OverviewModel.Trackpad(), "something without rules: \(overview.trackpad)")
        let slide = Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume)])
        h.app.run(.upsertRule(rule: slide), quiet: true)
        h.pump(0.2)
        h.expect(overview.trackpad == OverviewModel.Trackpad(rules: 1, leftEdge: false, rightEdge: true, rightLevel: .volume),
                 "\(overview.trackpad)")
        h.app.run(.setRuleEnabled(id: slide.id, enabled: false), quiet: true)
        h.pump(0.2)
        h.expect(overview.trackpad == OverviewModel.Trackpad(), "a rule that is off counts: \(overview.trackpad)")
        // Two rules of one edge: the sign is the one of the rule for every app, as in the section Trackpad.
        let everywhere = Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .volume)])
        let inOne = Rule(name: "Brightness", trigger: .trackpadEdgeSlide(edge: .left), onlyInApps: ["com.example.editor"],
                         actions: [.adjustLevel(level: .brightness)])
        for rule in [everywhere, inOne] { h.app.run(.upsertRule(rule: rule), quiet: true) }
        h.pump(0.2)
        h.expect(overview.trackpad.leftLevel == .volume, "another sign than in the section Trackpad: \(overview.trackpad)")
    },
    Check(name: "overview: the protection's switches write the settings and remember how it was") { h in
        let overview = openOverview(h)
        overview.setProtection(.quit, true)
        h.expect(overview.protectionMode(.quit) == .hold && overview.protectionMode(.close) == .off, "not on")
        h.app.quitProtection.change { $0.close = .pressTwice }
        overview.setProtection(.close, false)
        h.expect(overview.protectionMode(.close) == .off, "not off")
        overview.setProtection(.close, true)
        h.expect(overview.protectionMode(.close) == .pressTwice, "the way it was is lost")
        h.expect(h.app.message == nil, "an error: \(h.app.message ?? "")")
    },
    Check(name: "overview: the Mac's load is read only while somebody can see it") { h in
        let load = h.app.macLoad
        load.setEnabled(true)
        let overview = openOverview(h)
        h.expect(load.viewers == [.overview] && h.fake.macLoadDelay == 2, "not read with the section on screen")
        h.pump(0.3)
        h.expect(overview.load?.snapshot != nil, "no numbers")
        // The app goes inactive: the last numbers stay.
        overview.setWatched(false)
        h.pump(0.3)
        h.expect(h.fake.macLoadDelay == nil && overview.load?.snapshot != nil, "read while inactive, or the numbers are gone")
        // The menu meanwhile.
        load.sectionVisible(true)
        overview.setWatched(true)
        load.sectionVisible(false)
        h.expect(h.fake.macLoadDelay == 2, "the menu's going stopped the reading")
        load.sectionVisible(true)
        overview.setWatched(false)
        h.expect(h.fake.macLoadDelay == 2, "the Overview's going stopped the menu's reading")
        load.sectionVisible(false)
        h.expect(h.fake.macLoadDelay == nil, "still reading")
        // Another section.
        overview.setWatched(true)
        h.app.mainWindow.showRules()
        h.expect(load.viewers.isEmpty && h.fake.macLoadDelay == nil && overview.load == nil, "read from another section")
        // Module off.
        _ = openOverview(h)
        overview.setEnabled(.macLoad, false)
        h.pump(0.3)
        h.expect(h.fake.macLoadDelay == nil && overview.load == nil, "read while off")
    },
    Check(name: "overview: closed, minimized, covered or inactive it is not watched") { h in
        let window = SeenWindow(contentRect: NSRect(x: -20000, y: -20000, width: 100, height: 100), styleMask: [.titled, .miniaturizable],
                                backing: .buffered, defer: true)
        var active = true
        var open = false
        var watched = false
        // So long an interval that only the notifications can tell.
        let openTracker = VisibilityTracker(interval: 60, sees: OverviewPresence.open) { open = $0 }
        let watchTracker = VisibilityTracker(interval: 60, sees: OverviewPresence.watched(appActive: { active })) { watched = $0 }
        openTracker.attach(window)
        watchTracker.attach(window)
        @MainActor func after(_ name: Notification.Name, _ what: String, _ expectedOpen: Bool, _ expectedWatched: Bool) {
            let ofApp = name == NSApplication.didBecomeActiveNotification || name == NSApplication.didResignActiveNotification
            NotificationCenter.default.post(name: name, object: ofApp ? NSApplication.shared : window)
            h.pump(0.02)
            h.expect(open == expectedOpen && watched == expectedWatched, "\(what): open \(open), watched \(watched)")
        }
        h.expect(!open && !watched, "not yet shown, and seen")
        window.shown = true
        after(NSWindow.didBecomeKeyNotification, "shown", true, true)
        active = false
        after(NSApplication.didResignActiveNotification, "inactive", true, false)
        active = true
        after(NSApplication.didBecomeActiveNotification, "active again", true, true)
        window.covered = true
        after(NSWindow.didChangeOcclusionStateNotification, "covered", true, false)
        window.covered = false
        after(NSWindow.didChangeOcclusionStateNotification, "not covered any more", true, true)
        window.small = true
        after(NSWindow.didMiniaturizeNotification, "minimized", false, false)
        window.small = false
        after(NSWindow.didDeminiaturizeNotification, "back", true, true)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        h.pump(0.02)
        h.expect(!open && !watched, "a closed window is still looked at")
        openTracker.attach(nil)
        watchTracker.attach(nil)
    },
    Check(name: "overview: 3,000 rules and 5,000 snippets are read quickly") { h in
        var snippets: [Snippet] = []
        for index in 0..<5_000 { snippets.append(Snippet(name: "Snippet \(index)", abbreviation: ";s\(index)", text: "made up \(index)")) }
        h.app.run(.importSnippets(snippets: snippets), quiet: true)
        let file = h.fake.root.appendingPathComponent("rules/default.json")
        var rules: [Rule] = []
        let keys = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]
        let modifiers: [[KeyModifier]] = [[.ctrl], [.opt], [.cmd, .ctrl], [.cmd, .opt]]
        for index in 0..<3_000 {
            let combo = KeyCombo(key: keys[index % keys.count], modifiers: modifiers[index % modifiers.count])
            rules.append(Rule(name: "Rule \(index)", trigger: .keyboardShortcut(combo: combo), onlyInApps: ["com.example.\(index)"],
                              actions: [.hideFrontApp]))
        }
        if let data = try? Data(contentsOf: file), var whole = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let added = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(rules)) as? [Any] {
            whole["rules"] = added
            try? JSONSerialization.data(withJSONObject: whole).write(to: file)
            h.app.run(.reloadConfig, quiet: true)
        }
        h.expect(h.app.rules.count == 3_000, "rules: \(h.app.rules.count)")
        h.pump(0.3)
        @MainActor func time(_ what: String, _ work: () -> Void) {
            let start = DispatchTime.now().uptimeNanoseconds
            work()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            print("     measured \(what): \(String(format: "%.1f", ms)) ms")
            // Wide: a debug build on a busy or slow Mac. It is there for work that grows with the square of the list.
            h.expect(ms < 10_000, "\(what) takes \(ms) ms")
        }
        let engine = h.app.engine
        time("listShortcuts") { _ = engine.execute(.listShortcuts, from: .ui) }
        time("listSnippets") { _ = engine.execute(.listSnippets, from: .ui) }
        time("the Overview coming on screen") {
            h.app.mainWindow.showOverview()
            h.app.overview.setOpen(true)
        }
        h.expect(h.app.overview.snippets?.count == 5_000, "snippets: \(h.app.overview.snippets?.count ?? -1)")
    }
]
