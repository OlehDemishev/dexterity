import Foundation

/// Which place a drag to an edge or a corner of a display means (ADR-0066 point 3). Accessibility coordinates: y grows
/// downwards.
public enum SnapZones {
    /// How near the edge the pointer has to be.
    public static let edge: CGFloat = 4
    /// How far from a corner, along the edge, still counts as the corner.
    public static let corner: CGFloat = 60

    /// The left and the right edge mean halves, the top edge the whole screen, a corner a quarter. The bottom edge
    /// alone means nothing: the Dock is there.
    public static func position(at point: CGPoint, screen: CGRect) -> SnapPosition? {
        let left = point.x <= screen.minX + edge, right = point.x >= screen.maxX - 1 - edge
        let top = point.y <= screen.minY + edge, bottom = point.y >= screen.maxY - 1 - edge
        let nearLeft = point.x <= screen.minX + corner, nearRight = point.x >= screen.maxX - corner
        let nearTop = point.y <= screen.minY + corner, nearBottom = point.y >= screen.maxY - corner
        if (left && nearTop) || (top && nearLeft) { return .topLeft }
        if (right && nearTop) || (top && nearRight) { return .topRight }
        if (left && nearBottom) || (bottom && nearLeft) { return .bottomLeft }
        if (right && nearBottom) || (bottom && nearRight) { return .bottomRight }
        if left { return .leftHalf }
        if right { return .rightHalf }
        if top { return .maximize }
        return nil
    }
}
