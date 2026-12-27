import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR`: the Settings section of the cleaning lock (#112), what stands on a black screen, with and
/// without its button, and the small sign. Drawn off screen on the engine of fakes. Not part of the checks.
@MainActor
func renderCleaning(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    app.cleaning.open()

    func draw(_ name: String, _ view: some View, _ size: NSSize, dark: Bool) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .environment(\.locale, Loc.locale))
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

    draw("cleaning-settings", Form { CleaningSections(model: app.cleaning) }.formStyle(.grouped)
        .background(Color(nsColor: .windowBackgroundColor)), NSSize(width: 680, height: 420), dark: dark)
    // The windows are the same in light and dark.
    if !dark {
        let locked = CleaningContent(locksPointer: false, secondsLeft: 119, commandProgress: 0.6)
        draw("cleaning-black", ZStack { Color.black; CleaningContentView(content: locked) }, NSSize(width: 900, height: 560), dark: true)
        let all = CleaningContent(locksPointer: true, secondsLeft: 600, commandProgress: 0)
        draw("cleaning-black-all", ZStack { Color.black; CleaningContentView(content: all) }, NSSize(width: 900, height: 560),
             dark: true)
        let sign = CleaningSign.fit(locked)
        draw("cleaning-sign", CleaningSignView(content: locked).background(Color(nsColor: .windowBackgroundColor)), sign.size,
             dark: false)
    }
    return 0
}
