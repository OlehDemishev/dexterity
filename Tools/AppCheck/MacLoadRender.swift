import AppKit
import SwiftUI
import DexterityCore

/// Part of `AppCheck --render DIR`: the menu's section, the section System and the menu bar item of "Mac load" (#172), off screen,
/// with made-up readings. Not part of the checks.
@MainActor
func renderMacLoad(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let updater = UpdaterModel()
    let model = app.macLoad
    model.setEnabled(true)

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize, prepare: () -> Void = {}) {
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
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(language)\(dark ? "-dark" : "").png"))
            print("drawn \(name)-\(language)\(dark ? "-dark" : "")")
        }
        window.contentView = nil
    }

    let modules = ["trackpad", "keyboard", "macload"].map {
        ModuleInfo(id: $0, title: $0, enabled: true, running: true, missingPermissions: [])
    }
    app.showForRender({
        $0.accessibilityGranted = true
        $0.keyboardTapActive = true
    }, modules: modules)
    app.menu.section = .mac

    let processes = [MacProcess(name: "Xcode", cpu: 142), MacProcess(name: "Safari", cpu: 31), MacProcess(name: "WindowServer", cpu: 12),
                     MacProcess(name: "kernel_task", cpu: 6), MacProcess(name: "mds_stores", cpu: 2)]
    let normal = MacSnapshot(processor: 12, memoryUsed: 10_093_000_000, memoryTotal: 16 << 30, pressure: .normal, swapUsed: 0,
                             graphics: 7, diskFree: 112_000_000_000, diskTotal: 494_000_000_000, received: 1_250_000, sent: 32_000,
                             battery: MacBattery(percent: 80, charging: false, onAC: false, minutesLeft: 200))
    var high = normal
    high.processor = 97
    high.memoryUsed = 15_900_000_000
    high.pressure = .critical
    high.graphics = 93
    high.diskFree = 4_200_000_000
    high.battery = MacBattery(percent: 9, charging: false, onAC: false, minutesLeft: 18)
    var noBattery = normal
    noBattery.battery = nil
    let long = [MacProcess(name: "Google Chrome Helper (Renderer) with a very long name indeed", cpu: 188),
                MacProcess(name: "com.apple.WebKit.WebContent.Development", cpu: 100)] + processes.prefix(3)

    let menuSize = NSSize(width: MenuLook.size.width, height: MenuLook.size.height)
    for (name, snapshot, list) in [("normal", normal as MacSnapshot?, processes), ("high", high, processes), ("nobattery", noBattery, processes),
                                   ("missing", nil, []), ("longnames", high, long)] {
        let state = MacLoadState(enabled: true, snapshot: snapshot, processes: list)
        // The section tells the engine it appeared, which reads again: the made-up state goes in after that.
        draw("macload-menu-\(name)", MenuView(), menuSize) { model.receive(state) }
    }

    model.sectionVisible(false)
    var settings = MacLoadSettings(menuBarProcessor: true, menuBarMemory: true, notifications: true, mutedKinds: [.swap])
    draw("macload-settings", Form { MacLoadSettingsSections(model: model) }.formStyle(.grouped), NSSize(width: 680, height: 720)) {
        model.receive(MacLoadState(enabled: true, settings: settings))
    }
    settings.notifications = false
    model.permissionForRender(.denied)
    draw("macload-settings-denied", Form { MacLoadSettingsSections(model: model) }.formStyle(.grouped), NSSize(width: 680, height: 780)) {
        model.receive(MacLoadState(enabled: true, settings: settings))
    }

    let both = MacLoadText.menuBar(MacLoadState(enabled: true, settings: MacLoadSettings(menuBarProcessor: true, menuBarMemory: true),
                                                snapshot: normal)) ?? ""
    let items = VStack(alignment: .leading, spacing: 8) {
        Image(nsImage: MenuBarGlyph.numbers(both, symbol: "hand.tap", awake: false))
        Image(nsImage: MenuBarGlyph.numbers(both, symbol: "hand.raised.slash", awake: true))
        Image(systemName: "hand.tap")
    }
    .padding(10)
    draw("macload-menubar", items.scaleEffect(4).frame(width: 700, height: 360), NSSize(width: 700, height: 360))
    app.menu.section = .now
    return 0
}
