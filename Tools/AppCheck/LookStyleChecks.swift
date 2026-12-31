import Foundation

/// The styles (ADR-0070): text contrast of every style, light and dark, and the stored choice.
let lookStyleChecks: [Check] = [
    Check(name: "styles: text reads at 4.5 to 1 on every surface, over any wallpaper, with any accent") { h in
        // macOS's accents: blue, purple, pink, red, orange, yellow, green, graphite.
        let accents = [0x007AFF, 0x953D96, 0xF74F9E, 0xE0383E, 0xF7821B, 0xFFC726, 0x62BA46, 0x8C8C8C]
        let wallpapers = [LookRGB.white, LookRGB.black, LookRGB(0xE0307A), LookRGB(0x0B7A3B)]
        for choice in LookStyleChoice.allCases {
            for accent in accents {
                let style = LookStyle.make(choice).applying(accent: LookRGB(accent))
                for dark in [false, true] {
                    let colors = style.colors(dark: dark)
                    var worst: [String: Double] = [:]
                    func check(_ name: String, _ text: LookRGB, on back: LookRGB) {
                        let ratio = text.over(back).contrast(back)
                        if ratio < 4.5 { worst[name] = min(worst[name] ?? ratio, ratio) }
                    }
                    for wallpaper in wallpapers {
                        for surface in style.surfaces(dark: dark, wallpaper: wallpaper) {
                            check("text", colors.text, on: surface)
                            check("mid", colors.mid, on: surface)
                            check("quiet", colors.quiet, on: surface)
                            check("accent text", colors.accentText, on: surface)
                        }
                        let sidebar = colors.sidebar.over(wallpaper)
                        check("sidebar text", colors.text, on: sidebar)
                        check("sidebar rows", colors.mid, on: sidebar)
                        check("sidebar headings", colors.sidebarQuiet, on: sidebar)
                        let page = colors.page.over(wallpaper), card = colors.card.over(page)
                        check("button", colors.text, on: colors.button.over(card))
                        check("button on the page", colors.text, on: colors.button.over(page))
                    }
                    check("on the accent", colors.onAccent, on: colors.accentFill)
                    check("selection", colors.selectionText, on: colors.selection)
                    check("warning", colors.warningText, on: colors.warningFill)
                    if style.tint(dark: dark) > 0 {
                        for hue in LookHue.allCases {
                            let fill = LookStyle.fill(accent: hue.rgb)
                            check("on \(hue)", fill.on, on: fill.fill)
                        }
                    }
                    for (name, ratio) in worst.sorted(by: { $0.key < $1.key }) {
                        h.expect(false, "\(choice) \(dark ? "dark" : "light"), accent \(String(accent, radix: 16)): \(name) \(ratio)")
                    }
                }
            }
        }
    },
    Check(name: "styles: stored, read again, an unknown one is Graphite, Graphite stores nothing") { h in
        MainActor.assumeIsolated {
            let suite = "app.dexterity.appcheck.\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: suite) else { return h.expect(false, "no defaults") }
            let store = LookStore()
            defer { defaults.removePersistentDomain(forName: suite) }
            store.attach(defaults: defaults)
            h.expect(store.choice == .graphite, "the start is not Graphite")
            store.choose(.air)
            h.expect(defaults.string(forKey: LookStore.defaultsKey) == "air" && store.theme.style.choice == .air, "Air was not kept")
            let again = LookStore()
            again.attach(defaults: defaults)
            h.expect(again.choice == .air, "Air was not read at launch")
            again.choose(.graphite)
            h.expect(defaults.string(forKey: LookStore.defaultsKey) == nil, "Graphite stayed stored")
            defaults.set("from a newer version", forKey: LookStore.defaultsKey)
            again.attach(defaults: defaults)
            h.expect(again.choice == .graphite, "an unknown style is not Graphite")
        }
    },
]
