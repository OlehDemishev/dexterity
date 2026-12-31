import Foundation

/// The values of the selectable styles (ADR-0070, adds to ADR-0064): colours light and dark, radii, spacing and the few
/// switches a view may ask. Pure values, so AppCheck can test the contrast of every style. Views ask `Look`, never which style it is.

/// A colour as numbers, sRGB, with alpha.
struct LookRGB: Equatable {
    var r, g, b, a: Double

    init(_ hex: Int, _ alpha: Double = 1) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
        a = alpha
    }

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        (self.r, self.g, self.b, self.a) = (r, g, b, a)
    }

    static let white = LookRGB(0xFFFFFF)
    static let black = LookRGB(0x000000)

    /// This colour on a background that is solid.
    func over(_ back: LookRGB) -> LookRGB {
        LookRGB(r: r * a + back.r * (1 - a), g: g * a + back.g * (1 - a), b: b * a + back.b * (1 - a))
    }

    /// `amount` of the other colour, the rest of this one.
    func mixed(_ other: LookRGB, _ amount: Double) -> LookRGB {
        LookRGB(r: r + (other.r - r) * amount, g: g + (other.g - g) * amount, b: b + (other.b - b) * amount, a: a)
    }

    private var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// The contrast of two solid colours, 1 to 21.
    func contrast(_ other: LookRGB) -> Double {
        let (one, two) = (luminance, other.luminance)
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }

    /// Itself, or moved towards `end` until it reads on every one of the surfaces.
    func readable(on surfaces: [LookRGB], towards end: LookRGB, contrast wanted: Double = 4.5) -> LookRGB {
        for step in 0...100 {
            let tried = mixed(end, Double(step) / 100)
            if surfaces.allSatisfy({ tried.contrast($0) >= wanted }) { return tried }
        }
        return end
    }
}

/// The colour of a section where a style gives every section its own.
enum LookHue: CaseIterable, Hashable {
    case blue, purple, indigo, pink, orange, gray

    var rgb: LookRGB {
        switch self {
        case .blue: return LookRGB(0x0A7AE6)
        case .purple: return LookRGB(0x8E5CF0)
        case .indigo: return LookRGB(0x5E6AD2)
        case .pink: return LookRGB(0xD93D72)
        case .orange: return LookRGB(0xC66F00)
        case .gray: return LookRGB(0x74747D)
        }
    }
}

/// The colours of one appearance of one style.
struct LookColors: Equatable {
    var page, sidebar, card, edge, line, strongLine: LookRGB
    var text, mid, quiet, sidebarQuiet: LookRGB
    var field, button: LookRGB
    /// The keys of a drawn keyboard and the track of a bar.
    var key: LookRGB
    var selection, selectionText, accentFill, onAccent, accentText, dot: LookRGB
    var switchOff, knob: LookRGB
    var warningFill, warningLine, warningText: LookRGB
}

enum LookStyleChoice: String, CaseIterable, Hashable {
    case glass, graphite, system, air, instrument, sections

    /// With nothing stored, or a value this version does not know.
    static let fallback = LookStyleChoice.glass
}

struct LookStyle: Equatable {
    var choice: LookStyleChoice
    var light, dark: LookColors

    var cardRadius: CGFloat = 12
    var controlRadius: CGFloat = 7
    /// Rows of the lists and of the sidebar.
    var rowRadius: CGFloat = 8
    /// Between cards.
    var spacing: CGFloat = 12
    var tilePadding = CGSize(width: 14, height: 12)
    var titleSize: CGFloat = 22
    /// The system accent on switches, selection and pictures. Graphite keeps its teal.
    var usesSystemAccent = true
    var translucentSidebar = true
    /// The page too: the window is glass.
    var translucentPage = false
    /// Coloured squares behind the symbols of the sections.
    var badges = false
    /// The tiles of Overview take their section's colour: how much of it, light and dark. 0 = none.
    var tileTint: (light: Double, dark: Double) = (0, 0)
    /// The tiles of Overview are one grid with hairlines.
    var tileGrid = false
    var monoNumbers = false
    /// A card's shadow: blur radius, offset down and opacity.
    var shadow: (radius: CGFloat, y: CGFloat, light: Double, dark: Double) = (0, 0, 0, 0)
    /// A light upper edge on a card.
    var highlight = false

