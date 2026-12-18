import Foundation

/// What the touch visualizer draws (#54), in the surface's own space: x 0…1 from left to right, y 0…1 from
/// the bottom up, as the user sees the trackpad (`invertY` applied, the way the recognizers apply it). The
/// window only scales this into its view; every line and width comes from the recognizers' own values
/// (`TapZone`, `EdgeSlideSettings`).
public struct TouchSurface: Hashable, Sendable {
    /// A Magic Trackpad's proportions, for a device that does not report its size.
    public static let fallbackSize = (width: 160.0, height: 114.9)

    /// Surface size in millimetres; the fallback when the device does not report it.
    public var width: Double
    public var height: Double
    /// The device reported its size.
    public var sizeKnown: Bool
    public var invertY: Bool
    /// Width of each edge strip, 0…1 of the surface's width (`EdgeSlideSettings.Geometry.strip`).
    public var edgeStrip: Double
    /// A rule uses a corner or edge zone of taps (#55): the window draws them.
    public var borderZones: Bool
    /// The edge strips of the tap zones (`TapZoneSettings.border(for:)`).
    public var tapBorder: TapZone.Border

    public init(device: TouchDevice?, settings: GestureSettings, borderZones: Bool = false) {
        if let w = device?.width, let h = device?.height, w > 1, h > 1 {
            width = w
            height = h
            sizeKnown = true
        } else {
            width = Self.fallbackSize.width
            height = Self.fallbackSize.height
            sizeKnown = false
        }
        invertY = settings.invertY
        edgeStrip = settings.edgeSlide.geometry(for: device).strip
        self.borderZones = borderZones
        tapBorder = settings.taps.zones.border(for: device)
    }

    /// Width divided by height.
    public var aspectRatio: Double { width / height }

    /// Width of an edge strip in millimetres, when the device reports its size.
    public var edgeStripMM: Double? { sizeKnown ? edgeStrip * width : nil }

    public struct Point: Hashable, Sendable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Line: Hashable, Sendable {
        public var from: Point
        public var to: Point
    }

    public struct Rect: Hashable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// The line between the upper part and the lower one (`TapZone.splitY`).
    public var partLine: Line {
        Line(from: Point(x: 0, y: TapZone.splitY), to: Point(x: 1, y: TapZone.splitY))
    }

    /// The line between the left and the right quarters (`TapZone.splitX`), top to bottom.
    public var quarterLine: Line {
        Line(from: Point(x: TapZone.splitX, y: 0), to: Point(x: TapZone.splitX, y: 1))
    }

    /// The inner borders of the tap zones along the four edges (#55); where two cross is a corner. Empty
    /// unless a rule uses a corner or an edge: they would only clutter the drawing.
    public var borderZoneLines: [Line] {
        guard borderZones else { return [] }
        let x = tapBorder.x, y = tapBorder.y
        return [
            Line(from: Point(x: x, y: 0), to: Point(x: x, y: 1)),
            Line(from: Point(x: 1 - x, y: 0), to: Point(x: 1 - x, y: 1)),
            Line(from: Point(x: 0, y: y), to: Point(x: 1, y: y)),
            Line(from: Point(x: 0, y: 1 - y), to: Point(x: 1, y: 1 - y)),
        ]
    }

    /// The strips along the left and the right edge where an edge slide must land.
    public var edgeStrips: [Rect] {
        [Rect(x: 0, y: 0, width: edgeStrip, height: 1), Rect(x: 1 - edgeStrip, y: 0, width: edgeStrip, height: 1)]
    }

    /// Where a finger is, as the user sees it and the zones count it.
    public func position(of point: TouchPoint) -> Point {
        Point(x: point.x, y: invertY ? 1 - point.y : point.y)
    }

    /// The radius a finger is drawn with, in units of the surface's width. From its contact size (no unit;
    /// roughly 0…2 for a finger), 4 to 10 mm; 6 mm when the device does not report it.
    public func radius(of point: TouchPoint) -> Double {
        let mm = point.size.map { 4 + 3 * min(max($0, 0), 2) } ?? 6
        return mm / width
    }

    /// The largest rectangle with the surface's proportions inside `bounds`, centred. View coordinates
    /// (y down); `surfaceRect` maps a point of the surface into it.
    public func fitted(in bounds: Rect) -> Rect {
        guard bounds.width > 0, bounds.height > 0 else { return Rect(x: bounds.x, y: bounds.y, width: 0, height: 0) }
        var w = bounds.width
        var h = w / aspectRatio
        if h > bounds.height {
            h = bounds.height
            w = h * aspectRatio
        }
        return Rect(x: bounds.x + (bounds.width - w) / 2, y: bounds.y + (bounds.height - h) / 2, width: w, height: h)
    }

    /// A point of the surface (y up) in view coordinates (y down) inside `rect` from `fitted(in:)`.
    public static func viewPoint(_ point: Point, in rect: Rect) -> Point {
        Point(x: rect.x + point.x * rect.width, y: rect.y + (1 - point.y) * rect.height)
    }
}

/// The last positions of each finger, for a short trail (#54). Kept by the window, from the updates it
/// gets (at most one per screen refresh); forgotten when a new touch session begins or the window closes.
public struct TouchTrail: Hashable, Sendable {
    /// Positions kept per finger.
    public let length: Int
    public private(set) var session = 0
    /// Positions by finger id, oldest first, in the surface's space.
    public private(set) var paths: [Int: [TouchSurface.Point]] = [:]

    public init(length: Int = 12) {
        self.length = length
    }

    /// Adds the fingers of `update`. A new session starts the trail over; a finger that lifted keeps its
    /// trail until the session ends.
    public mutating func add(_ update: TouchVisualizerUpdate, on surface: TouchSurface) {
        if update.session != session {
            session = update.session
            paths = [:]
        }
        guard length > 0 else { return }
        for touch in update.frame.touches {
            var path = paths[touch.id] ?? []
            path.append(surface.position(of: touch))
            if path.count > length { path.removeFirst(path.count - length) }
            paths[touch.id] = path
        }
    }

    public mutating func clear() {
        paths = [:]
    }
}
