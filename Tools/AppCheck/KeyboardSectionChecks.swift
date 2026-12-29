import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

private let rightCommand: UInt32 = 0xE7

/// The section Keyboard of the main window (#180, ADR-0064): its pages, when its models are alive and read, what leaving it ends,
/// and the ways in.
private extension Harness {
    var section: KeyboardSectionModel { app.keyboardSection }

    /// The page Keys' model, without the first-run rules, and its opens and closes counted from here.
    func keyboardModel(_ changes: @escaping (Bool) -> Void = { _ in }) -> KeyboardWindowModel {
        let model = openKeyboard()
        model.close()
        model.onOpenChange = changes
        return model
    }

    /// Selects a key and begins an action for it, with one action of the given kind.
    func actionDraft(_ model: KeyboardWindowModel, _ kind: ActionKind) -> (rule: UUID, action: UUID)? {
        model.selection = rightCommand
        model.choose(.action)
        add(model, kind, nil)
        guard let rule = model.actionDraft, let action = model.editor.draft(rule)?.actions.last?.id else {
            expect(false, "no draft")
            return nil
        }
        return (rule, action)
    }
}

/// The ways an end of the page or the section comes, each followed by a way back.
@MainActor private func ends(_ h: Harness) -> [(String, () -> Void, () -> Void)] {
    let window = h.app.mainWindow
    let back: () -> Void = { window.windowOpened(); window.showKeyboard(.keys) }
    return [
        ("leaving the section", { _ = window.choose(.overview) }, back),
        ("changing the page", { h.section.choose(.timing) }, back),
        ("closing the window", { window.windowClosed() }, back)
    ]
}