    static func == (one: LookStyle, two: LookStyle) -> Bool {
        one.choice == two.choice && one.light == two.light && one.dark == two.dark
    }

    func colors(dark isDark: Bool) -> LookColors { isDark ? dark : light }

    func tint(dark isDark: Bool) -> Double { isDark ? tileTint.dark : tileTint.light }

    /// The surfaces text stands on, as solid colours, over a wallpaper (it matters only where something is translucent).
    func surfaces(dark isDark: Bool, wallpaper: LookRGB) -> [LookRGB] {
        let colors = colors(dark: isDark)
        let page = colors.page.over(wallpaper)
        var list = [page, colors.card.over(page), colors.field.over(colors.card.over(page))]
        if tint(dark: isDark) > 0 {
            list += LookHue.allCases.map { tinted($0, dark: isDark).over(page) }
        }
        return list
    }

    /// A tile's fill in a section's colour.
    func tinted(_ hue: LookHue, dark isDark: Bool) -> LookRGB {
        colors(dark: isDark).card.mixed(hue.rgb, tint(dark: isDark))
    }

    /// The accent as a fill with what stands on it. A light accent (yellow, green) keeps its colour under black text; any other is
    /// darkened until white text reads.
    static func fill(accent: LookRGB) -> (fill: LookRGB, on: LookRGB) {
        if accent.contrast(.white) < 3 { return (accent, .black) }
        return (accent.readable(on: [.white], towards: .black), .white)
    }

    /// The style with the accent of macOS put in.
    func applying(accent: LookRGB) -> LookStyle {
        guard usesSystemAccent else { return self }
        var style = self
        for isDark in [false, true] {
            var colors = style.colors(dark: isDark)
            let fill = Self.fill(accent: accent)
            let wallpapers: [LookRGB] = [.white, .black]
            let surfaces = wallpapers.flatMap { style.surfaces(dark: isDark, wallpaper: $0) }
            colors.accentFill = fill.fill
            colors.onAccent = fill.on
            colors.selection = fill.fill
            colors.selectionText = fill.on
            colors.accentText = accent.readable(on: surfaces, towards: isDark ? .white : .black)
            colors.dot = colors.accentText
            if isDark { style.dark = colors } else { style.light = colors }
        }
        return style
    }

    /// Reduce Transparency: nothing lets the desktop through.
    func solid() -> LookStyle {
        var style = self
        style.translucentSidebar = false
        style.translucentPage = false
        for isDark in [false, true] {
            var colors = style.colors(dark: isDark)
            colors.page.a = 1
            colors.sidebar.a = 1
            colors.card = colors.card.over(colors.page)
            if isDark { style.dark = colors } else { style.light = colors }
        }
        return style
    }
}

// MARK: - The styles

extension LookStyle {
    static func make(_ choice: LookStyleChoice) -> LookStyle {
        switch choice {
        case .graphite: return graphite
        case .glass: return glass
        case .system: return system
        case .air: return air
        case .instrument: return instrument
        case .sections: return sections
        }
    }

    /// The look of ADR-0064, unchanged.
    private static var graphite: LookStyle {
        let light = LookColors(
            page: LookRGB(0xF5F5F7), sidebar: LookRGB(0xEAEAEE), card: LookRGB(0xFFFFFF), edge: LookRGB(0xE1E1E6),
            line: LookRGB(0xE1E1E6), strongLine: LookRGB(0xC6C6CC), text: LookRGB(0x1D1D1F), mid: LookRGB(0x3A3A3F),
            quiet: LookRGB(0x5C5C64), sidebarQuiet: LookRGB(0x5C5C64), field: LookRGB(0xFFFFFF), button: LookRGB(0xEBEBEF), key: LookRGB(0xEBEBEF),
            selection: LookRGB(0x0F766E), selectionText: LookRGB(0xFFFFFF), accentFill: LookRGB(0x0F766E), onAccent: .white,
            accentText: LookRGB(0x0F766E), dot: LookRGB(0x0F766E), switchOff: LookRGB(0xB8B8BF), knob: LookRGB(0xFFFFFF),
            warningFill: LookRGB(0xFFF6DC), warningLine: LookRGB(0xE8CF86), warningText: LookRGB(0x7A5200))
        let dark = LookColors(
            page: LookRGB(0x1B1B1E), sidebar: LookRGB(0x232327), card: LookRGB(0x26262A), edge: LookRGB(0x37373D),
            line: LookRGB(0x37373D), strongLine: LookRGB(0x4A4A52), text: LookRGB(0xF2F2F7), mid: LookRGB(0xD1D1D6),
            quiet: LookRGB(0xA1A1A8), sidebarQuiet: LookRGB(0xA1A1A8), field: LookRGB(0x1E1E21), button: LookRGB(0x333338), key: LookRGB(0x333338),
            selection: LookRGB(0x134E4A), selectionText: LookRGB(0xE6FFFB), accentFill: LookRGB(0x0F766E), onAccent: .white,
            accentText: LookRGB(0x5EEAD4), dot: LookRGB(0x2DD4BF), switchOff: LookRGB(0x55555C), knob: LookRGB(0xE6FFFB),
            warningFill: LookRGB(0x2A1F08), warningLine: LookRGB(0x5C4410), warningText: LookRGB(0xFCD34D))
        var style = LookStyle(choice: .graphite, light: light, dark: dark)
        style.rowRadius = 9
        style.spacing = 10
        style.usesSystemAccent = false
        style.translucentSidebar = false
        return style
    }

