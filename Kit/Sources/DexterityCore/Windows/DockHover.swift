import Foundation

/// When the pictures of an app's windows come and go as the pointer moves (ADR-0066 point 7). Pure: it is told where the
/// pointer is and says what to do; the caller keeps the time. All points and frames in one coordinate system.
public struct DockHover: Sendable {
    /// How long the pointer rests on an icon before its windows are shown, and how long it may be gone before they go.
    public static let rest: TimeInterval = 0.4
    public static let grace: TimeInterval = 0.3
    /// How far from a side or the bottom of a screen the Dock is looked for.
    public static let dockDepth: CGFloat = 140

    public enum Step: Equatable, Sendable {
        /// Nothing to change.
        case keep
        /// Start the rest timer anew: if it runs out, ask what is under the pointer.
        case rest
        /// Stop the rest timer.
        case cancelRest
        /// Start the timer that closes the pictures, if it is not running.
        case leave
        /// The pointer is back: stop the closing timer.
        case stay
    }

    /// The icon and the panel, while the pictures are shown.
    public private(set) var shown: (icon: CGRect, panel: CGRect)?

    public init() {}

    public mutating func moved(to point: CGPoint, screen: CGRect?) -> Step {
        if let shown {
            // The icon, the panel and the way between them.
            let way = shown.icon.union(shown.panel).insetBy(dx: -8, dy: -8)
            if shown.panel.insetBy(dx: -8, dy: -8).contains(point) || shown.icon.insetBy(dx: -4, dy: -4).contains(point) { return .stay }
            if way.contains(point), !Self.nearEdge(point, screen: screen) { return .stay }
            return .leave
        }
        return Self.nearEdge(point, screen: screen) ? .rest : .cancelRest
    }

    public mutating func show(icon: CGRect, panel: CGRect) { shown = (icon, panel) }

    public mutating func close() { shown = nil }

    static func nearEdge(_ point: CGPoint, screen: CGRect?) -> Bool {
        guard let screen, screen.insetBy(dx: -1, dy: -1).contains(point) else { return false }
        return point.x - screen.minX < dockDepth || screen.maxX - point.x < dockDepth
            // The bottom, in coordinates whose origin is at the top left.
            || screen.maxY - point.y < dockDepth
    }

    /// Where a panel of `size` goes for an icon of the Dock: above it, or beside it when the Dock is at a side; always on the screen.
    public static func place(_ size: CGSize, icon: CGRect, screen: CGRect) -> CGRect {
        var origin: CGPoint
        let bottom = screen.maxY - icon.maxY, left = icon.minX - screen.minX, right = screen.maxX - icon.maxX
        if bottom <= left && bottom <= right {
            origin = CGPoint(x: icon.midX - size.width / 2, y: icon.minY - 12 - size.height)
        } else if left <= right {
            origin = CGPoint(x: icon.maxX + 12, y: icon.midY - size.height / 2)
        } else {
            origin = CGPoint(x: icon.minX - 12 - size.width, y: icon.midY - size.height / 2)
        }
        origin.x = max(screen.minX + 8, min(origin.x, screen.maxX - 8 - size.width))
        origin.y = max(screen.minY + 8, min(origin.y, screen.maxY - 8 - size.height))
        return CGRect(origin: origin, size: size)
    }
}
