import AppKit
import Observation
import SwiftUI

/// The chosen style and its colours as SwiftUI takes them (ADR-0070). `@Observable`: every view that read a value of `Look`
/// is drawn again when the style, the accent of macOS or Reduce Transparency changes, with no restart and nothing reset.
@Observable
final class LookStore: @unchecked Sendable {
    static let shared = LookStore()
    static let defaultsKey = "lookStyle"
    static let scaleKey = "interfaceScale"

    private(set) var choice = LookStyleChoice.fallback
    private(set) var scale = InterfaceScale.standard
    private(set) var theme = LookTheme(LookStyle.make(.fallback))
    /// Pictures drawn off screen have no desktop behind them: they give a drawn one.
    @ObservationIgnored var pictureWallpaper: (light: [Int], dark: [Int])?
    @ObservationIgnored private var defaults: UserDefaults?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The app: reads the stored choice (an unknown one is the default) and follows macOS's accent and accessibility.
    @MainActor func attach(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        choice = defaults.string(forKey: Self.defaultsKey).flatMap(LookStyleChoice.init(rawValue:)) ?? .fallback
        scale = InterfaceScale(rawValue: defaults.integer(forKey: Self.scaleKey)) ?? .standard
        rebuild()
        guard observers.isEmpty else { return }
        observers = [
            NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil,
                                                   queue: .main) { _ in LookStore.shared.rebuild() },
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
                queue: .main) { _ in LookStore.shared.rebuild() },
        ]
    }

    func choose(_ next: LookStyleChoice) {
        choice = next
        // Stored even when it is the default: a later change of default must not change somebody's choice.
        defaults?.set(next.rawValue, forKey: Self.defaultsKey)
        rebuild()
    }

    func choose(scale next: InterfaceScale) {
        scale = next
        defaults?.set(next.rawValue, forKey: Self.scaleKey)
    }

    private func rebuild() {
        var style = Self.resolved(choice)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { style = style.solid() }
        theme = LookTheme(style)
    }

    /// A style with this Mac's accent.
    static func resolved(_ choice: LookStyleChoice) -> LookStyle {
        LookStyle.make(choice).applying(accent: systemAccent)
    }

    private static var systemAccent: LookRGB {
        guard let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return LookRGB(0x007AFF) }
        return LookRGB(r: color.redComponent, g: color.greenComponent, b: color.blueComponent)
    }
}

/// A style's colours, each following light and dark.
struct LookTheme {
    let style: LookStyle

    init(_ style: LookStyle) { self.style = style }

    func color(_ path: KeyPath<LookColors, LookRGB>) -> Color {
        Self.dynamic(light: style.light[keyPath: path], dark: style.dark[keyPath: path])
    }

    static func dynamic(light: LookRGB, dark: LookRGB) -> Color {
        let lightColor = light.nsColor, darkColor = dark.nsColor
        return Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        })
    }
}

extension LookRGB {
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

/// The colours of the app's own windows (#180, ADR-0064, ADR-0070), in one place, for the chosen style; the menu takes its
/// colours from here too. Text on every surface has a contrast of at least 4.5 to 1 (AppCheck tests every style).
enum Look {
    static var style: LookStyle { LookStore.shared.theme.style }
    private static func color(_ path: KeyPath<LookColors, LookRGB>) -> Color { LookStore.shared.theme.color(path) }

