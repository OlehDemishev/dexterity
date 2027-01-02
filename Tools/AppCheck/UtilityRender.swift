import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR utilities`: every small window (ADR-0075) at the size it opens with, the radial menu and
/// where they are reached from, with made-up data: nothing of this Mac is read. Not part of the checks.
@MainActor
func renderUtilityViews(into directory: String, dark: Bool) -> Int32 {
    let locale = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let harness = Harness()
    defer { harness.tearDown() }

    func draw<Content: View>(_ name: String, _ size: NSSize, prepare: () -> Void = {}, _ content: Content) {
        let host = NSHostingView(rootView: content.environment(\.locale, Loc.locale)
            .frame(width: size.width, height: size.height, alignment: .top)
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
        let file = "utility-\(name)-\(locale)\(dark ? "-dark" : "")"
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(file).png"))
            print("drawn \(file)")
        }
        place.contentView = nil
    }

    let longName = "Quarterly report of the marketing department, final version with comments.pdf"
    let home = FileManager.default.homeDirectoryForCurrentUser

    let shelf = ShelfModel()
    draw("shelf-empty", Utility.shelf.size, ShelfView(model: shelf))
    shelf.shelf.add(["/System/Applications/Calendar.app", "/tmp/\(longName)", "/tmp/photo.jpg"].map { URL(fileURLWithPath: $0) })
    draw("shelf", Utility.shelf.size, ShelfView(model: shelf))

    let scratchpad = ScratchpadModel()
    scratchpad.text = "Call the printer.\nA long line that has to wrap because it does not fit into the width of this small window at all."
    draw("scratchpad", Utility.scratchpad.size, ScratchpadView(model: scratchpad))

    func port(_ number: Int, _ name: String, _ address: String) -> RunningPort {
        RunningPort(entry: PortEntry(port: number, protocolName: "TCP", address: address, pid: 4123, processName: name), startedAt: 1)
    }
    let listed = [port(3000, "node", "*"), port(5432, "postgres", "127.0.0.1"),
                  port(49152, "A helper with a very long process name that goes on", "fe80::1c2d:3e4f:5a6b:7c8d%en0")]
    let ports = PortsModel(access: PortAccess(list: { $0(listed) }, stop: { _ in false }))
    draw("ports", Utility.ports.size, PortsView(model: ports))
    draw("ports-refused", Utility.ports.size, prepare: { ports.stop(listed[0]) }, PortsView(model: ports))

    let app = RemovableApp(url: URL(fileURLWithPath: "/System/Applications/Calendar.app"), name: "An Application With a Long Name",
                           bundleID: "com.example.long")
    let left = [app.url, home.appendingPathComponent("Library/Application Support/com.example.long"),
                home.appendingPathComponent("Library/Caches/com.example.long.helper/with/a/very/deep/folder/inside/of/it")]
        .enumerated().map { RemovableItem(url: $1, bytes: Int64(123_456_789 * ($0 + 1)), chosen: $0 < 2) }
    let uninstaller = UninstallerModel(access: UninstallAccess(apps: { [app] }, items: { _ in left }, isRunning: { _ in true },
                                                               trash: { $0 }))
    draw("uninstaller-list", Utility.uninstaller.size, UninstallerView(model: uninstaller))
    uninstaller.choose(app)
    uninstaller.flush()
    harness.pump()
    draw("uninstaller-app", Utility.uninstaller.size, UninstallerView(model: uninstaller))
    draw("uninstaller-running", Utility.uninstaller.size, prepare: { uninstaller.remove() }, UninstallerView(model: uninstaller))

    let places = CleanerPlace.allCases.enumerated().map { index, place in
        (place: place, item: RemovableItem(url: URL(fileURLWithPath: "/tmp/com.example.a-cache-with-a-rather-long-identifier.\(index)"),
                                           bytes: Int64(9_200_000_000 / (index + 1)), chosen: false))
    }
    let cleaner = CleanerModel(access: CleanerAccess(items: { places }, trash: { $0 }))
    draw("cleaner", Utility.cleaner.size, prepare: {
        cleaner.flush()
        harness.pump()
        cleaner.chosen = [places[0].item.id]
    }, CleanerView(model: cleaner))

    let packages = [BrewPackage(name: "python@3.13", version: "3.13.1, 3.13.0_1", isCask: false, newer: "3.13.2"),
                    BrewPackage(name: "a-formula-with-a-very-long-name-that-does-not-fit-on-one-line-of-this-window", version: "1.0", isCask: false),
                    BrewPackage(name: "visual-studio-code", version: "1.96.2", isCask: true, newer: "1.97.0")]
    let brew = HomebrewModel(access: BrewAccess(list: { $0(packages) }, run: { _, done in
        done(false, "Error: Permission denied @ apply2files - /opt/homebrew/lib/node_modules/.package-lock.json")
    }))
    draw("homebrew", Utility.homebrew.size, HomebrewView(model: brew))
    draw("homebrew-error", Utility.homebrew.size, prepare: { brew.run(.upgradeAll) }, HomebrewView(model: brew))
    draw("homebrew-none", Utility.homebrew.size, HomebrewView(model: HomebrewModel()))

    let bar = CommandBarModel(access: CommandBarAccess(apps: {
        [CommandBarApp(name: "Calendar", url: URL(fileURLWithPath: "/System/Applications/Calendar.app"))]
    }, open: { _ in }))
    bar.open(rules: [])
    draw("commandbar", Utility.commandBar.size, CommandBarView(model: bar) { _ in })

    let names = ["Screenshot", "Paste without formatting", "Bildschirmfoto in die Zwischenablage",
                 "Move the window to the left half", "Lock", "Музыка", "Open the project folder in the editor", "Sleep"]
    draw("radialmenu", NSSize(width: RadialMenuPanel.side, height: RadialMenuPanel.side),
         RadialMenuView(items: names.map { RadialMenuItem(id: UUID(), name: $0) }) { _ in })

    // Where they are reached from: General → Utilities and System → Radial menu, in the main window.
    let model = harness.app
    let window = model.mainWindow
    let appearance = AppearanceModel(defaults: UserDefaults(suiteName: "app.dexterity.appcheck.render")!) { _ in }
    let updater = UpdaterModel()
    let main = { MainWindow(window: window)
        .environmentObject(model).environmentObject(model.editor).environmentObject(model.editor.apps)
        .environmentObject(appearance).environmentObject(updater) }
    window.windowOpened()
    model.run(.setModuleEnabled(moduleID: "radialmenu", enabled: true), quiet: true)
    model.message = nil
    window.showGeneral()
    draw("general-utilities", NSSize(width: 940, height: 2000), main())
    window.showSystem(.radialMenu)
    for name in ["Screenshot", "Paste without formatting"] {
        let rule = harness.savedRule()
        model.editor.update(rule.id) { $0.name = name }
        model.editor.save(rule.id)
    }
    draw("system-radialmenu", NSSize(width: 940, height: 760), prepare: { model.radialMenu.load() }, main())
    return 0
}
