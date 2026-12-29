import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR` (also of `--render DIR window`; `--render DIR trackpad` alone): the section Trackpad (#180) in
/// the real main window, every page at the default and the smallest size and in full height, and the page with the edges also
/// with a level that cannot work, with no rule on the edges and with no device. Made-up, on the engine of fakes. Not part of the
/// checks.
@MainActor
func renderTrackpadViews(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }
    for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }

    func draw(_ name: String, _ size: NSSize, devices: Int) {
        let content = MainWindow(window: app.mainWindow)
            .environmentObject(app)
            .environmentObject(app.editor)
            .environmentObject(app.editor.apps)
            .environmentObject(appearance)
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor)))
        // Never ordered in: only a place for the views to be laid out and drawn.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        @MainActor func settle() {
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                harness.pump(0.1)
            }
        }
        settle()
        app.showForRender {
            $0.trackpadDevices = devices
            $0.lastEvent = Trigger.trackpadSwipe(fingers: 3, direction: .up).title
        }
        settle()
        guard let rep = pictureRep(size) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let file = "trackpad-\(name)-\(language)\(dark ? "-dark" : "")"
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(file).png"))
            print("drawn \(file)")
        }
        window.contentView = nil
    }
    let small = NSSize(width: MainWindow.minimumSize.width, height: MainWindow.minimumSize.height)
    func shots(_ name: String, devices: Int = 1) {
        draw(name, NSSize(width: 1230, height: 720), devices: devices)
        draw("\(name)-small", small, devices: devices)
        // The whole page, for what is below the fold.
        draw("\(name)-tall", NSSize(width: small.width, height: 1300), devices: devices)
    }

    app.mainWindow.windowOpened()
    app.mainWindow.showTrackpad(.edges)
    // No rule on the edges yet.
    shots("edges-off")
    app.run(.upsertRule(rule: Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .left),
                                   actions: [.adjustLevel(level: .volume)])), quiet: true)
    app.run(.upsertRule(rule: Rule(name: "Brightness", trigger: .trackpadEdgeSlide(edge: .right),
                                   actions: [.adjustLevel(level: .brightness)])), quiet: true)
    app.message = nil
    // Neither level can be changed: what the fakes say without an answer.
    app.trackpadSection.cameToFront()
    shots("edges-cannot")
    harness.fake.setLevelReading(.volume, .available(value: 0.5, muted: false, target: 1))
    harness.fake.setLevelReading(.brightness, .pressesKeys(app: "BetterDisplay", target: 2))
    app.trackpadSection.cameToFront()
    shots("edges")
    shots("edges-no-device", devices: 0)
    app.mainWindow.showTrackpad(.sensitivity)
    shots("sensitivity")
    app.mainWindow.showTrackpad(.palm)
    shots("palm")
    app.mainWindow.windowClosed()
    return 0
}