    /// The window behind the cards.
    static var page: Color { color(\.page) }
    /// A section's own ground inside the window: in glass the window's one layer is enough.
    static var pageGround: Color { style.translucentPage ? .clear : page }
    static var sidebar: Color { color(\.sidebar) }
    static var card: Color { color(\.card) }
    /// A card's edge; some styles have none.
    static var edge: Color { color(\.edge) }
    /// The lines between parts.
    static var line: Color { color(\.line) }
    /// The edge of a button or a field.
    static var strongLine: Color { color(\.strongLine) }
    static var text: Color { color(\.text) }
    static var mid: Color { color(\.mid) }
    static var quiet: Color { color(\.quiet) }
    static var sidebarQuiet: Color { color(\.sidebarQuiet) }
    static var field: Color { color(\.field) }
    static var selection: Color { color(\.selection) }
    static var selectionText: Color { color(\.selectionText) }
    /// The accent as a fill, with `onAccent` text.
    static var accentFill: Color { color(\.accentFill) }
    static var onAccent: Color { color(\.onAccent) }
    /// The accent as text or a line.
    static var accentText: Color { color(\.accentText) }
    /// Fingers on a drawn trackpad and the dot of unsaved changes.
    static var dot: Color { color(\.dot) }
    static var switchOff: Color { color(\.switchOff) }
    static var knob: Color { color(\.knob) }
    static var button: Color { color(\.button) }
    static var key: Color { color(\.key) }
    static var warningFill: Color { color(\.warningFill) }
    static var warningLine: Color { color(\.warningLine) }
    static var warningText: Color { color(\.warningText) }
    /// The drawn fan (`FanRotor`), MacFanOverride's graphite and light themes.
    static let fanTrack = LookTheme.dynamic(light: LookRGB(0xDCDCE1), dark: LookRGB(0x3A3A40))
    static let fanWell = LookTheme.dynamic(light: LookRGB(0xF4F4F6), dark: LookRGB(0x1E1E21))
    static let fanBlade = LookTheme.dynamic(light: LookRGB(0x8C8C94), dark: LookRGB(0xC9C9CE))
    static let fanHub = LookTheme.dynamic(light: LookRGB(0xE5E5EA), dark: LookRGB(0x2E2E33))

    /// A section's colour as a fill under white text or a white symbol.
    static func hueFill(_ hue: LookHue) -> Color { LookTheme.dynamic(light: hue.rgb, dark: hue.rgb) }

    /// A tile's card: in its section's colour where the style says so.
    static func card(_ hue: LookHue?) -> Color {
        let style = style
        guard let hue, style.tint(dark: false) > 0 else { return card }
        return LookTheme.dynamic(light: style.tinted(hue, dark: false), dark: style.tinted(hue, dark: true))
    }

    /// A tile's pictures: a fill with white on it.
    static func tileFill(_ hue: LookHue?) -> Color {
        guard let hue, style.tint(dark: false) > 0 else { return accentFill }
        return LookTheme.dynamic(light: LookStyle.fill(accent: hue.rgb).fill, dark: LookStyle.fill(accent: hue.rgb).fill)
    }

    static func tileOnFill(_ hue: LookHue?) -> Color {
        hue != nil && style.tint(dark: false) > 0 ? Color.white : onAccent
    }

    /// A tile's pictures: text, lines and dots.
    static func tileDot(_ hue: LookHue?) -> Color {
        let style = style
        guard let hue, style.tint(dark: false) > 0 else { return dot }
        let light = hue.rgb.readable(on: [style.tinted(hue, dark: false)], towards: .black)
        let dark = hue.rgb.readable(on: [style.tinted(hue, dark: true)], towards: .white)
        return LookTheme.dynamic(light: light, dark: dark)
    }
}

/// The type and the measures of the windows, in one place. Nothing is smaller than 12.
extension Look {
    static var titleFont: Font { Font.system(size: style.titleSize, weight: .bold) }
    static let cardTitleFont = Font.system(size: 14, weight: .semibold)
    static let textFont = Font.system(size: 13)
    static let noteFont = Font.system(size: 12)
    /// Readings and counts.
    static var numberFont: Font { style.monoNumbers ? .system(size: 12, design: .monospaced) : noteFont.monospacedDigit() }

    /// Between cards.
    static var spacing: CGFloat { style.spacing }
    static var cardRadius: CGFloat { style.cardRadius }
    static var controlRadius: CGFloat { style.controlRadius }
    static var rowRadius: CGFloat { style.rowRadius }
    /// Left and right of a section: its title, its chips and its cards begin here.
    static let pageMargin: CGFloat = 20
    /// The widest a section page is; it begins at the left edge and is not centred.
    static let contentWidth: CGFloat = 860
    /// The widest a grouped form is, its own margins included: macOS caps the rows at about 700 and centres them in anything wider.
    static let formWidth: CGFloat = 744
}
