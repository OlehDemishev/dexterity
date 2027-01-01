import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The sections System, General and Permissions of the main window (#180, ADR-0064): the ways in, what is read while each is on
/// screen, what their buttons do, and the question before a restart. The Mac is made up: no pane is opened, no login item,
/// language or appearance changed, no notification posted, nothing quit.
@MainActor
private final class MadeUpMac {
    var inputMonitoring = false
    var inputMonitoringAsked = 0
    var requests = 0
    var panes: [Permission] = []
    var loginPanes = 0
    var restarts = 0
    var language: [String]?
    let notifications = CountedNotifications()

    var system: AppSystem {
        AppSystem(inputMonitoringGranted: { [unowned self] in
                      inputMonitoringAsked += 1
                      return inputMonitoring
                  },
                  requestInputMonitoring: { [unowned self] in requests += 1 },
                  openPrivacySettings: { [unowned self] in panes.append($0) },
                  openLoginItemsSettings: { [unowned self] in loginPanes += 1 },
                  language: LanguageStore(stored: { [unowned self] in language }, global: { ["en"] },
                                          write: { [unowned self] in language = $0 }),
                  restart: { [unowned self] _ in restarts += 1 })
    }
}

private final class CountedNotifications: NotificationSending {
    var answer = NotificationPermission.allowed
    private(set) var reads = 0

    func permission(_ done: @escaping (NotificationPermission) -> Void) {
        reads += 1
        done(answer)
    }
    func request(_ done: @escaping (NotificationPermission) -> Void) { done(answer) }
    func send(id: String, title: String, body: String) {}
}

/// Runs `body` on a harness with a made-up Mac; what it finds is the check's.
@MainActor private func withMac(_ outer: Harness, _ body: (Harness, MadeUpMac) -> Void) {
    let mac = MadeUpMac()
    let h = Harness(notifications: mac.notifications, system: mac.system)
    defer {
        for problem in h.finish() { outer.expect(false, problem) }
        h.tearDown()
    }
    body(h, mac)
}

private extension Harness {
    var window: MainWindowModel { app.mainWindow }

    /// A view off screen, as accessibility sees it. Never on screen.
    func placed(_ view: some View, _ size: CGSize) -> FreeWindow {
        let content = view.environmentObject(app).environmentObject(editor).environmentObject(editor.apps)
            .environmentObject(UpdaterModel())
            .environmentObject(AppearanceModel(defaults: UserDefaults(suiteName: "app.dexterity.appcheck.render")!) { _ in })
            .frame(width: size.width, height: size.height)
        let window = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: content)
        window.orderBack(nil)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        pump(0.6)
        return window
    }

    /// The main window, tall enough for a whole page.
    func placedMain() -> FreeWindow { placed(MainWindow(window: app.mainWindow), CGSize(width: 1230, height: 1400)) }

    func discard(_ window: FreeWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.orderOut(nil)
        window.contentView = nil
    }

    func buttons(_ label: String, in window: NSWindow) -> [AnyObject] {
        accessibilityElements(window).filter {
            ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil) == label
        }
    }

    /// The `index`th button with this label, from the top.
    func press(_ label: String, in window: NSWindow, index: Int = 0) {
        let found = buttons(label, in: window)
        expect(found.count > index, "no button \(label) number \(index)")
        if found.count > index { _ = found[index].accessibilityPerformPress?() }
        pump(0.3)
    }
}

/// The texts of an element and of what is in it.
@MainActor private func accessibilityElements(under element: NSObject, depth: Int = 0) -> [String] {
    guard depth < 6 else { return [] }
    let own = ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"].compactMap { key in
        element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) as? String : nil
    }
    let children = element.responds(to: NSSelectorFromString("accessibilityChildren"))
        ? element.value(forKey: "accessibilityChildren") as? [NSObject] ?? [] : []
    return own + children.flatMap { accessibilityElements(under: $0, depth: depth + 1) }
}

private func sheetButtons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(sheetButtons) }

