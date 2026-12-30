import AppKit
import SwiftUI

/// The colours of the app's own windows (#180, ADR-0064), light and dark, in one place; the menu takes its accent from here.
/// Neutral graphite surfaces and one teal accent.
/// Text on every surface has a contrast of at least 4.5 to 1.
enum Look {
    /// The window behind the cards.
    static let page = dynamic(light: 0xF5F5F7, dark: 0x1B1B1E)
    static let sidebar = dynamic(light: 0xEAEAEE, dark: 0x232327)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x26262A)
    /// A card's edge and the lines between parts.
    static let line = dynamic(light: 0xE1E1E6, dark: 0x37373D)
    /// The edge of a button or a field.
    static let strongLine = dynamic(light: 0xC6C6CC, dark: 0x4A4A52)
    static let text = dynamic(light: 0x1D1D1F, dark: 0xF2F2F7)
    static let mid = dynamic(light: 0x3A3A3F, dark: 0xD1D1D6)
    static let quiet = dynamic(light: 0x5C5C64, dark: 0xA1A1A8)
    static let field = dynamic(light: 0xFFFFFF, dark: 0x1E1E21)
    static let selection = dynamic(light: 0x0F766E, dark: 0x134E4A)
    static let selectionText = dynamic(light: 0xFFFFFF, dark: 0xE6FFFB)
    /// The accent as a fill, with white text, the same in light and dark.
    static let accentFill = Color(nsColor: color(0x0F766E))
    /// The accent as text or a line.
    static let accentText = dynamic(light: 0x0F766E, dark: 0x5EEAD4)
    /// Fingers on a drawn trackpad and the dot of unsaved changes.
    static let dot = dynamic(light: 0x0F766E, dark: 0x2DD4BF)
    static let switchOff = dynamic(light: 0xB8B8BF, dark: 0x55555C)
    static let knob = dynamic(light: 0xFFFFFF, dark: 0xE6FFFB)
    static let button = dynamic(light: 0xEBEBEF, dark: 0x333338)
    static let warningFill = dynamic(light: 0xFFF6DC, dark: 0x2A1F08)
    static let warningLine = dynamic(light: 0xE8CF86, dark: 0x5C4410)
    /// The drawn fan (`FanRotor`), MacFanOverride's graphite and light themes.
    static let fanTrack = dynamic(light: 0xDCDCE1, dark: 0x3A3A40)
    static let fanWell = dynamic(light: 0xF4F4F6, dark: 0x1E1E21)
    static let fanBlade = dynamic(light: 0x8C8C94, dark: 0xC9C9CE)
    static let fanHub = dynamic(light: 0xE5E5EA, dark: 0x2E2E33)
    static let warningText = dynamic(light: 0x7A5200, dark: 0xFCD34D)

    static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func dynamic(light: Int, dark: Int) -> Color {
        let lightColor = color(light), darkColor = color(dark)
        return Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        })
    }
}

/// The type and the measures of the windows, in one place. Nothing is smaller than 12.
extension Look {
    static let titleFont = Font.system(size: 22, weight: .bold)
    static let cardTitleFont = Font.system(size: 14, weight: .semibold)
    static let textFont = Font.system(size: 13)
    static let noteFont = Font.system(size: 12)

    /// Between cards.
    static let spacing: CGFloat = 10
    static let cardRadius: CGFloat = 12
    /// Left and right of a section: its title, its chips and its cards begin here.
    static let pageMargin: CGFloat = 20
    /// The widest a section page is; it begins at the left edge and is not centred.
    static let contentWidth: CGFloat = 860
    /// The widest a grouped form is, its own margins included: macOS caps the rows at about 700 and centres them in anything wider.
    static let formWidth: CGFloat = 744
}
