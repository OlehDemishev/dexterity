import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Mouse keys in Settings → Keyboard → Layers (#114): the app's real `LayerModel` on the engine of fakes.
let mouseLayerChecks: [Check] = [
    Check(name: "mouse layers: ready-made, switched by a tap, a mouse action takes no modifiers") { h in
        let model = h.app.layers
        model.open()
        model.add(.ijkl, on: "capslock")
        h.expect(model.settings.usesMouse, "the ready-made layer has no mouse key")
        h.expect(model.problems(of: "capslock").isEmpty, "the ready-made layer has a problem")

        model.setToggles(true, layer: "capslock")
        model.update(layer: "capslock") { $0.offAfter = 60 }
        h.expect(model.settings.layers.first?.toggles == true && model.settings.layers.first?.tap == .nothing, "the tap still types")
        model.move(layer: "capslock", to: "f13")
        h.expect(model.settings.layers.first?.key == "f13" && model.settings.layers.first?.toggles == true
                    && model.settings.layers.first?.offAfter == 60, "another key lost the switch or its time")
        model.setToggles(false, layer: "f13")
        h.expect(model.settings.layers.first?.tap == .itself, "switched off again, a tap types the key")

        model.update(layer: "f13") { $0.remaps = [LayerRemap(from: "h", to: "left", modifiers: [.cmd])] }
        model.setTarget(MouseKeyTarget.leftClick.rawValue, of: "h", in: "f13")
        h.expect(model.settings.layers.first?.remaps == [LayerRemap(from: "h", to: "mouse.click")], "the modifiers stayed")
        h.expect(model.problems(of: "f13").isEmpty, "a mouse action shows a problem")

        model.change { $0.pointerSpeed = 100_000 }
        h.expect(model.settings.pointerSpeed == MouseKeySpeed.topRange.upperBound, "the speed was not brought into range")
    },
]

/// Part of `AppCheck --render DIR`: the layer settings with a mouse layer that a tap switches, and one with problems.
@MainActor
func renderMouseLayers(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    app.layers.open()
    app.layers.add(.ijkl, on: "capslock")
    app.layers.setToggles(true, layer: "capslock")
    app.layers.add(.numberPad, on: "f13")
    app.layers.update(layer: "f13") { $0.remaps = Array($0.remaps.prefix(3)) + [LayerRemap(from: "h", to: "mouse.click", modifiers: [.cmd])] }

    let size = NSSize(width: 680, height: 1400)
    let content = Form { LayerSections(model: app.layers) }.formStyle(.grouped)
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
    guard let rep = pictureRep(size) else { return 1 }
    host.cacheDisplay(in: host.bounds, to: rep)
    let name = "mouse-layers-\(language)\(dark ? "-dark" : "")"
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        print("drawn \(name)")
    }
    window.contentView = nil
    return 0
}
