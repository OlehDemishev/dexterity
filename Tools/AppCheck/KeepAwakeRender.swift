import AppKit
import SwiftUI
import DexterityCore

/// Part of `AppCheck --render DIR`: the menu's part, Settings → System and the menu bar icon of "Keep Awake" (#172), drawn off
/// screen on the engine of fakes. Not part of the checks.
@MainActor
func renderKeepAwake(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let model = app.keepAwake
    let apps = app.editor.apps

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize) {
        let content = view.environmentObject(app).environmentObject(apps).environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .topLeading)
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

    harness.fake.hasBattery = false
    harness.fake.runningApps = ["com.apple.TextEdit"]
    model.setEnabled(true)
    // The apps are read first, as the Settings tab does, so that they are drawn by name.
    apps.scan(extraBundleIDs: ["com.apple.TextEdit", "com.example.gone"])
    for _ in 0..<50 where apps.isScanning { harness.pump(0.1) }
    // The width of the menu, with its padding.
    let menu = { KeepAwakeMenuSection(model: model, apps: apps).padding(14).frame(width: 360) }
    draw("keepawake-menu-off", menu(), NSSize(width: 360, height: 170))
    model.hold(.twoHours)
    draw("keepawake-menu-hand", menu(), NSSize(width: 360, height: 170))
    model.release()
    model.change { $0 = KeepAwakeSettings(whileOnPower: true, whileExternalDisplay: true,
                                          whileApps: ["com.apple.TextEdit", "com.example.gone"], keepDisplayOn: true) }
    draw("keepawake-menu-app", menu(), NSSize(width: 360, height: 170))
    draw("keepawake-settings", Form { KeepAwakeSettingsSections(model: model) }.formStyle(.grouped), NSSize(width: 680, height: 760))
    let icons = HStack(spacing: 20) {
        ForEach(["hand.tap", "hand.raised.slash"], id: \.self) { symbol in
            Image(systemName: symbol)
            Image(nsImage: MenuBarGlyph.keepingAwake(symbol: symbol))
        }
    }
    .padding(10)
    draw("keepawake-icon", icons.scaleEffect(4).frame(width: 640, height: 160), NSSize(width: 640, height: 160))
    return 0
}
