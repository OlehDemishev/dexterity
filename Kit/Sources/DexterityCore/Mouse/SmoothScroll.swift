import Foundation

/// The glide of a smooth wheel (ADR-0067 points 3 and 4). Given distances and times, never a clock. Distances in pixels.
public struct SmoothScroll {
    public static let tick = 1.0 / 120
    /// Never goes on longer than this after the last step.
    public static let longest = 1.0
    private static let share = 0.18

    private var left = (x: 0.0, y: 0.0)
    private var last = 0.0

    public init() {}

    public var isMoving: Bool { left.x != 0 || left.y != 0 }

    /// A step of the wheel. The wheel turning the other way ends what was left.
    public mutating func add(x: Double, y: Double, at time: Double) {
        left.x = left.x * x < 0 ? x : left.x + x
        left.y = left.y * y < 0 ? y : left.y + y
        last = time
    }

    /// Whole pixels to move now.
    public mutating func step(at time: Double) -> (x: Int, y: Int) {
        if time - last >= Self.longest {
            end()
            return (0, 0)
        }
        func take(_ value: inout Double) -> Int {
            guard value != 0 else { return 0 }
            let part = max(1, (abs(value) * Self.share).rounded())
            let moved = abs(value) <= part ? value.rounded() : (value < 0 ? -part : part)
            value = abs(value) <= part ? 0 : value - moved
            return Int(moved)
        }
        return (take(&left.x), take(&left.y))
    }

    public mutating func end() { left = (0, 0) }
}
