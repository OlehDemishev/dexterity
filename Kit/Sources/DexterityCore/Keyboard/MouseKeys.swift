import Foundation

/// Mouse keys (#114, ADR-0061 part 1): the targets a layer's key can have beside another key, and the pure parts of what they do.
/// Nothing here has a clock or posts an event: the engine's `MouseKeyDriver` gives the times and does the posting.

/// What a layer's key does with the pointer. The raw value is what a remap's `to` says in the settings file: a name that no key
/// can have, so an older Dexterity keeps the remap as one with a key it does not know (no schema change).
public enum MouseKeyTarget: String, CaseIterable, Hashable, Codable, Sendable {
    case moveUp = "mouse.up"
    case moveDown = "mouse.down"
    case moveLeft = "mouse.left"
    case moveRight = "mouse.right"
    case scrollUp = "mouse.scrollup"
    case scrollDown = "mouse.scrolldown"
    case scrollLeft = "mouse.scrollleft"
    case scrollRight = "mouse.scrollright"
    case leftClick = "mouse.click"
    case rightClick = "mouse.rightclick"
    case middleClick = "mouse.middleclick"
    case slower = "mouse.slower"

    public var button: MouseKeyButton? {
        switch self {
        case .leftClick: return .left
        case .rightClick: return .right
        case .middleClick: return .middle
        default: return nil
        }
    }

    /// Right and down are positive (the screen's coordinates). (0, 0) for a target that does not move the pointer.
    var move: (x: Double, y: Double) {
        switch self {
        case .moveUp: return (0, -1)
        case .moveDown: return (0, 1)
        case .moveLeft: return (-1, 0)
        case .moveRight: return (1, 0)
        default: return (0, 0)
        }
    }

    /// The signs a scroll event has: up and left are positive. (0, 0) for a target that does not scroll.
    var scroll: (x: Double, y: Double) {
        switch self {
        case .scrollUp: return (0, 1)
        case .scrollDown: return (0, -1)
        case .scrollLeft: return (1, 0)
        case .scrollRight: return (-1, 0)
        default: return (0, 0)
        }
    }

    /// A direction of the pointer or of scrolling: something that goes on while the key is held.
    public var isMotion: Bool { move != (0, 0) || scroll != (0, 0) }

    public var title: String {
        switch self {
        case .moveUp: return Loc.string("Move Pointer Up", comment: "Mouse keys (a layer's key works as the mouse): the key moves the pointer up.")
        case .moveDown: return Loc.string("Move Pointer Down", comment: "Mouse keys (a layer's key works as the mouse): the key moves the pointer down.")
        case .moveLeft: return Loc.string("Move Pointer Left", comment: "Mouse keys (a layer's key works as the mouse): the key moves the pointer to the left.")
        case .moveRight: return Loc.string("Move Pointer Right", comment: "Mouse keys (a layer's key works as the mouse): the key moves the pointer to the right.")
        case .scrollUp: return Loc.string("Scroll Up", comment: "Mouse keys: the key scrolls up.")
        case .scrollDown: return Loc.string("Scroll Down", comment: "Mouse keys: the key scrolls down.")
        case .scrollLeft: return Loc.string("Scroll Left", comment: "Mouse keys: the key scrolls to the left.")
        case .scrollRight: return Loc.string("Scroll Right", comment: "Mouse keys: the key scrolls to the right.")
        case .leftClick: return Loc.string("Left Click", comment: "Mouse keys: the key is the left mouse button. Use macOS's word for a click.")
        case .rightClick: return Loc.string("Right Click", comment: "Mouse keys: the key is the right mouse button (secondary click).")
        case .middleClick: return Loc.string("Middle Click", comment: "Mouse keys: the key is the middle mouse button.")
        case .slower: return Loc.string("Move Slower", comment: "Mouse keys: while this key is held, the pointer and scrolling are slower.")
        }
    }
}

public enum MouseKeyButton: CaseIterable, Hashable, Sendable {
    case left, right, middle
}

/// How fast the pointer goes, once for all layers.
public struct MouseKeySpeed: Hashable, Sendable {
    public static let topRange: ClosedRange<Double> = 200...4000
    public static let defaultTop = 1200.0
    public static let rampRange: ClosedRange<Double> = 0.1...3
    public static let defaultRamp = 1.0

    /// Points a second.
    public var top: Double
    /// Seconds from the start of the movement until the top speed.
    public var ramp: Double

    public init(top: Double = defaultTop, ramp: Double = defaultRamp) {
        self.top = Self.clamped(top, Self.topRange, Self.defaultTop)
        self.ramp = Self.clamped(ramp, Self.rampRange, Self.defaultRamp)
    }

