import Foundation

/// One finger in normalized trackpad coordinates (0…1, origin bottom-left).
public struct TouchPoint: Codable, Hashable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// Everything the trackpad reported at one moment. An empty `touches` means all fingers lifted.
public struct TouchFrame: Codable, Hashable, Sendable {
    public var timestamp: Double
    public var touches: [TouchPoint]

    public init(timestamp: Double, touches: [TouchPoint]) {
        self.timestamp = timestamp
        self.touches = touches
    }

    public var centroid: (x: Double, y: Double) {
        guard !touches.isEmpty else { return (0, 0) }
        let n = Double(touches.count)
        return (touches.reduce(0) { $0 + $1.x } / n, touches.reduce(0) { $0 + $1.y } / n)
    }

    /// Mean distance of fingers from the centroid. Its change over time is a pinch.
    public var spread: Double {
        guard touches.count > 1 else { return 0 }
        let c = centroid
        let total = touches.reduce(0.0) { sum, t in
            let dx = t.x - c.x
            let dy = t.y - c.y
            return sum + (dx * dx + dy * dy).squareRoot()
        }
        return total / Double(touches.count)
    }
}