let settingsSectionChecks: [Check] = [
    Check(name: "settings sections: the sidebar leads into every section, in this window") { h in
        h.window.windowOpened()
        let shown = h.placedMain()
        defer { h.discard(shown) }
        for section in [MainSection.system, .general, .permissions, .rules] {
            // The sidebar's row is the first button with that name; its label may carry a count.
            let row = accessibilityElements(shown).first {
                ($0.accessibilityRole?() ?? nil) == .button && (($0.accessibilityLabel?() ?? nil) ?? "").hasPrefix(section.title)
            }
            h.expect(row != nil, "no row \(section.title)")
            _ = row?.accessibilityPerformPress?()
            h.pump(0.3)
            h.expect(h.window.section == section, "the row \(section.title) leads to \(h.window.section)")
            h.expect(((row?.accessibilityHelp?() ?? nil) ?? "").isEmpty, "the row \(section.title) says it leads elsewhere")
        }
        h.window.windowClosed()
    },
    Check(name: "settings sections: the menu's gear, ⌘, and the tiles of Overview lead to their section") { h in
        h.window.windowOpened()
        let menu = h.placed(MenuView(), MenuLook.size)
        defer { h.discard(menu) }
        h.press("Settings…", in: menu)
        h.expect(h.window.section == .general && h.app.generalSection.isOpen, "the gear leads to \(h.window.section)")
        h.window.showOverview()
        // The button of the app's menu, here in a window; that `DexterityApp` puts it in the menu is seen by hand only.
        let command = h.placed(SettingsCommandButton(model: h.app), CGSize(width: 200, height: 60))
        defer { h.discard(command) }
        let comma = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: command.windowNumber,
                                     context: nil, characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43)
        h.expect(comma.map { command.performKeyEquivalent(with: $0) } == true, "the button does not take ⌘,")
        h.pump(0.3)
        h.expect(h.window.section == .general, "⌘, leads to \(h.window.section)")
        for (tile, page) in [(OverviewTile.keepAwake, SystemPage.keepAwake), (.macLoad, .macLoad), (.quickActions, .quickActions)] {
            h.window.showOverview()
            guard let destination = tile.destination else { return h.expect(false, "\(tile) leads nowhere") }
            h.window.follow(destination)
            h.expect(h.window.section == .system && h.app.systemSection.page == page,
                     "\(tile) leads to \(h.window.section), \(h.app.systemSection.page)")
        }
        h.window.windowClosed()
    },
    Check(name: "system section: every page, and the chosen one is remembered") { h in
        h.expect(SystemPage.allCases == [.keepAwake, .macLoad, .fans, .quickActions, .sound, .radialMenu], "pages: \(SystemPage.allCases)")
        h.expect(Set(SystemPage.allCases.map(\.title)).count == 6, "two pages with one name")
        h.expect(h.app.systemSection.page == .keepAwake, "it does not begin with Keep Awake")
        h.window.showSystem(.quickActions)
        h.window.showOverview()
        h.window.choose(.system)
        h.expect(h.app.systemSection.page == .quickActions, "the page was not remembered")
    },
    Check(name: "system section: macOS is asked about notifications only while the page is on screen") { outer in
        withMac(outer) { h, mac in
            h.app.macLoad.setEnabled(true)
            @MainActor func reads(_ expected: Int, _ what: String, _ act: () -> Void) {
                let before = mac.notifications.reads
                act()
                h.pump(0.05)
                h.expect(mac.notifications.reads - before == expected,
                         "\(what): asked \(mac.notifications.reads - before) times, not \(expected)")
            }
            @MainActor func front() {
                h.window.windowActivityChanged(active: false)
                h.window.windowActivityChanged(active: true)
            }
            reads(0, "with the window closed") {
                h.window.showSystem(.macLoad)
                front()
            }
            reads(1, "as the window opens") { h.window.windowOpened() }
            mac.notifications.answer = .denied
            reads(1, "back from System Settings") { front() }
            h.expect(h.app.macLoad.permission == .denied, "the new answer is not shown")
            reads(0, "on another page") {
                h.app.systemSection.choose(.keepAwake)
                front()
                h.app.systemSection.choose(.quickActions)
                front()
            }
            reads(1, "back on the page") { h.app.systemSection.choose(.macLoad) }
            reads(0, "in another section") {
                h.window.choose(.rules)
                front()
            }
            reads(1, "back in the section") { h.window.choose(.system) }
            // The settings are no viewer of the readings.
            h.pump(0.2)
            h.expect(h.fake.macLoadReads == 0 && h.fake.macLoadDelay == nil, "the page reads the Mac's load: \(h.fake.macLoadReads)")
            reads(0, "after closing") {
                h.window.windowClosed()
                front()
            }
        }
    },
    Check(name: "system section: the apps of Keep Awake are read when its page comes on screen") { h in
        let apps = h.app.systemSection.apps
        h.window.showSystem(.keepAwake)
        h.expect(apps.catalog.apps.isEmpty && !apps.isScanning, "read with the window closed")
        h.window.windowOpened()
        h.expect(apps.isScanning || !apps.catalog.apps.isEmpty, "not read")
        for _ in 0..<100 where apps.isScanning { h.pump(0.1) }
        h.window.windowClosed()
    },
    Check(name: "system section: the switch of Keep Awake switches the module") { h in
        h.window.windowOpened()
        h.window.showSystem(.keepAwake)
        let shown = h.placedMain()
        defer { h.discard(shown) }
        h.expect(!h.app.keepAwake.state.enabled, "on by itself")
        // A switch of a form is named by its title element.
        let toggle = accessibilityElements(shown).first {
            guard ($0.accessibilityRole?() ?? nil) == .checkBox,
                  let title = ($0 as? NSObject)?.value(forKey: "accessibilityTitleUIElement") as? NSObject else { return false }
            return accessibilityElements(under: title).contains { $0.hasPrefix("Keep the Mac from going to sleep") }
        }
        h.expect(toggle != nil, "no switch")
        _ = toggle?.accessibilityPerformPress?()
        h.pump(0.3)
        h.expect(h.app.keepAwake.state.enabled, "the module is not on")
        h.window.windowClosed()
    },
    Check(name: "general section: the login item and the language are read on coming and to the front, not from elsewhere") { outer in
        withMac(outer) { h, mac in
            @MainActor func front() {
                h.window.windowActivityChanged(active: false)
                h.window.windowActivityChanged(active: true)
                h.pump(0.05)
            }
            h.app.refreshStatus()
            h.expect(h.app.status.launchAtLogin == .disabled && h.app.language.choice == .system, "not the start")
            // Changed in System Settings while another section is shown.
            h.window.windowOpened()
            h.fake.loginItemState = .requiresApproval
            mac.language = ["de"]
            front()
            h.expect(h.app.status.launchAtLogin == .disabled && h.app.language.choice == .system, "read from another section")
            h.window.choose(.general)
            h.pump(0.05)
            h.expect(h.app.status.launchAtLogin == .requiresApproval, "the login item was not read on coming")
            h.expect(h.app.language.choice == .language("de") && h.app.language.restartNeeded, "the language was not read on coming")
            h.fake.loginItemState = .enabled
            mac.language = nil
            front()
            h.expect(h.app.status.launchAtLogin == .enabled && h.app.language.choice == .system, "not read back from System Settings")
            h.window.windowClosed()
            h.fake.loginItemState = .disabled
            front()
            h.expect(h.app.status.launchAtLogin == .enabled, "read with the window closed")
        }
    },
    Check(name: "general section: a waiting login item leads to Login Items, and a message is seen and dismissed") { outer in
        withMac(outer) { h, mac in
            h.fake.loginItemState = .requiresApproval
            h.window.windowOpened()
            h.window.showGeneral()
            h.app.message = "A made-up failure."
            let shown = h.placedMain()
            defer { h.discard(shown) }
            h.press("Open Login Items Settings", in: shown)
            h.expect(mac.loginPanes == 1, "Login Items opened \(mac.loginPanes) times")
            h.press("Dismiss", in: shown)
            h.expect(h.app.message == nil, "the message is still there")
            h.window.windowClosed()
        }
    },
    Check(name: "permissions section: read on coming and to the front only, and its buttons open the right pane") { outer in
        withMac(outer) { h, mac in
            @MainActor func front() {
                h.window.windowActivityChanged(active: false)
                h.window.windowActivityChanged(active: true)
                h.pump(0.05)
            }
            h.window.choose(.permissions)
            front()
            h.expect(mac.inputMonitoringAsked == 0, "asked with the window closed")
            h.window.windowOpened()
            h.expect(mac.inputMonitoringAsked == 1 && !h.app.permissionsSection.inputMonitoringGranted, "not asked on coming")
            mac.inputMonitoring = true
            front()
            h.expect(h.app.permissionsSection.inputMonitoringGranted, "not read back from System Settings")
            h.window.choose(.rules)
            let asked = mac.inputMonitoringAsked
            front()
            h.expect(mac.inputMonitoringAsked == asked, "asked from another section")
            h.window.choose(.permissions)
            let shown = h.placedMain()
            defer { h.discard(shown) }
            // Accessibility's button is the first, Input Monitoring's the second.
            h.press("Open System Settings", in: shown, index: 0)
            h.press("Open System Settings", in: shown, index: 1)
            h.expect(mac.panes == [.accessibility, .inputMonitoring], "opened \(mac.panes)")
            h.press("Request", in: shown)
            h.expect(mac.requests == 1, "asked macOS \(mac.requests) times")
            h.window.windowClosed()
        }
    },
    Check(name: "settings sections: ⌘, does not take the section away from under an open sheet") { h in
        let host = h.placed(Text(verbatim: "main window"), CGSize(width: 300, height: 200))
        defer { h.discard(host) }
        h.window.attachWindow(host)
        h.window.showSnippets()
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        host.beginSheet(sheet)
        h.pump(0.5)
        h.expect(host.attachedSheet != nil, "no sheet")
        h.window.showGeneral()
        h.expect(h.window.section == .snippets, "went to \(h.window.section) with a sheet open")
        host.endSheet(sheet)
        h.pump(0.5)
        h.window.showGeneral()
        h.expect(h.window.section == .general, "does not go to General without a sheet")
        h.window.windowClosed()
    },
    Check(name: "restart: without unsaved work at once, with it after a question that shows the way to it") { outer in
        // (what is unsaved, the button that shows it, where that leads)
        let cases: [(String, String?, MainSection)] = [
            ("nothing", nil, .general), ("rule", "Show Rule", .rules), ("key", "Show Key", .keyboard), ("snippet", "Show Snippet", .snippets)
        ]
        for (what, button, section) in cases {
            withMac(outer) { h, mac in
                mac.language = ["de"]
                h.window.windowOpened()
                switch what {
                case "rule":
                    h.editor.newRule()
                case "key":
                    h.window.showKeyboard(.keys)
                    h.app.keyboard.selection = 0xE7
                    h.app.keyboard.choose(.action)
                    if let id = h.app.keyboard.actionDraft {
                        h.app.keyboard.editor.update(id) { _ = $0.addAction(.hideFrontApp) }
                    }
                    h.expect(!h.app.keyboard.unsavedKeys.isEmpty, "no unsaved key")
                    // Another page of the section, and another key, by the time of the restart.
                    h.app.keyboard.selection = 0x29
                    h.window.showKeyboard(.hyper)
                case "snippet":
                    h.window.showSnippets()
                    h.app.snippets.newSnippet()
                    h.app.snippets.draft?.text = "made up"
                    h.expect(h.app.snippets.isDirty, "no unsaved snippet")
                default:
                    break
                }
                h.window.showGeneral()
                let shown = h.placedMain()
                defer { h.discard(shown) }
                h.press("Restart Dexterity", in: shown)
                guard let button else {
                    h.expect(mac.restarts == 1 && shown.attachedSheet == nil, "restarted \(mac.restarts) times")
                    return
                }
                h.expect(mac.restarts == 0, "\(what): restarted without a question")
                let asked = shown.attachedSheet?.contentView.map(sheetButtons) ?? []
                let way = asked.first { $0.title == button }
                h.expect(way != nil, "\(what): no button \(button) in \(asked.map(\.title))")
                way?.performClick(nil)
                h.pump(0.5)
                h.expect(h.window.section == section && mac.restarts == 0, "\(button) leads to \(h.window.section)")
                if what == "key" {
                    h.expect(h.app.keyboardSection.page == .keys && h.app.keyboard.selection == 0xE7, "not at the key that is unsaved")
                }
                h.window.windowClosed()
            }
        }
    }
]
