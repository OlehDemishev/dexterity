import AppKit
import DexterityCore
import SwiftUI

// PanelCheck (#130): builds every kind of content of the app's floating panels (the HUD, the leader hint, the window switcher)
// through the very functions the app uses, measures it, and fails on an empty or implausible size. It shows no window, posts no key
// and needs no permission: the views are laid out and, with --render, drawn into an image of their own, off screen.
//
//   PanelCheck [--language de] [--bundle path/to/Dexterity.app] [--render folder]
//
// --language also picks the app's own catalog texts (the built app's <language>.lproj folder).

@MainActor
struct Case {
    var name: String
    var size: NSSize
    var render: () -> NSImage?
    var minSize: NSSize
    var maxSize: NSSize?
}

@MainActor
func run() -> Int32 {
    var language = "en"
    var bundlePath: String?
    var renderDirectory: String?
    var arguments = Array(CommandLine.arguments.dropFirst())
    while !arguments.isEmpty {
        let argument = arguments.removeFirst()
        switch argument {
        case "--language": language = arguments.isEmpty ? "en" : arguments.removeFirst()
        case "--bundle": bundlePath = arguments.isEmpty ? nil : arguments.removeFirst()
        case "--render": renderDirectory = arguments.isEmpty ? nil : arguments.removeFirst()
        default: break
        }
    }
    // The app's catalog texts of the chosen language: the language's own folder in the built app, read as a bundle.
    if let bundlePath {
        let folder = "\(bundlePath)/Contents/Resources/\(language).lproj"
        guard let bundle = Bundle(path: folder) else {
            print("FAIL no translations at \(folder)")
            return 1
        }
        PanelSizing.resources = bundle
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    var cases: [Case] = []
    let screens = [("large", CGRect(x: 0, y: 0, width: 1512, height: 900)), ("small", CGRect(x: 0, y: 0, width: 1024, height: 640))]

    func image<V: View>(_ host: NSHostingView<V>, _ size: NSSize, dark: Bool) -> NSImage? {
        // A window that is never shown: only a place for the view to be laid out and drawn.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: size.width + 40, height: size.height + 40)),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let backdrop = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.88, alpha: 1)).cgColor
        let capsule = NSView(frame: NSRect(x: 20, y: 20, width: size.width, height: size.height))
        capsule.wantsLayer = true
        capsule.layer?.backgroundColor = (dark ? NSColor(white: 0.26, alpha: 1) : NSColor(white: 0.97, alpha: 1)).cgColor
        capsule.layer?.cornerRadius = 14
        host.frame = capsule.bounds
        capsule.addSubview(host)
        backdrop.addSubview(capsule)
        window.contentView = backdrop
        backdrop.layoutSubtreeIfNeeded()
        guard let rep = backdrop.bitmapImageRepForCachingDisplay(in: backdrop.bounds) else { return nil }
        backdrop.cacheDisplay(in: backdrop.bounds, to: rep)
        let result = NSImage(size: backdrop.bounds.size)
        result.addRepresentation(rep)
        return result
    }

    func add<V: View>(_ name: String, _ fit: PanelSizing.Fit<V>, min: NSSize, max: NSSize? = nil, dark: Bool) {
        cases.append(Case(name: name + (dark ? "-dark" : "-light"), size: fit.size, render: { image(fit.host, fit.size, dark: dark) },
                          minSize: min, maxSize: max))
    }

    Loc.$override.withValue(language) {
        let longName = "Open the project in the editor, then tile the windows on the left half of the second display"
        let ten = (0..<10).map { SequenceHintContent.Row(key: ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J"][$0], name: "\(longName) \($0)", count: 0) }
        let two = [SequenceHintContent.Row(key: "L", name: "Left half", count: 0), SequenceHintContent.Row(key: "W", name: nil, count: 3)]
        let hints: [(String, SequenceHintContent, CGFloat, CGFloat)] = [
            ("hint-2-rows", .open(leader: "⌃⌥⇧⌘Space", typed: [], rows: two, more: 0), 100, 80),
            ("hint-10-long-rows", .open(leader: "⌃⌥⇧⌘Space", typed: ["W"], rows: ten, more: 7), 200, 10 * 20),
            ("hint-no-match", .noMatch, 100, 30),
        ]
        var windows: [WindowSwitchEntry] = []
        for index in 0..<30 {
            let title: String = index % 3 == 0 ? "A window with a very long title that cannot fit in any cell of the list \(index)" : "Window \(index)"
            windows.append(WindowSwitchEntry(windowNumber: UInt32(index + 1), pid: Int32(90000 + index), appName: "App \(index)", title: title))
        }
        var states: [(String, WindowSwitchPanelState, CGFloat, CGFloat)] = []
        for axis in [SlideAxis.vertical, .horizontal] {
            let a = axis == .vertical ? "vertical" : "horizontal"
            states.append(("switch-\(a)-3", .open(windows: Array(windows.prefix(3)), selected: 1, axis: axis), 100, 60))
            states.append(("switch-\(a)-30", .open(windows: windows, selected: 15, axis: axis), 200, 100))
            states.append(("switch-\(a)-none", .open(windows: [], selected: 0, axis: axis), 100, 30))
            // A long sentence wraps: two lines at least, the height of them (the cut-off text of the German translation).
            states.append(("switch-\(a)-needs-accessibility", .needsAccessibility(axis: axis), 100, 58))
        }
        states.append(("switch-cannot-switch-apps", .cannotSwitchApps(.secureInput, axis: .vertical), 100, 58))
        let levels: [(String, LevelIndicator)] = [
            ("level-volume", LevelIndicator(level: .volume, value: 0.6)),
            ("level-muted", LevelIndicator(level: .volume, value: 0.0, muted: true)),
            ("level-unavailable", LevelIndicator(level: .brightness, value: nil, unavailable: .noAdjustableDisplay)),
        ]
        for dark in [false, true] {
            for (screenName, area) in screens {
                let limit = NSSize(width: min(floor(area.width * 0.6), 460), height: floor(area.height * 0.8))
                for (name, content, w, h) in hints {
                    add("\(name)-\(screenName)", SequenceHintPanel.fit(content, area: area), min: NSSize(width: w, height: h), max: limit, dark: dark)
                }
                let big = NSSize(width: floor(area.width * 0.9), height: floor(area.height * 0.8))
                for (name, state, w, h) in states {
                    add("\(name)-\(screenName)", WindowSwitcher.fit(state, area: area), min: NSSize(width: w, height: h), max: big, dark: dark)
                }
            }
            add("hud-text-short", HUD.fitText("Tile left"), min: NSSize(width: 60, height: 24), dark: dark)
            add("hud-text-long", HUD.fitText("Open the project in the editor, then tile the windows"), min: NSSize(width: 150, height: 24), dark: dark)
            for (name, indicator) in levels { add(name, HUD.fitLevel(indicator), min: NSSize(width: 100, height: name == "level-unavailable" ? 58 : 24), dark: dark) }
        }
    }

    var failures = 0
    if let renderDirectory { try? FileManager.default.createDirectory(atPath: renderDirectory, withIntermediateDirectories: true) }
    for item in cases {
        var problems: [String] = []
        if !PanelSizing.isPlausible(item.size, limit: item.maxSize) { problems.append("implausible size") }
        if item.size.width < item.minSize.width || item.size.height < item.minSize.height { problems.append("smaller than \(item.minSize)") }
        if let renderDirectory, problems.isEmpty || true {
            if let picture = Loc.$override.withValue(language, operation: { item.render() }), let tiff = picture.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: renderDirectory).appendingPathComponent("\(item.name)-\(language).png"))
            } else { problems.append("could not be drawn") }
        }
        let verdict = problems.isEmpty ? "ok  " : "FAIL"
        print("\(verdict) \(item.name) [\(language)] \(Int(item.size.width)) x \(Int(item.size.height))" + (problems.isEmpty ? "" : "  \(problems.joined(separator: "; "))"))
        if !problems.isEmpty { failures += 1 }
    }
    print(failures == 0 ? "PanelCheck: \(cases.count) panels measured, all plausible" : "PanelCheck: \(failures) of \(cases.count) panels FAILED")
    return failures == 0 ? 0 : 1
}

exit(MainActor.assumeIsolated { run() })