let keyboardSectionChecks: [Check] = [
    Check(name: "keyboard section: the pages, their order, and which page has a setting or a remap problem") { h in
        h.expect(KeyboardPage.allCases == [.keys, .hyper, .timing, .layouts, .protection], "pages: \(KeyboardPage.allCases)")
        h.expect(Set(KeyboardPage.allCases.map(\.title)).count == KeyboardPage.allCases.count, "two pages with one name")
        h.expect(h.section.page == .keys, "the section does not begin with Keys")
        h.expect(KeyboardPage.holding(.hyperSuper) == .hyper && KeyboardPage.holding(.tapHold) == .timing
                     && KeyboardPage.holding(.layer) == .timing, "a setting is on another page")
        var hyperSuper = HyperSuperSettings(), layers = LayerSettings()
        h.expect(!KeyboardPage.allCases.contains { $0.showsRemapProblem(hyperSuper, layers) }, "a problem where nothing remaps")
        hyperSuper.super.enabled = true
        layers.layers = [Layer(key: "capslock", tap: .nothing, remaps: [LayerRemap(from: "h", to: "left")])]
        h.expect(KeyboardPage.allCases.filter { $0.showsRemapProblem(hyperSuper, layers) } == [.hyper, .timing],
                 "the problem is not where Hyper and the layer on Caps Lock are")
    },
    Check(name: "keyboard section: choose, leave, close and reopen open and close the model once each") { h in
        var changes: [Bool] = []
        _ = h.keyboardModel { changes.append($0) }
        let window = h.app.mainWindow
        window.showKeyboard(.keys)
        h.expect(changes.isEmpty, "opened with the window closed")
        window.windowOpened()
        window.windowOpened()
        h.expect(changes == [true], "the window opened: \(changes)")
        window.showKeyboard(.hyper)
        window.showKeyboard(.keys)
        h.expect(changes == [true, false, true], "to another page and back: \(changes)")
        changes = [true]
        _ = window.choose(.keyboard)
        h.expect(changes == [true], "the same section again: \(changes)")
        _ = window.choose(.rules)
        _ = window.choose(.overview)
        h.expect(changes == [true, false], "left: \(changes)")
        _ = window.choose(.keyboard)
        window.windowClosed()
        window.windowClosed()
        h.expect(changes == [true, false, true, false], "closed: \(changes)")
        window.windowOpened()
        h.expect(changes == [true, false, true, false, true], "reopened: \(changes)")
        window.windowClosed()
    },
    Check(name: "keyboard section: the real window's opening and closing reach it") { h in
        var changes: [Bool] = []
        let model = h.keyboardModel { changes.append($0) }
        h.app.mainWindow.showKeyboard(.keys)
        let window = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: 940, height: 540), styleMask: [.titled, .closable],
                                backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        h.app.mainWindow.attachWindow(window)
        h.expect(changes.isEmpty, "opened before it is on screen")
        // An offscreen window says nothing about being ordered in: the check says what macOS says for a window that is shown.
        @MainActor func show() {
            window.orderBack(nil)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
            h.pump(0.3)
        }
        show()
        h.expect(changes == [true] && model.editor.window === window && h.app.editor.window === window, "not opened: \(changes)")
        window.close()
        h.pump(0.2)
        h.expect(changes == [true, false], "not closed: \(changes)")
        show()
        h.expect(changes == [true, false, true], "not opened again: \(changes)")
        window.close()
    },
    Check(name: "keyboard section: a trigger recording ends on leaving the section, the page or the window") { h in
        let model = h.keyboardModel()
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showKeyboard(.keys)
        guard let draft = h.actionDraft(model, .sendShortcut) else { return }
        for (what, end, back) in ends(h) {
            model.editor.startRecording(.keys(ruleID: draft.rule, actionID: draft.action))
            h.expect(h.engineRecording, "\(what): nothing records")
            end()
            h.expect(!h.engineRecording && model.editor.recording == nil, "\(what): the recording goes on")
            back()
            h.expect(model.isUnsaved(rightCommand) && model.actionDraft == draft.rule, "\(what): the unsaved action is gone")
        }
    },
    Check(name: "keyboard section: a macro recording ends on leaving the section, the page or the window") { h in
        let model = h.keyboardModel()
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showKeyboard(.keys)
        guard let draft = h.actionDraft(model, .playMacro) else { return }
        for (what, end, back) in ends(h) {
            model.editor.startMacroRecording(ruleID: draft.rule, actionID: draft.action)
            h.expect(model.editor.macroRecording != nil, "\(what): nothing records: \(model.editor.macroRecordingRefusal?.message ?? "")")
            end()
            h.expect(model.editor.macroRecording == nil && model.editor.macroReview == nil, "\(what): the recording goes on")
            h.pump(0.1)
            back()
            h.expect(model.actionDraft == draft.rule, "\(what): the draft is gone")
        }
    },
    Check(name: "keyboard section: a recording ends when the app goes to the back or Key Remaps opens") { h in
        let model = h.keyboardModel()
        let window = h.app.mainWindow
        window.windowOpened()
        window.showKeyboard(.keys)
        guard let draft = h.actionDraft(model, .sendShortcut) else { return }
        let target = RuleEditorSession.RecordingTarget.keys(ruleID: draft.rule, actionID: draft.action)
        model.editor.startRecording(target)
        h.expect(h.engineRecording, "nothing records")
        window.windowActivityChanged(active: false)
        h.pump(0.8)
        h.expect(!h.engineRecording && model.editor.recording == nil, "it goes on in another app")
        window.windowActivityChanged(active: true)
        model.editor.startRecording(target)
        h.expect(h.engineRecording, "nothing records the second time")
        model.showingRemaps = true
        h.expect(!h.engineRecording && model.editor.recording == nil, "it goes on under Key Remaps")
        model.showingRemaps = false
        h.expect(model.actionDraft == draft.rule, "the draft is gone")
    },
    Check(name: "keyboard section: the question and the Key Remaps sheet go with the page") { h in
        let model = h.keyboardModel()
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showKeyboard(.keys)
        guard h.actionDraft(model, .hideFrontApp) != nil else { return }
        for (what, end, back) in ends(h) {
            model.choose(.asUsual)
            model.showingRemaps = true
            h.expect(model.confirmation != nil, "\(what): no question")
            end()
            h.expect(model.confirmation == nil && !model.showingRemaps, "\(what): still asking")
            back()
            h.expect(model.isUnsaved(rightCommand) && model.confirmation == nil, "\(what): the unsaved action is gone")
        }
    },
    Check(name: "keyboard section: the two editors share a window and neither acts for the other") { h in
        let model = h.keyboardModel()
        let rule = h.savedRule().id
        let window = h.app.mainWindow
        window.windowOpened()
        h.editor.update(rule) { $0.name = "Unsaved in Rules" }
        window.showRules()
        h.editor.startRecording(.trigger(ruleID: rule))
        window.showKeyboard(.keys)
        h.expect(!h.engineRecording && h.editor.recording == nil, "the Rules recording goes on in Keyboard")
        guard let draft = h.actionDraft(model, .sendShortcut) else { return }
        model.editor.startRecording(.keys(ruleID: draft.rule, actionID: draft.action))
        h.expect(h.engineRecording && model.editor.recording != nil, "not recording")
        // The window comes to the front: both editors hear it, the recording is the keyboard's.
        window.windowActivityChanged(active: true)
        h.expect(model.editor.recording != nil && h.editor.recording == nil, "the recording moved")
        h.press(KeyCombo(key: "k", modifiers: [.cmd]))
        h.pump(0.2)
        h.expect(h.editor.draft(rule)?.trigger == h.app.rules.first { $0.id == rule }?.trigger
                     && h.editor.draft(rule)?.actions.first?.action == .hideFrontApp, "the Rules draft got the key")
        h.expect(model.isUnsaved(rightCommand) && model.editor.draft(draft.rule)?.actions.first?.action
                     == .sendShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd])), "the key did not arrive")
        model.editor.startRecording(.keys(ruleID: draft.rule, actionID: draft.action))
        h.resetCommands()
        h.section.choose(.hyper)
        _ = window.choose(.overview)
        h.expect(h.count { if case .cancelShapeRecording = $0 { return true } else { return false } } == 0,
                 "leaving Keyboard cancelled a shape recording of Rules")
        h.expect(h.editor.draft(rule)?.name == "Unsaved in Rules", "the Rules draft changed")
        window.showRules()
        h.expect(model.editor.recording == nil && !h.engineRecording, "something records")
    },
    Check(name: "keyboard section: nothing is read while it is away, and a page reads only its own") { h in
        _ = h.keyboardModel()
        var reads: [KeyboardPage] = []
        h.section.onRead = { reads.append($0) }
        let window = h.app.mainWindow
        window.showKeyboard(.layouts)
        window.windowActivityChanged(active: true)
        h.section.choose(.protection)
        h.expect(reads.isEmpty, "read with the window closed: \(reads)")
        window.windowOpened()
        h.expect(reads == [.protection], "as it came: \(reads)")
        for page in KeyboardPage.allCases where page != .protection {
            reads = []
            h.section.choose(page)
            h.expect(reads == [page], "\(page): \(reads)")
            reads = []
            window.windowActivityChanged(active: false)
            h.expect(reads.isEmpty, "\(page): read as the window went back")
            window.windowActivityChanged(active: true)
            h.expect(reads == [page], "\(page): came to the front: \(reads)")
        }
        _ = window.choose(.overview)
        reads = []
        window.windowActivityChanged(active: true)
        h.app.run(.saveKeyRemaps(remaps: []), quiet: true)
        h.pump(0.2)
        h.expect(reads.isEmpty, "read from another section: \(reads)")
        // The model of the page Keys follows the lists only with its page on screen.
        for away in [{ _ = window.choose(.overview) }, { window.showKeyboard(.hyper) }, { window.windowClosed() }] {
            window.windowOpened()
            window.showKeyboard(.keys)
            h.app.run(.saveKeyRemaps(remaps: []), quiet: true)
            h.pump(0.1)
            h.expect(h.app.keyboard.listedKeys.isEmpty, "a key is changed: \(h.app.keyboard.listedKeys)")
            away()
            h.app.run(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x04, toUsage: 0x29)]), quiet: true)
            h.pump(0.1)
            h.expect(h.app.keyboard.listedKeys.isEmpty, "the page Keys read while it was away")
            window.windowOpened()
            window.showKeyboard(.keys)
            h.expect(h.app.keyboard.listedKeys == [0x04], "not read on return: \(h.app.keyboard.listedKeys)")
        }
    },
    Check(name: "keyboard section: each way in lands on its section and page") { h in
        _ = h.keyboardModel()
        let window = h.app.mainWindow
        h.expect(MainSection.keyboard.destination == .here(.keyboard), "the sidebar's entry leads elsewhere")
        h.expect(OverviewTile.keyboard.destination == .here(.keyboard, .keys)
                     && OverviewTile.layouts.destination == .here(.keyboard, .layouts)
                     && OverviewTile.protection.destination == .here(.keyboard, .protection)
                     && OverviewTile.windows.destination == .here(.rules), "a tile leads elsewhere")
        for tile in [OverviewTile.protection, .keyboard, .layouts] {
            window.showOverview()
            guard let destination = tile.destination else { return h.expect(false, "no destination") }
            h.expect(window.follow(destination) == nil && window.section == .keyboard, "\(tile) does not open the section")
            h.expect(h.section.page == (tile == .keyboard ? .keys : tile == .layouts ? .layouts : .protection),
                     "\(tile): page \(h.section.page)")
        }
        window.showOverview()
        h.expect(window.follow(.here(.rules)) == nil && window.section == .rules, "the Windows tile")
        h.expect(window.choose(.keyboard) == nil && window.section == .keyboard, "the sidebar")
        for (why, page) in [(KeyElsewhere.hyperSuper, KeyboardPage.hyper), (.tapHold, .timing), (.layer, .timing)] {
            window.showKeyboard(.keys)
            h.app.keyboard.showSetting(why)
            h.expect(window.section == .keyboard && h.section.page == page, "Show Setting for \(why): \(h.section.page)")
        }
        h.app.keyboard.showInRules(.elsewhere(.severalRules, rule: UUID()))
        h.expect(window.section == .rules, "Show in Rules")
        // The menu's row, pressed as VoiceOver presses it.
        window.showOverview()
        h.section.choose(.timing)
        let view = KeyboardSection().environmentObject(h.app).frame(width: 300, height: 320)
        let host = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 320), styleMask: [.titled],
                              backing: .buffered, defer: false)
        host.alphaValue = 0
        host.contentView = NSHostingView(rootView: view)
        host.orderBack(nil)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        h.pump(0.5)
        let row = accessibilityElements(host).first {
            ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil)?.hasPrefix("Keyboard…") == true
        }
        h.expect(row != nil, "no row in the menu")
        _ = row?.accessibilityPerformPress?()
        h.pump(0.3)
        h.expect(window.section == .keyboard && h.section.page == .keys, "the menu: \(window.section) \(h.section.page)")
        host.orderOut(nil)
        host.contentView = nil
    },
    Check(name: "keyboard section: in the smallest window Save, the key's name and its choices are in sight") { h in
        let model = h.keyboardModel()
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showKeyboard(.keys)
        // Many changed keys: they must not push the chosen key out of sight.
        h.app.run(.saveKeyRemaps(remaps: (0x04...0x0F).map { KeyRemap(fromUsage: $0, toUsage: 0x29) }), quiet: true)
        h.pump()
        model.selection = rightCommand
        model.choose(.action)
        for number in 1...3 { h.add(model, .runShell, "echo \(number)") }
        let size = MainWindow.minimumSize
        let view = MainWindow(window: h.app.mainWindow)
            .environmentObject(h.app).environmentObject(h.editor).environmentObject(h.editor.apps)
            .frame(width: size.width, height: size.height)
        let window = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        h.pump(0.8)
        let all = accessibilityElements(window)
        @MainActor func inSight(_ what: String, text: Bool = false, _ matches: (String) -> Bool) {
            let found = all.first { element in
                // The drawing has a button with the key's name too.
                if text, (element.accessibilityRole?() ?? nil) == .button { return false }
                let label = (element.accessibilityLabel?() ?? nil) ?? ""
                let object = element as? NSObject
                let value = object?.responds(to: NSSelectorFromString("accessibilityValue")) == true
                    ? object?.value(forKey: "accessibilityValue") as? String ?? "" : ""
                return matches(label) || matches(value)
            }
            let frame = found?.accessibilityFrame?() ?? .zero
            h.expect(!frame.isEmpty && window.frame.contains(frame), "\(what) is out of sight: \(frame) in \(window.frame)")
        }
        inSight("Save") { $0 == "Save" }
        inSight("Discard") { $0 == "Discard" }
        inSight("the name of the key", text: true) { $0 == KeyNames.name(of: rightCommand) && !$0.isEmpty }
        inSight("the first choice") { $0.hasPrefix("As usual") }
        inSight("the second choice") { $0.hasPrefix("Switches the language") }
        h.app.mainWindow.windowClosed()
        window.orderOut(nil)
        window.contentView = nil
    },
    Check(name: "keyboard section: in the smallest window a click on a choice brings what it opens into sight") { h in
        let model = h.keyboardModel()
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showKeyboard(.keys)
        // With a list of changed keys there is less room under the drawing.
        h.app.run(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x04, toUsage: 0x29)]), quiet: true)
        h.pump()
        model.selection = rightCommand
        let size = MainWindow.minimumSize
        let view = MainWindow(window: h.app.mainWindow)
            .environmentObject(h.app).environmentObject(h.editor).environmentObject(h.editor.apps)
            .frame(width: size.width, height: size.height)
        let window = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        h.pump(0.8)
        let choice = accessibilityElements(window).first {
            ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil)?.hasPrefix("Runs an action") == true
        }
        h.expect(choice != nil, "the choice is not there")
        _ = choice?.accessibilityPerformPress?()
        h.pump(0.5)
        h.expect(model.choice == .action, "not chosen")
        // Whole above the footer, whose edge is 12 points over Save.
        let add = shownButton("Add Action…", in: window)?.accessibilityFrame?() ?? .zero
        let save = shownButton("Save", in: window)?.accessibilityFrame?() ?? .zero
        h.expect(!add.isEmpty && !save.isEmpty && add.minY >= save.maxY + 12, "Add Action is under the footer: \(add), Save \(save)")
        h.app.mainWindow.windowClosed()
        window.orderOut(nil)
        window.contentView = nil
    }
]
