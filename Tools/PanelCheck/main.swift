import AppKit
import DexterityCore
import SwiftUI

// PanelCheck (#130): builds every kind of content of the app's floating panels (the HUD, the leader hint, the window switcher,
// the snippets panel, the keyboard layout label, the quit hint,
// the panel of menu shortcuts)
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
    /// The same content with its texts emptied (or nothing at all), at the same size: what is drawn beyond it is the text.
    var blank: () -> NSImage?
    var minInk: Int
    var minSize: NSSize
    var maxSize: NSSize?
    /// What the content needs at the width the panel got (height), and when asked as wide as it likes (width): measured by SwiftUI itself.
    var neededAtFinalWidth: NSSize?
    var idealSize: NSSize?
    /// Runs the real `arrange` of the panel on a panel that is never ordered in; returns what is wrong with the result.
    var arrange: (NSPanel) -> [String]
}

/// Made-up menus of a made-up app (#113).
func menuContents() -> [(String, MenuPanelContent)] {
    func menu(_ title: String, _ count: Int, off: Bool = false) -> MenuShortcutSection {
        MenuShortcutSection(title: title, rows: (0..<count).map { index in
            MenuShortcutRow(path: index % 4 == 3 ? ["Export"] : [], title: index == 0 ? "Paste and Match the Style of the Destination Document" : "Menu item \(index + 1)",
                            keys: index % 3 == 0 ? "⌃⌥⇧⌘F12" : "⌘S", enabled: !(off && index % 2 == 1))
        })
    }
    func content(_ menus: [MenuShortcutSection], complete: Bool = true) -> MenuPanelContent {
        MenuPanelContent(appName: "Made-up Editor", list: MenuShortcutList(menus: menus, complete: complete))
    }
    let few = [menu("File", 3), menu("Edit", 2)]
    let many = (0..<20).map { menu("Menu \($0 + 1)", 15) }
    return [("few", content(few)), ("one", content([menu("File", 1)])), ("many", content(many)),
            ("too-long", content([menu("Everything", 300), menu("Edit", 4)])), ("nothing-fits", content([menu("Everything", 300)])),
            ("incomplete", content(few, complete: false)), ("off", content([menu("Format", 8, off: true)]))]
}

/// The same content without one thing: what is missing from the picture is that thing's ink. (what, content, without it)
func menuParts() -> [(String, MenuPanelContent, MenuPanelContent)] {
    let rows = (0..<6).map { MenuShortcutRow(title: "Item \($0)", keys: "⌘S", enabled: false) }
    let off = MenuPanelContent(appName: "Made-up Editor", list: MenuShortcutList(menus: [MenuShortcutSection(title: "Edit", rows: rows)]))
    var noRows = off
    for row in rows.indices {
        noRows.list.menus[0].rows[row].title = ""
        noRows.list.menus[0].rows[row].keys = ""
    }
    return [("only-off-rows", off, noRows)]
}

func emptied(_ content: MenuPanelContent) -> MenuPanelContent {
    var result = content
    result.appName = ""
    for menu in result.list.menus.indices {
        result.list.menus[menu].title = ""
        for row in result.list.menus[menu].rows.indices {
            result.list.menus[menu].rows[row].path = []
            result.list.menus[menu].rows[row].title = ""
            result.list.menus[menu].rows[row].keys = ""
        }
    }
    return result
}

/// How many pixels two renders of the same size differ in (a channel differing by more than a little).
@MainActor
func differingPixels(_ a: NSImage?, _ b: NSImage?) -> Int {
    guard let ra = a?.representations.first as? NSBitmapImageRep, let rb = b?.representations.first as? NSBitmapImageRep,
          ra.pixelsWide == rb.pixelsWide, ra.pixelsHigh == rb.pixelsHigh, ra.bitsPerPixel == rb.bitsPerPixel,
          let da = ra.bitmapData, let db = rb.bitmapData else { return -1 }
    let bytes = ra.bitsPerPixel / 8
    var count = 0
    for y in 0..<ra.pixelsHigh {
        for x in 0..<ra.pixelsWide {
            let ia = y * ra.bytesPerRow + x * bytes, ib = y * rb.bytesPerRow + x * bytes
            for c in 0..<min(3, bytes) where abs(Int(da[ia + c]) - Int(db[ib + c])) > 24 { count += 1; break }
        }
    }
    return count
}