    /// The colours the five new styles share; each then changes its surfaces.
    private static func neutral(_ choice: LookStyleChoice) -> LookStyle {
        var style = graphite
        style.choice = choice
        style.usesSystemAccent = true
        style.translucentSidebar = true
        style.spacing = 12
        style.rowRadius = 10
        style.light.text = LookRGB(0x1D1D1F)
        style.light.mid = LookRGB(0x3C3C43)
        style.light.quiet = LookRGB(0x55555D)
        style.light.sidebarQuiet = LookRGB(0x4A4A52)
        style.light.sidebar = LookRGB(0xF3F3F7, 0.86)
        style.light.switchOff = LookRGB(0xC3C3CA)
        style.light.knob = .white
        style.dark.text = LookRGB(0xF5F5F7)
        style.dark.mid = LookRGB(0xD5D5DA)
        style.dark.quiet = LookRGB(0xB0B0B8)
        style.dark.sidebarQuiet = LookRGB(0xD0D0D6)
        style.dark.sidebar = LookRGB(0x26262B, 0.88)
        style.dark.switchOff = LookRGB(0x5A5A62)
        style.dark.knob = .white
        // The accent is macOS's: `applying(accent:)`. Until then, its blue.
        return style
    }

    private static func surfaces(_ colors: inout LookColors, page: LookRGB, card: LookRGB, edge: LookRGB, line: LookRGB,
                                 strongLine: LookRGB, field: LookRGB, button: LookRGB) {
        (colors.page, colors.card, colors.edge, colors.line) = (page, card, edge, line)
        (colors.strongLine, colors.field, colors.button) = (strongLine, field, button)
    }

    private static var glass: LookStyle {
        var style = neutral(.glass)
        style.cardRadius = 18
        style.controlRadius = 14
        style.rowRadius = 12
        style.translucentPage = true
        style.highlight = true
        style.shadow = (10, 6, 0.10, 0.22)
        surfaces(&style.light, page: LookRGB(0xEEEEF6, 0.80), card: LookRGB(0xFFFFFF, 0.72), edge: LookRGB(0xFFFFFF, 0.8),
                 line: LookRGB(0x000000, 0.10), strongLine: LookRGB(0x000000, 0.14), field: LookRGB(0xFFFFFF, 0.55),
                 button: LookRGB(0xFFFFFF, 0.65))
        surfaces(&style.dark, page: LookRGB(0x15151D, 0.78), card: LookRGB(0x24242E, 0.70), edge: LookRGB(0xFFFFFF, 0.18),
                 line: LookRGB(0xFFFFFF, 0.12), strongLine: LookRGB(0xFFFFFF, 0.19), field: LookRGB(0x000000, 0.30),
                 button: LookRGB(0xFFFFFF, 0.12))
        style.light.quiet = LookRGB(0x3C3C44)
        style.light.sidebar = LookRGB(0xFFFFFF, 0.80)
        style.light.sidebarQuiet = LookRGB(0x3C3C44)
        style.dark.quiet = LookRGB(0xD0D0D8)
        style.dark.sidebar = LookRGB(0x1A1A24, 0.80)
        style.dark.sidebarQuiet = LookRGB(0xD5D5DC)
        (style.light.key, style.dark.key) = (LookRGB(0x000000, 0.08), LookRGB(0xFFFFFF, 0.15))
        return style
    }

