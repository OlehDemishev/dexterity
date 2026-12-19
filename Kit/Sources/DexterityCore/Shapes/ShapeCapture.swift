import Foundation

/// What came of one touch while a new shape is being recorded (ADR-0046).
public enum ShapeCaptureResult: Hashable, Sendable {
    /// A drawing that passed every check a shape's drawing must pass: as a sample, in the unit box (y up).
    case drawn([ShapePoint])
    /// A drawing that did not, and why (too short, too small, a straight line, too slow, a click).
    case rejected(GestureMiss)
}

/// Looks at the touches of every device while the "New Shape…" sheet is open (ADR-0046) and says what each drawing was.
/// It draws with one finger, with any keys held or none, or with 3, 4 or 5 fingers: whatever is drawn counts, as long as it
/// passes the same checks as a drawing that runs a rule (length, size, not a straight line, time, no button pressed).
/// Two fingers are a scroll and never a drawing. It compares nothing and fires nothing.
///
/// Not thread-safe: the input thread only (ADR-0006). One touch gives one result, when the fingers lift.
public final class ShapeCapture {
    private final class Touch {
        var touching = false
        let recognizers: [ShapeRecognizer]

        init(device: TouchDevice?, settings: GestureSettings) {
            recognizers = [1, 3, 4, 5].map { ShapeRecognizer(capturingWith: $0, device: device, settings: settings) }
        }
    }

    private var settings: GestureSettings
    private var devices: [Int: TouchDevice] = [:]
    private var touches: [Int: Touch] = [:]
    private let unnamedKey = -1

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
    }

    /// One frame. Returns what the touch was when this frame lifted its fingers; nil otherwise (also for a touch no drawing
    /// began in: a scroll, a rest).
    public func process(_ frame: TouchFrame) -> ShapeCaptureResult? {
        let key = frame.device ?? unnamedKey
        if frame.device != nil, devices[key] == nil { return nil }
        if frame.touches.isEmpty {
            guard let touch = touches[key], touch.touching else { return nil }
            touch.touching = false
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