/// What SwiftUI says the view needs: its size when proposed `width` (nil: as wide as it likes).
@MainActor
func needed<V: View>(_ view: V, width: CGFloat?) -> NSSize? {
    let renderer = ImageRenderer(content: view)
    renderer.proposedSize = ProposedViewSize(width: width, height: nil)
    renderer.scale = 1
    guard let image = renderer.nsImage else { return nil }
    return image.size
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

    func add<V: View, B: View>(_ name: String, _ fit: PanelSizing.Fit<V>, blank: PanelSizing.Fit<B>, minInk: Int, min: NSSize, max: NSSize? = nil,
                               dark: Bool, arrange: @escaping (NSPanel) -> Void) {
        let size = fit.size
        cases.append(Case(name: name + (dark ? "-dark" : "-light"), size: size, render: { image(fit.host, size, dark: dark) },
                          blank: { image(blank.host, size, dark: dark) }, minInk: minInk, minSize: min, maxSize: max,
                          neededAtFinalWidth: needed(fit.host.rootView, width: size.width), idealSize: needed(fit.host.rootView, width: nil),
                          arrange: { panel in
                              arrange(panel)
                              var problems: [String] = []
                              let content = panel.contentRect(forFrameRect: panel.frame).size
                              if abs(content.width - size.width) > 0.5 || abs(content.height - size.height) > 0.5 {
                                  problems.append("the panel's content is \(content), not the measured \(size)")
                              }
                              if panel.contentView == nil { problems.append("the panel has no content") }
                              if abs(fit.host.frame.width - size.width) > 0.5 || abs(fit.host.frame.height - size.height) > 0.5 {
                                  problems.append("the hosting view is \(fit.host.frame.size), not the measured \(size)")
                              }
                              if fit.host.window !== panel { problems.append("the hosting view is not in the panel") }
                              if panel.isVisible { problems.append("the panel was shown") }
                              return problems
                          }))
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
        // The "Show snippets" panel (#109): long names, a long text, many entries, nothing to list, nothing found.
        let snippets: [SnippetMenuEntry] = (0..<40).map { index in
            let long = String(repeating: "A long text that does not fit on one line. ", count: 8)
            return SnippetMenuEntry(Snippet(name: index % 3 == 0 ? "" : "\(longName) \(index)", abbreviation: ";an-abbreviation-\(index)", text: long))
        }
        let emptiedSnippets: [SnippetMenuEntry] = snippets.map { SnippetMenuEntry(Snippet(id: $0.id, name: " ", abbreviation: "", text: " ")) }
        @MainActor func menuModel(_ entries: [SnippetMenuEntry], query: String = "") -> SnippetMenuModel {
            let model = SnippetMenuModel(session: 1, entries: entries, choose: { _, _, _ in }, dismiss: { _ in })
            model.query = query
            return model
        }
        for dark in [false, true] {
            for (screenName, area) in screens {
                let menus: [(String, SnippetMenuModel, SnippetMenuModel?)] = [
                    ("snippets-40", menuModel(snippets), menuModel(emptiedSnippets)),
                    ("snippets-2", menuModel(Array(snippets.prefix(2))), menuModel(Array(emptiedSnippets.prefix(2)))),
                    ("snippets-none", menuModel([]), nil),
                    ("snippets-no-match", menuModel(snippets, query: "zzz"), nil),
                ]
                for (name, model, emptied) in menus {
                    let fit = SnippetMenuPanel.fit(model)
                    let size = NSSize(width: SnippetMenuView.width, height: 360)
                    let arrange: (NSPanel) -> Void = { SnippetMenuPanel.arrange(fit, on: $0, area: area) }
                    if let emptied {
                        add("\(name)-\(screenName)", fit, blank: SnippetMenuPanel.fit(emptied), minInk: 100, min: size,
                            max: NSSize(width: SnippetMenuView.width, height: 440), dark: dark, arrange: arrange)
                    } else {
                        add("\(name)-\(screenName)", fit, blank: PanelSizing.fit(Color.clear), minInk: 100, min: size,
                            max: NSSize(width: SnippetMenuView.width, height: 440), dark: dark, arrange: arrange)
                    }
                }
            }
        }
        for dark in [false, true] {
            for (screenName, area) in screens {
                let limit = NSSize(width: min(floor(area.width * 0.6), 460), height: floor(area.height * 0.8))
                for (name, content, w, h) in hints {
                    let fit = SequenceHintPanel.fit(content, area: area)
                    // Blank: the rule names emptied (the keys and the title stay): what differs is the names. No match: nothing at all.
                    let blank: PanelSizing.Fit<SequenceHintView>
                    if case .open(let leader, let typed, let rows, let more) = content {
                        let emptied = rows.map { SequenceHintContent.Row(key: $0.key, name: $0.name == nil ? nil : " ", count: $0.count) }
                        blank = SequenceHintPanel.fit(.open(leader: leader, typed: typed, rows: emptied, more: more), area: area)
                        add("\(name)-\(screenName)", fit, blank: blank, minInk: 60, min: NSSize(width: w, height: h), max: limit, dark: dark,
                            arrange: { SequenceHintPanel.arrange(fit, on: $0, area: area) })
                    } else {
                        add("\(name)-\(screenName)", fit, blank: PanelSizing.fit(Color.clear), minInk: 100, min: NSSize(width: w, height: h), max: limit,
                            dark: dark, arrange: { SequenceHintPanel.arrange(fit, on: $0, area: area) })
                    }
                }
                let big = NSSize(width: floor(area.width * 0.9), height: floor(area.height * 0.8))
                for (name, state, w, h) in states {
                    let fit = WindowSwitcher.fit(state, area: area)
                    if case .open(let list, let selected, let axis) = state, !list.isEmpty {
                        let emptied = list.map { WindowSwitchEntry(windowNumber: $0.windowNumber, pid: $0.pid, appName: " ", title: " ") }
                        let blank = WindowSwitcher.fit(.open(windows: emptied, selected: selected, axis: axis), area: area)
                        add("\(name)-\(screenName)", fit, blank: blank, minInk: 100, min: NSSize(width: w, height: h), max: big, dark: dark,
                            arrange: { WindowSwitcher.arrange(fit, on: $0, area: area) })
                    } else {
                        add("\(name)-\(screenName)", fit, blank: PanelSizing.fit(Color.clear), minInk: 100, min: NSSize(width: w, height: h), max: big,
                            dark: dark, arrange: { WindowSwitcher.arrange(fit, on: $0, area: area) })
                    }
                }
                _ = limit
                // The sign of a layer switched on by a tap (#114): a short key name and a long one.
                for (name, key) in [("layer-sign", "A"), ("layer-sign-long", "⇪ Caps Lock")] {
                    let fit = LayerSignPanel.fit(key, area: area)
                    add("\(name)-\(screenName)", fit, blank: PanelSizing.fit(Color.clear), minInk: 100, min: NSSize(width: 100, height: 40),
                        max: limit, dark: dark, arrange: { LayerSignPanel.arrange(fit, on: $0, area: area) })
                }
                // The hint of the protection from ⌘Q and ⌘W (#112): the longest of the four sentences has room.
                for (name, hint) in [("quit-hold", QuitHint(shortcut: .quit, mode: .hold, letter: "Q")),
                                     ("quit-twice", QuitHint(shortcut: .quit, mode: .pressTwice, letter: "Q")),
                                     ("close-hold", QuitHint(shortcut: .close, mode: .hold, letter: "W")),
                                     ("close-twice", QuitHint(shortcut: .close, mode: .pressTwice, letter: "W"))] {
                    let fit = QuitHintPanel.fit(hint.text, area: area)
                    add("\(name)-\(screenName)", fit, blank: QuitHintPanel.fit(" ", area: area), minInk: 100,
                        min: NSSize(width: 100, height: 30), max: limit, dark: dark,
                        arrange: { QuitHintPanel.arrange(fit, on: $0, area: area) })
                }
            }
            // The sign of a macro being recorded (#114): at its start and with the widest numbers.
            for (name, content) in [("macro-sign", MacroSignContent()), ("macro-sign-full", MacroSignContent(seconds: 60, steps: 200))] {
                let fit = MacroSign.fit(content)
                add(name, fit, blank: PanelSizing.fit(Color.clear), minInk: 100, min: NSSize(width: MacroSignView.width, height: 60),
                    max: NSSize(width: MacroSignView.width, height: 160), dark: dark,
                    arrange: { PanelSizing.apply(host: fit.host, size: fit.size, to: $0, wrap: { $0 }, origin: { _ in .zero }) })
            }
            // The cleaning lock (#112): the sign, and what stands on the black screens, with and without the button.
            for (name, content) in [("cleaning", CleaningContent(locksPointer: false, secondsLeft: 119, commandProgress: 0.5)),
                                    ("cleaning-all", CleaningContent(locksPointer: true, secondsLeft: 600, commandProgress: 0))] {
                let sign = CleaningSign.fit(content)
                add("\(name)-sign", sign, blank: PanelSizing.fit(Color.clear), minInk: 100,
                    min: NSSize(width: CleaningContentView.width, height: 150), max: NSSize(width: CleaningContentView.width, height: 440),
                    dark: dark, arrange: { CleaningSign.arrange(sign, on: $0, area: screens[1].1) })
                let black = PanelSizing.fit(CleaningContentView(content: content).background(Color.black))
                add("\(name)-black", black, blank: PanelSizing.fit(Color.clear), minInk: 100,
                    min: NSSize(width: CleaningContentView.width, height: 150), max: NSSize(width: CleaningContentView.width, height: 440),
                    dark: dark, arrange: { PanelSizing.apply(host: black.host, size: black.size, to: $0, wrap: { $0 }, origin: { _ in .zero }) })
            }
            for (name, text, w) in [("hud-text-short", "Tile left", CGFloat(60)), ("hud-text-long", "Open the project in the editor, then tile the windows", 150)] {
                let fit = HUD.fitText(text)
                add(name, fit, blank: HUD.fitText(" "), minInk: 100, min: NSSize(width: w, height: 24), dark: dark,
                    arrange: { HUD.arrange(fit.host, size: fit.size, on: $0, visible: screens[0].1) })
            }
            // What a quick action of a rule has to say (#172): one short sentence, and one that wraps.
            for (name, text, height) in [("hud-notice-short", "2 disks ejected.", CGFloat(30)),
                                         ("hud-notice-long", "macOS does not let Dexterity control System Events. Allow it in System Settings → Privacy & Security → Automation.", 50)] {
                let fit = HUD.fitNotice(text)
                add(name, fit, blank: HUD.fitNotice(" "), minInk: 100, min: NSSize(width: 100, height: height),
                    max: NSSize(width: 440, height: 130), dark: dark, arrange: { HUD.arrange(fit.host, size: fit.size, on: $0, visible: screens[0].1) })
            }
            // The label with the layout's short name (#110): the shortest and the widest.
            for (name, text) in [("layout-label", "DE"), ("layout-label-wide", "WWW")] {
                let fit = LayoutLabelPanel.fit(text)
                add(name, fit, blank: LayoutLabelPanel.fit(" "), minInk: 30, min: NSSize(width: 40, height: 24),
                    max: NSSize(width: 90, height: 40), dark: dark, arrange: { LayoutLabelPanel.arrange(fit, on: $0, at: .zero) })
            }
            // The panel of menu shortcuts (#113): few, five items, three hundred, one menu too long, an incomplete reading,
            // items that are off; on a large and on a small screen.
            for (screenName, area) in screens {
                for (name, content) in menuContents() {
                    let fit = MenuShortcutsPanel.fit(content, area: area)
                    add("menus-\(name)-\(screenName)", fit, blank: MenuShortcutsPanel.fit(emptied(content), area: area), minInk: 150,
                        min: NSSize(width: 300, height: 80), max: NSSize(width: area.width, height: area.height), dark: dark,
                        arrange: { MenuShortcutsPanel.arrange(fit, on: $0, area: area) })
                }
            }
            for (name, content, without) in menuParts() {
                let fit = MenuShortcutsPanel.fit(content, area: screens[0].1)
                add("menus-\(name)", fit, blank: MenuShortcutsPanel.fit(without, area: screens[0].1), minInk: 150,
                    min: NSSize(width: 300, height: 80), dark: dark, arrange: { MenuShortcutsPanel.arrange(fit, on: $0, area: screens[0].1) })
            }
            // The two notes at the foot, with nothing else in the panel: all the ink is theirs.
            for (name, list) in [("incomplete", MenuShortcutList(complete: false)),
                                 ("nothing-fits", MenuShortcutList(menus: [MenuShortcutSection(title: "", rows: (0..<300).map { _ in MenuShortcutRow(title: "", keys: "") })]))] {
                let fit = MenuShortcutsPanel.fit(MenuPanelContent(appName: "", list: list), area: screens[0].1)
                add("menus-only-note-\(name)", fit, blank: PanelSizing.fit(Color.clear), minInk: 150,
                    min: NSSize(width: 200, height: 40), dark: dark, arrange: { MenuShortcutsPanel.arrange(fit, on: $0, area: screens[0].1) })
            }
            for (name, indicator) in levels {
                let fit = HUD.fitLevel(indicator)
                add(name, fit, blank: PanelSizing.fit(Color.clear), minInk: 60, min: NSSize(width: 100, height: name == "level-unavailable" ? 58 : 24), dark: dark,
                    arrange: { HUD.arrange(fit.host, size: fit.size, on: $0, visible: screens[0].1) })
            }
        }
    }

    var failures = 0
    if let renderDirectory { try? FileManager.default.createDirectory(atPath: renderDirectory, withIntermediateDirectories: true) }
    for item in cases {
        var problems: [String] = []
        if !PanelSizing.isPlausible(item.size, limit: item.maxSize) { problems.append("implausible size") }
        if item.size.width < item.minSize.width || item.size.height < item.minSize.height { problems.append("smaller than \(item.minSize)") }
        // (a) The size is the height the content needs at the width the panel got, and (unless the width is at its limit) the width it likes.
        if let need = item.neededAtFinalWidth, item.size.height + 1 < need.height {
            problems.append("too short: the content needs \(Int(need.height)) at width \(Int(item.size.width)), the panel has \(Int(item.size.height))")
        }
        if let ideal = item.idealSize, item.size.width + 1 < ideal.width, item.size.width + 1 < (item.maxSize?.width ?? .infinity) {
            problems.append("too narrow: the content likes \(Int(ideal.width)), the panel has \(Int(item.size.width)) (limit \(Int(item.maxSize?.width ?? 0)))")
        }
        if let limit = item.maxSize, item.size.width + 1 < min(limit.width, item.idealSize?.width ?? 0) {
            problems.append("narrower than its limit while the content wants more")
        }
        // (b) The texts are really drawn: the render differs from the same content with its texts emptied.
        let ink = differingPixels(Loc.$override.withValue(language, operation: { item.render() }), Loc.$override.withValue(language, operation: { item.blank() }))
        if ink < item.minInk { problems.append("texts not drawn: \(ink) pixels differ from the emptied content, need \(item.minInk)") }
        // (c) The real `arrange` of the panel gives a panel of the measured size, on a panel that is never ordered in.
        problems += Loc.$override.withValue(language, operation: { item.arrange(NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)) })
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
    // A hint as tall as it may be stays on the screen (#129).
    let tight = CGRect(x: 0, y: 0, width: 1024, height: 400)
    let tallest = NSSize(width: 400, height: floor(tight.height * 0.8))
    if SequenceHintPanel.origin(for: tallest, area: tight).y + tallest.height > tight.maxY {
        print("FAIL a tall leader hint reaches past the top of the screen")
        failures += 1
    }
    print(failures == 0 ? "PanelCheck: \(cases.count) panels measured, all plausible" : "PanelCheck: \(failures) checks FAILED (\(cases.count) panels measured)")
    return failures == 0 ? 0 : 1
}

exit(MainActor.assumeIsolated { run() })
