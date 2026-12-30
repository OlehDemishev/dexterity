import Foundation

/// Where a window dragged by the pointer goes (ADR-0066 point 2). Accessibility coordinates: y grows downwards.
public struct WindowDragGeometry: Equatable, Sendable {
    public var start: CGRect
    public var pointer: CGPoint
    /// Resizing: the corner that follows the pointer, nearest to where the drag began. nil moves the window.
    public var corner: (right: Bool, bottom: Bool)? { resizes ? (right, bottom) : nil }
    private let resizes: Bool, right: Bool, bottom: Bool

    public static let smallest = CGSize(width: 100, height: 60)

    public init(window: CGRect, pointer: CGPoint, resizes: Bool) {
        start = window
        self.pointer = pointer
        self.resizes = resizes
        right = pointer.x >= window.midX
        bottom = pointer.y >= window.midY
    }

    /// The window's frame with the pointer at `point`. The opposite corner stays where it is while resizing.
    public func frame(at point: CGPoint) -> CGRect {
        let dx = point.x - pointer.x, dy = point.y - pointer.y
        guard resizes else { return start.offsetBy(dx: dx, dy: dy) }
        let width = max(Self.smallest.width, start.width + (right ? dx : -dx))
        let height = max(Self.smallest.height, start.height + (bottom ? dy : -dy))
        return CGRect(x: right ? start.minX : start.maxX - width, y: bottom ? start.minY : start.maxY - height,
                      width: width, height: height)
    }
}
