import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR`: the Settings section of the protection from ⌘Q and ⌘W (#112), with both kinds on, an app
/// listed twice, and with only the listed apps and none listed. Drawn off screen on the engine of fakes. Not part of the checks.
@MainActor
func renderQuitProtection(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    app.quitProtection.open()

    func draw(_ name: String, _ size: NSSize) {
        let content = Form { QuitProtectionSections(model: app.quitProtection) }.formStyle(.grouped)
            .environmentObject(app)
            .environmentObject(app.editor.apps)
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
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

    app.quitProtection.change {
        $0 = QuitProtectionSettings(quit: .hold, close: .pressTwice, apps: ["com.apple.TextEdit", "com.apple.Terminal", "com.apple.textedit"])
    }
    draw("quit-protection", NSSize(width: 680, height: 620))
    app.quitProtection.change { $0 = QuitProtectionSettings(quit: .hold, appsRule: .onlyListed) }
    draw("quit-protection-none", NSSize(width: 680, height: 500))
    return 0
}