    static func clamped(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

/// Which directions are held, and how far to go in a time step. Pure: the time comes with each step.
public struct PointerMotion: Sendable {
    /// A press moves one point (scrolls `scrollNudge`) at once; only a key held longer than this goes on moving.
    public static let delay = 0.15
    public static let startSpeed = 60.0
    public static let startScrollSpeed = 150.0
    public static let topScrollSpeed = 1500.0
    public static let scrollNudge = 16
    public static let slowerFactor = 0.2
    /// The longest step that counts: a stalled thread never makes the pointer jump.
    public static let longestStep = 0.05

    /// Whole points to move (right and down positive) and to scroll (left and up positive).
    public struct Step: Equatable, Sendable {
        public var x = 0, y = 0, scrollX = 0, scrollY = 0
        public init(x: Int = 0, y: Int = 0, scrollX: Int = 0, scrollY: Int = 0) {
            self.x = x
            self.y = y
            self.scrollX = scrollX
            self.scrollY = scrollY
        }
        public var moves: Bool { x != 0 || y != 0 }
        public var scrolls: Bool { scrollX != 0 || scrollY != 0 }
    }

    public var speed: MouseKeySpeed
    public private(set) var held: Set<MouseKeyTarget> = []
    private var moveTime = 0.0, scrollTime = 0.0
    private var rest = (x: 0.0, y: 0.0, scrollX: 0.0, scrollY: 0.0)

    public init(speed: MouseKeySpeed = MouseKeySpeed()) { self.speed = speed }

    /// Whether something goes on while time passes.
    public var isMoving: Bool { held.contains(where: \.isMotion) }
    /// Whether a key that moves the pointer (not one that scrolls) is held.
    public var movesPointer: Bool { held.contains { $0.move != (0, 0) } }

    /// The key of `target` went down: the one point (or the small scroll) of a short press.
    public mutating func press(_ target: MouseKeyTarget) -> Step {
        guard held.insert(target).inserted else { return Step() }
        return Step(x: Int(target.move.x), y: Int(target.move.y),
                    scrollX: Int(target.scroll.x) * Self.scrollNudge, scrollY: Int(target.scroll.y) * Self.scrollNudge)
    }

    public mutating func release(_ target: MouseKeyTarget) {
        held.remove(target)
        if !held.contains(where: { $0.move != (0, 0) }) { moveTime = 0; rest.x = 0; rest.y = 0 }
        if !held.contains(where: { $0.scroll != (0, 0) }) { scrollTime = 0; rest.scrollX = 0; rest.scrollY = 0 }
    }

    public mutating func releaseAll() {
        held = []
        moveTime = 0
        scrollTime = 0
        rest = (0, 0, 0, 0)
    }

    public mutating func advance(_ seconds: Double) -> Step {
        let dt = seconds.isFinite ? min(max(seconds, 0), Self.longestStep) : 0
        let factor = held.contains(.slower) ? Self.slowerFactor : 1
        var step = Step()
        let move = direction { $0.move }
        if held.contains(where: { $0.move != (0, 0) }) {
            let distance = travel(from: moveTime, by: dt, start: min(Self.startSpeed, speed.top), top: speed.top) * factor
            moveTime += dt
            step.x = whole(&rest.x, move.x * distance)
            step.y = whole(&rest.y, move.y * distance)
        }
        let scroll = direction { $0.scroll }
        if held.contains(where: { $0.scroll != (0, 0) }) {
            let distance = travel(from: scrollTime, by: dt, start: Self.startScrollSpeed, top: Self.topScrollSpeed) * factor
            scrollTime += dt
            step.scrollX = whole(&rest.scrollX, scroll.x * distance)
            step.scrollY = whole(&rest.scrollY, scroll.y * distance)
        }
        return step
    }

    /// The held directions together, of length one (a diagonal is not faster); opposite ones cancel.
    private func direction(_ part: (MouseKeyTarget) -> (x: Double, y: Double)) -> (x: Double, y: Double) {
        var x = 0.0, y = 0.0
        for target in held {
            x += part(target).x
            y += part(target).y
        }
        let length = (x * x + y * y).squareRoot()
        return length > 0 ? (x / length, y / length) : (0, 0)
    }

    /// The distance between `time` and `time + dt` of holding: nothing during the delay, then a speed that grows evenly from `start`
    /// to `top` during the ramp. The integral itself, so the number of steps does not matter.
    private func travel(from time: Double, by dt: Double, start: Double, top: Double) -> Double {
        func distance(_ held: Double) -> Double {
            let t = held - Self.delay
            if t <= 0 { return 0 }
            let ramp = speed.ramp
            if t < ramp { return start * t + (top - start) * t * t / (2 * ramp) }
            return (start + top) * ramp / 2 + top * (t - ramp)
        }
        return distance(time + dt) - distance(time)
    }

    private func whole(_ rest: inout Double, _ add: Double) -> Int {
        rest += add
        let whole = rest.rounded(.towardZero)
        rest -= whole
        return Int(whole)
    }
}

/// Which of the three buttons Dexterity holds, and the click counts. Pure: the time, the place and the system's double-click time
/// are given.
public struct MouseButtonState: Sendable {
    /// Farther than this from the last press it is a new click, not a second one.
    public static let sameClickDistance = 4.0

    /// Held buttons, the first pressed first, with the click count their down had.
    public private(set) var held: [(button: MouseKeyButton, count: Int)] = []
    private var last: (button: MouseKeyButton, time: Double, x: Double, y: Double, count: Int)?

    public init() {}

    /// The button goes down: its click count, or nil if Dexterity already holds it (nothing to post).
    public mutating func press(_ button: MouseKeyButton, at time: Double, x: Double, y: Double, doubleClickTime: Double) -> Int? {
        guard !held.contains(where: { $0.button == button }) else { return nil }
        var count = 1
        if let last, last.button == button, time - last.time >= 0, time - last.time <= doubleClickTime,
           abs(last.x - x) <= Self.sameClickDistance, abs(last.y - y) <= Self.sameClickDistance {
            count = last.count + 1
        }
        last = (button, time, x, y, count)
        held.append((button, count))
        return count
    }

    /// The button goes up: the count its down had, or nil if Dexterity does not hold it (nothing to post: letting go twice is safe).
    public mutating func release(_ button: MouseKeyButton) -> Int? {
        guard let index = held.firstIndex(where: { $0.button == button }) else { return nil }
        return held.remove(at: index).count
    }

    /// The button a movement drags, if one is held.
    public var dragging: MouseKeyButton? { held.first?.button }
}

/// Keeps the pointer on the screens (global points, origin at the top left of the main display).
public enum ScreenClamp {
    /// Where the pointer goes: `point` if it lies on a screen; else as close as the screen it comes from allows, so it slides along
    /// an edge, also onto the screen beside it, and crosses no gap. A `from` on no screen: the nearest screen. No screens: `from`, it stands still.
    public static func clamp(_ point: CGPoint, from: CGPoint, screens: [CGRect]) -> CGPoint {
        let usable = screens.filter { $0.width >= 1 && $0.height >= 1 }
        guard !usable.isEmpty else { return from }
        func inside(_ rect: CGRect, _ p: CGPoint) -> Bool { p.x >= rect.minX && p.x <= rect.maxX - 1 && p.y >= rect.minY && p.y <= rect.maxY - 1 }
        if usable.contains(where: { inside($0, point) }) { return point }
        func closest(_ rect: CGRect, _ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, rect.minX), rect.maxX - 1), y: min(max(p.y, rect.minY), rect.maxY - 1))
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) }
        let home = usable.first { inside($0, from) }
            ?? usable.min { distance(closest($0, from), from) < distance(closest($1, from), from) }
        guard let home else { return from }
        let kept = closest(home, point)
        // Pushed into an edge at the seam of two screens: the direction that is free goes on.
        for slid in [CGPoint(x: point.x, y: kept.y), CGPoint(x: kept.x, y: point.y)] where usable.contains(where: { inside($0, slid) }) { return slid }
        return kept
    }
}

/// What the small sign shows while a layer is switched on by a tap of its key.
public struct LayerSignState: Equatable, Sendable {
    /// Only grows: an older state never replaces a newer one.
    public let generation: UInt64
    /// The layer key's name for people; nil when no layer is switched on.
    public let key: String?

    public init(generation: UInt64, key: String?) {
        self.generation = generation
        self.key = key
    }

    public static func title(_ key: String) -> String {
        Loc.format("Layer on %@ is on", key, comment: "Mouse keys and layers: title of the small sign on screen while a layer is switched on. %@ is the layer's key, as a menu shows it.")
    }

    public static func leave(_ key: String) -> String {
        Loc.format("Press %@ or Escape to switch it off", key, comment: "Mouse keys and layers: second line of the small sign, how to leave the switched-on layer. %@ is the layer's key.")
    }

    public static var offAnnouncement: String {
        Loc.string("The layer is off", comment: "Spoken by VoiceOver when a layer that was switched on by a tap goes off.")
    }
}