    private static var system: LookStyle {
        var style = neutral(.system)
        style.badges = true
        surfaces(&style.light, page: LookRGB(0xF2F2F6), card: .white, edge: LookRGB(0x000000, 0), line: LookRGB(0x000000, 0.10),
                 strongLine: LookRGB(0x000000, 0.10), field: LookRGB(0xF2F2F6), button: LookRGB(0xEFEFF3))
        surfaces(&style.dark, page: LookRGB(0x1E1E21), card: LookRGB(0x2B2B2F), edge: LookRGB(0xFFFFFF, 0),
                 line: LookRGB(0xFFFFFF, 0.10), strongLine: LookRGB(0xFFFFFF, 0.10), field: LookRGB(0x1E1E21),
                 button: LookRGB(0x3B3B41))
        (style.light.key, style.dark.key) = (LookRGB(0xE3E3E8), LookRGB(0x45454C))
        return style
    }

    private static var air: LookStyle {
        var style = neutral(.air)
        style.cardRadius = 20
        style.controlRadius = 9
        style.rowRadius = 11
        style.spacing = 16
        style.tilePadding = CGSize(width: 18, height: 16)
        style.titleSize = 26
        style.shadow = (12, 8, 0.09, 0.40)
        surfaces(&style.light, page: LookRGB(0xFBFBFD), card: .white, edge: LookRGB(0x000000, 0), line: LookRGB(0x000000, 0.06),
                 strongLine: LookRGB(0x000000, 0.08), field: LookRGB(0xF4F5F9), button: LookRGB(0xF1F1F5))
        surfaces(&style.dark, page: LookRGB(0x0F0F11), card: LookRGB(0x1C1C20), edge: LookRGB(0xFFFFFF, 0),
                 line: LookRGB(0xFFFFFF, 0.07), strongLine: LookRGB(0xFFFFFF, 0.09), field: LookRGB(0x111114),
                 button: LookRGB(0x2C2C32))
        (style.light.key, style.dark.key) = (LookRGB(0xE9EBF2), LookRGB(0x34343C))
        return style
    }

    private static var instrument: LookStyle {
        var style = neutral(.instrument)
        style.cardRadius = 6
        style.controlRadius = 5
        style.rowRadius = 6
        style.titleSize = 20
        style.tileGrid = true
        style.monoNumbers = true
        surfaces(&style.light, page: LookRGB(0xF6F6F7), card: LookRGB(0xFDFDFD), edge: LookRGB(0xD4D4D9),
                 line: LookRGB(0xD4D4D9), strongLine: LookRGB(0xC9C9CF), field: LookRGB(0xF0F0F2), button: .white)
        surfaces(&style.dark, page: LookRGB(0x161618), card: LookRGB(0x1C1C1F), edge: LookRGB(0x36363B),
                 line: LookRGB(0x36363B), strongLine: LookRGB(0x45454B), field: LookRGB(0x121214), button: LookRGB(0x29292D))
        (style.light.key, style.dark.key) = (LookRGB(0xDEDEE3), LookRGB(0x38383E))
        return style
    }

    private static var sections: LookStyle {
        var style = neutral(.sections)
        style.cardRadius = 16
        style.badges = true
        style.tileTint = (0.13, 0.20)
        surfaces(&style.light, page: LookRGB(0xF7F7FA), card: .white, edge: LookRGB(0x000000, 0), line: LookRGB(0x000000, 0.08),
                 strongLine: LookRGB(0x000000, 0.10), field: LookRGB(0xFFFFFF, 0.65), button: LookRGB(0xFFFFFF, 0.80))
        surfaces(&style.dark, page: LookRGB(0x141416), card: LookRGB(0x1E1E21), edge: LookRGB(0xFFFFFF, 0),
                 line: LookRGB(0xFFFFFF, 0.08), strongLine: LookRGB(0xFFFFFF, 0.14), field: LookRGB(0x000000, 0.30),
                 button: LookRGB(0xFFFFFF, 0.12))
        (style.light.key, style.dark.key) = (LookRGB(0x000000, 0.10), LookRGB(0xFFFFFF, 0.14))
        return style
    }
}
