import Foundation

/// What came of one touch while a new shape is being recorded (ADR-0046).
public enum ShapeCaptureResult: Hashable, Sendable {
    /// A drawing that passed every check a shape's drawing must pass: as a sample, in the unit box (y up).
    case drawn([ShapePoint])
    /// A drawing that did not, and why (too short, too small, a straight line, too slow, a click).
    case rejected(GestureMiss)
}

/// The drawing that counts, as far as it has come, for the sheet to show while the fingers move (ADR-0046): the path in
/// the units of the trackpad's area (millimetres where the device says its size), y up from the bottom edge, in a box
/// `width` × `height`. Kept nowhere: the next one replaces it, the lift or the end drops it.
public struct ShapeLive: Hashable, Sendable {
    public var points: [ShapePoint]
    public var width: Double
    public var height: Double

    public init(points: [ShapePoint], width: Double, height: Double) {
        self.points = points
        self.width = width
        self.height = height
    }
}

/// Looks at the touches of every trackpad while the "New Shape…" sheet is open (ADR-0046) and says what each drawing was.
/// It draws with one finger while at least one of the modifier keys is held (the same ones for the whole drawing), or
/// with 3, 4 or 5 fingers: it must pass the same checks as a drawing that runs a rule (length, size, not a straight line,
/// time, no button pressed). One finger with no key is only pointing, and two fingers are a scroll: they give nothing, not
/// even a reason. A Magic Mouse is no drawing surface. It compares nothing and fires nothing.
///
/// Not thread-safe: the input thread only (ADR-0006). One touch gives one result, when the fingers lift.
public final class ShapeCapture {
    private final class Touch {
        var touching = false
        let device: TouchDevice?
        let recognizers: [ShapeRecognizer]

        init(device: TouchDevice?, settings: GestureSettings) {
            self.device = device
            recognizers = [1, 3, 4, 5].map { ShapeRecognizer(capturingWith: $0, device: device, settings: settings) }
        }
    }

    private var settings: GestureSettings
    private var devices: [Int: TouchDevice] = [:]
    private var touches: [Int: Touch] = [:]
    private let unnamedKey = -1
    /// The touch of the newest frame, for `isLive` and `live`.
    private var latest: Touch?

    public init(settings: GestureSettings) {
        self.settings = settings
    }

    public func setDevices(_ list: [TouchDevice]) {
        devices = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in touches.keys where id != unnamedKey && devices[id] == nil { touches[id] = nil }
    }

    /// Forgets every touch under way: a drawing half done is gone and never reported.
    public func reset() {
        touches.removeAll()
        latest = nil
    }

    /// A drawing that counts is under way on the newest touch: cheap, safe to ask for every frame.
    public var isLive: Bool { latest?.recognizers.contains { $0.isLive } ?? false }

    /// The path so far. Allocates: ask only when it is to be shown, a few times a frame at most.
    public var live: ShapeLive? {
        guard let touch = latest else { return nil }
        for recognizer in touch.recognizers {
            if let path = recognizer.livePath { return ShapeLive(points: path.points, width: path.width, height: path.height) }
        }
        return nil
    }

    /// One frame. Returns what the touch was when this frame lifted its fingers; nil otherwise (also for a touch no drawing
    /// began in: a scroll, a rest).
    public func process(_ frame: TouchFrame) -> ShapeCaptureResult? {
        let key = frame.device ?? unnamedKey
        if frame.device != nil, devices[key] == nil { return nil }
        // The same device check as the arbiter: a Magic Mouse has no drawing surface.
        if devices[key]?.kind == .magicMouse { return nil }
        if frame.touches.isEmpty {
            guard let touch = touches[key], touch.touching else { return nil }
            touch.touching = false
            latest = nil
            for recognizer in touch.recognizers where recognizer.state == .possible { recognizer.end(at: frame.timestamp) }
            return result(of: touch)
        }
        let touch: Touch
        if let known = touches[key] {
            touch = known
        } else {
            touch = Touch(device: devices[key], settings: settings)
            touches[key] = touch
        }
        latest = touch
        if !touch.touching {
            touch.touching = true
            touch.recognizers.forEach { $0.begin(at: frame) }
        }
        for recognizer in touch.recognizers where recognizer.state == .possible { recognizer.update(with: frame) }
        return nil
    }

    private func result(of touch: Touch) -> ShapeCaptureResult? {
        if let drawn = touch.recognizers.lazy.compactMap(\.captured).first { return .drawn(drawn) }
        // A touch of three fingers is also a one-finger drawing for the first frames: that recognizer fails with "a second
        // finger", which says nothing about the drawing. The first reason that does is the answer.
        for recognizer in touch.recognizers {
            // `outcome` is the reason of a drawing that began; `miss` also holds a touch refused before it did (a click).
            let reason: GestureMiss?
            if case .missed(let miss)? = recognizer.outcome { reason = miss } else { reason = recognizer.miss }
            guard let miss = reason else { continue }
            switch miss {
            case .shapeSecondFinger, .tooManyFingers, .tooFewFingers: continue
            default: return .rejected(miss)
            }
        }
        return nil
    }
}
