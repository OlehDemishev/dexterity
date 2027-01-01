import CoreGraphics
import Foundation

/// A corner or edge of a screen (ADR-0067 point 6).
public enum ScreenPlace: String, Codable, Hashable, Sendable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right
}

public enum ScreenPlaceAction: String, Codable, Hashable, Sendable, CaseIterable {
    /// The pointer rests in the corner or against the edge.
    case rest
    case wheelUp, wheelDown
}

public enum ScreenEdges {
    public static let restTime = 0.2
    /// How far along an edge its corner reaches: an edge is not the last bit before a corner.
    public static let cornerLength = 24.0

    /// Where the pointer is, y growing downwards. nil: in the middle, or on a side where another screen goes on.
    public static func place(x: Double, y: Double, screens: [CGRect]) -> ScreenPlace? {
        let point = CGPoint(x: x, y: y)
        func onScreen(_ point: CGPoint) -> Bool { screens.contains { $0.contains(point) } }
        // The pointer stops a fraction short of the far edges.
        guard let screen = screens.first(where: { $0.insetBy(dx: -1, dy: -1).contains(point) }) else { return nil }
        let left = x < screen.minX + 1 && !onScreen(CGPoint(x: screen.minX - 2, y: min(max(y, screen.minY), screen.maxY - 1)))
        let right = x >= screen.maxX - 1.5 && !onScreen(CGPoint(x: screen.maxX + 1, y: min(max(y, screen.minY), screen.maxY - 1)))
        let top = y < screen.minY + 1 && !onScreen(CGPoint(x: min(max(x, screen.minX), screen.maxX - 1), y: screen.minY - 2))
        let bottom = y >= screen.maxY - 1.5 && !onScreen(CGPoint(x: min(max(x, screen.minX), screen.maxX - 1), y: screen.maxY + 1))
        if top && left { return .topLeft }
        if top && right { return .topRight }
        if bottom && left { return .bottomLeft }
        if bottom && right { return .bottomRight }
        let acrossCorner = x < screen.minX + cornerLength || x >= screen.maxX - cornerLength
        let alongCorner = y < screen.minY + cornerLength || y >= screen.maxY - cornerLength
        if (top || bottom) && !acrossCorner { return top ? .top : .bottom }
        if (left || right) && !alongCorner { return left ? .left : .right }
        return nil
    }
}

/// When a resting pointer runs its rule: once, until it has left. Given places and times, never a clock.
public struct ScreenRest {
    public private(set) var place: ScreenPlace?
    public private(set) var deadline: Double?

    public init() {}

    public mutating func moved(to new: ScreenPlace?, at time: Double, restTime: Double = ScreenEdges.restTime) {
        guard new != place else { return }
        place = new
        deadline = new == nil ? nil : time + restTime
    }

    /// A button is down, or the engine stops looking: nothing runs until the pointer leaves and comes again.
    public mutating func cancel() { deadline = nil }

    public mutating func timeUp(at time: Double) -> ScreenPlace? {
        guard let due = deadline, time >= due else { return nil }
        deadline = nil
        return place
    }
}

extension ScreenPlace {
    public var title: String {
        switch self {
        case .topLeft: return Loc.string("top left corner", comment: "A corner of the screen, inside a longer phrase.")
        case .topRight: return Loc.string("top right corner", comment: "A corner of the screen, inside a longer phrase.")
        case .bottomLeft: return Loc.string("bottom left corner", comment: "A corner of the screen, inside a longer phrase.")
        case .bottomRight: return Loc.string("bottom right corner", comment: "A corner of the screen, inside a longer phrase.")
        case .top: return Loc.string("top edge", comment: "An edge of the screen, inside a longer phrase.")
        case .bottom: return Loc.string("bottom edge", comment: "An edge of the screen, inside a longer phrase.")
        case .left: return Loc.string("left edge", comment: "An edge of the screen, inside a longer phrase.")
        case .right: return Loc.string("right edge", comment: "An edge of the screen, inside a longer phrase.")
        }
    }
}
