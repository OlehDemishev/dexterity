import Foundation

/// The label with the layout's short name (#110, ADR-0055 point 6): what the engine asks the app to show, and where it goes. Pure
/// geometry: Accessibility's rectangles have their origin at the top left of the primary screen (y down), screens and the pointer are
/// Cocoa's (origin bottom left of the primary screen, y up).
public struct LayoutLabel: Equatable, Sendable {
    /// The layout's short name, at most 3 characters.
    public var text: String
    public var place: LayoutLabelPlace
    /// The text cursor and the text field, in Accessibility coordinates; nil if unknown or not asked.
    public var caret: CGRect?
    public var field: CGRect?
    public var seconds: Double

    public init(text: String, place: LayoutLabelPlace, caret: CGRect? = nil, field: CGRect? = nil, seconds: Double) {
        self.text = text
        self.place = place
        self.caret = caret
        self.field = field
        self.seconds = seconds
    }
}

public enum LayoutLabelState: Equatable, Sendable {
    case show(LayoutLabel)
    case closed
}

public enum LayoutLabelPlacement {
    public struct Screen: Equatable, Sendable {
        public var frame: CGRect
        public var visible: CGRect

        public init(frame: CGRect, visible: CGRect) {
            self.frame = frame
            self.visible = visible
        }
    }

    /// Larger than this is not a text cursor (an app that answers with a selection's or a whole view's rectangle).
    public static let maxCaretSize = CGSize(width: 100, height: 200)
    static let minFieldSide: CGFloat = 8
    static let gap: CGFloat = 4

    /// The origin (Cocoa) of a label of `size`, or nil for no label. `screens[0]` is the primary screen.
    public static func origin(of label: LayoutLabel, size: CGSize, screens: [Screen], pointer: CGPoint) -> CGPoint? {
        guard let primary = screens.first else { return nil }
        switch label.place {
        case .off:
            return nil
        case .middle:
            let screen = screen(at: pointer, in: screens)
            return CGPoint(x: screen.visible.midX - size.width / 2, y: screen.visible.midY - size.height / 2)
        case .pointer:
            return atPointer(pointer, size: size, screens: screens)
        case .textCursor:
            let height = primary.frame.height
            if let caret = label.caret.flatMap({ usableCaret($0, primaryHeight: height, screens: screens) }) {
                return under(caret.rect, size: size, in: caret.screen.visible)
            }
            if let field = label.field.flatMap({ usableField($0, primaryHeight: height, screens: screens) }) {
                return under(field.rect, size: size, in: field.screen.visible)
            }
            return atPointer(pointer, size: size, screens: screens)
        }
    }

    static func cocoa(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func isFinite(_ r: CGRect) -> Bool {
        r.origin.x.isFinite && r.origin.y.isFinite && r.size.width.isFinite && r.size.height.isFinite
    }

    /// A caret may have no width; it has a height.
    private static func usableCaret(_ ax: CGRect, primaryHeight: CGFloat, screens: [Screen]) -> (rect: CGRect, screen: Screen)? {
        guard isFinite(ax), ax.size.height > 0, ax.size.width >= 0,
              ax.size.width <= maxCaretSize.width, ax.size.height <= maxCaretSize.height else { return nil }
        let rect = cocoa(ax, primaryHeight: primaryHeight)
        let middle = CGPoint(x: rect.minX, y: rect.midY)
        guard let screen = screens.first(where: { contains($0.frame, middle) }) else { return nil }
        return (rect, screen)
    }

    private static func usableField(_ ax: CGRect, primaryHeight: CGFloat, screens: [Screen]) -> (rect: CGRect, screen: Screen)? {
        guard isFinite(ax), ax.size.width >= minFieldSide, ax.size.height >= minFieldSide else { return nil }
        let rect = cocoa(ax, primaryHeight: primaryHeight)
        let middle = CGPoint(x: rect.midX, y: rect.midY)
        guard let screen = screens.first(where: { contains($0.frame, middle) }),
              rect.width <= screen.frame.width, rect.height <= screen.frame.height else { return nil }
        return (rect, screen)
    }

    /// Edges count as inside.
    private static func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
    }

    private static func screen(at point: CGPoint, in screens: [Screen]) -> Screen {
        if let screen = screens.first(where: { contains($0.frame, point) }) { return screen }
        func distance(_ s: Screen) -> CGFloat {
            let dx = max(s.frame.minX - point.x, 0, point.x - s.frame.maxX)
            let dy = max(s.frame.minY - point.y, 0, point.y - s.frame.maxY)
            return dx * dx + dy * dy
        }
        return screens.min { distance($0) < distance($1) } ?? screens[0]
    }

    /// Below `rect`, or above it where there is no room below; inside the visible screen.
    private static func under(_ rect: CGRect, size: CGSize, in visible: CGRect) -> CGPoint {
        var y = rect.minY - gap - size.height
        if y < visible.minY { y = rect.maxY + gap }
        return clamp(CGPoint(x: rect.minX, y: y), size: size, to: visible)
    }

    private static func atPointer(_ pointer: CGPoint, size: CGSize, screens: [Screen]) -> CGPoint {
        let visible = screen(at: pointer, in: screens).visible
        return clamp(CGPoint(x: pointer.x + 12, y: pointer.y - 12 - size.height), size: size, to: visible)
    }

    private static func clamp(_ origin: CGPoint, size: CGSize, to visible: CGRect) -> CGPoint {
        CGPoint(x: max(visible.minX, min(origin.x, visible.maxX - size.width)),
                y: max(visible.minY, min(origin.y, visible.maxY - size.height)))
    }
}
