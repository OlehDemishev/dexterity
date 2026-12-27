import AppKit

/// The menu bar icon with the small mark that says the Mac is held awake (#172): the same symbol, a dot at its lower right. A
/// template image, so macOS colours it for the light and the dark menu bar.
enum MenuBarGlyph {
    private static let dot: CGFloat = 5

    static func keepingAwake(symbol: String) -> NSImage {
        let size = NSFont.menuBarFont(ofSize: 0).pointSize
        let plain = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
        let base = plain.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular)) ?? plain
        let canvas = NSSize(width: base.size.width + 3, height: base.size.height)
        let image = NSImage(size: canvas, flipped: false) { _ in
            base.draw(in: NSRect(origin: .zero, size: base.size))
            let mark = NSRect(x: canvas.width - dot, y: 0, width: dot, height: dot)
            // A clear ring around the dot keeps it apart from the hand.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: mark.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: mark).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description(plain.accessibilityDescription ?? "Dexterity")
        return image
    }

    /// What VoiceOver says: what it said before, and that the Mac is held awake.
    static func description(_ base: String) -> String {
        String(localized: "\(base), keeping the Mac awake", comment: "VoiceOver label of the menu bar icon while the Mac is held awake. The value is the icon's usual description.")
    }
}
