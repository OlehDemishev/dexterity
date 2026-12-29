import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The permission window of macOS 27.3 (#156) in its three states: how tall it gets, and pictures of it (`--render`).
/// Its buttons are never pressed: they would open System Settings and Finder.
@MainActor
private func accessHost(_ harness: Harness, _ access: AccessibilityAccess, dark: Bool) -> (NSWindow, NSHostingView<AnyView>) {
    let app = harness.app
    let view = AccessWindow()
        .environmentObject(app)
        .environment(\.locale, Loc.locale)
        .background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: AnyView(view))
    // Never ordered in: only a place for the views to be laid out and drawn.
    let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 540, height: 600), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    func settle() {
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            harness.pump(0.1)
        }
    }
    settle()
    // After the view appeared: it reads the status of the engine of fakes then.
    app.showForRender { $0.accessibility = access }
    settle()
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    settle()
    return (window, host)
}

private let accessStates: [(String, AccessibilityAccess)] = [("waiting", .none), ("single-apps", .someApps), ("done", .all)]

/// The window is as tall as its text (`windowResizability(.contentSize)`), so it cuts nothing off as long as it fits a small screen.
let accessChecks: [Check] = [
    Check(name: "the permission window fits a small screen") { harness in
        AccessibilityPane.$override.withValue(.protectionOverride) {
            for (name, access) in accessStates {
                let (window, host) = accessHost(harness, access, dark: false)
                let size = host.fittingSize
                harness.expect(size.width == 540 && size.height > 250 && size.height < 760, "\(name): \(size)")
                window.contentView = nil
            }
        }
    }
]

@MainActor
func renderAccessWindow(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    AccessibilityPane.$override.withValue(.protectionOverride) {
        for (name, access) in accessStates {
            let (window, host) = accessHost(harness, access, dark: dark)
            let size = host.fittingSize
            if let rep = pictureRep(size) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let file = "access-\(name)-\(language)\(dark ? "-dark" : "")"
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(file).png"))
                    print("drawn \(file) \(Int(size.width))x\(Int(size.height))")
                }
            }
            window.contentView = nil
        }
    }
    return 0
}
