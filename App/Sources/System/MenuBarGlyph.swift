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

extension MenuBarGlyph {
    /// The icon (with its mark, when the Mac is held awake) and numbers beside it (#172), as one template image: digits of one
    /// width, so the icon does not move when a number changes.
    static func numbers(_ text: String, symbol: String, awake: Bool) -> NSImage {
        let size = NSFont.menuBarFont(ofSize: 0).pointSize
        let icon: NSImage
        if awake {
            icon = keepingAwake(symbol: symbol)
        } else {
            let plain = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
            icon = plain.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular)) ?? plain
        }
        let drawn = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: NSColor.black
        ])
        let textSize = drawn.size()
        let gap: CGFloat = 4
        let canvas = NSSize(width: ceil(icon.size.width + gap + textSize.width), height: ceil(max(icon.size.height, textSize.height)))
        let image = NSImage(size: canvas, flipped: false) { _ in
            icon.draw(in: NSRect(x: 0, y: (canvas.height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height))
            drawn.draw(at: NSPoint(x: icon.size.width + gap, y: (canvas.height - textSize.height) / 2))
            return true
        }
        image.isTemplate = true
        let base = icon.accessibilityDescription ?? "Dexterity"
        image.accessibilityDescription = "\(base), \(text)"
        return image
    }
}
