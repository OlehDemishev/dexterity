import Foundation

/// What a mouse button does to start a rule (ADR-0067 points 1 and 2).
public enum MousePress: String, Codable, Hashable, Sendable, CaseIterable {
    case click, doubleClick, hold
    /// Held down and moved, then let go.
    case up, down, left, right

    public var isMovement: Bool { self == .up || self == .down || self == .left || self == .right }
}

/// The buttons a rule may start from, as events number them: 0 left and 1 right are never among them.
public enum MouseButtons {
    public static let numbers = 2...31
    public static let holdTime = 0.5
    public static let doubleClickWindow = 0.3
    public static let minMovement = 40.0

    /// The direction the hand moved in, y growing downwards. nil: not far enough, or between two directions.
    public static func direction(dx: Double, dy: Double) -> MousePress? {
        let (x, y) = (abs(dx), abs(dy))
        guard max(x, y) >= minMovement, max(x, y) >= 1.5 * min(x, y) else { return nil }
        if x > y { return dx > 0 ? .right : .left }
        return dy > 0 ? .down : .up
    }
}

/// Decides what a press of a button becomes. Given events and times, never a clock. One per engine; the input thread only.
///
/// A press is kept from the app only if a rule can run for it then, and its release follows it. A kept press that turns out
/// to be no gesture of a rule is given back as a click (`Output.click`).
public struct MouseButtonMachine {
    public enum Output: Equatable, Sendable {
        case fire(button: Int, press: MousePress, held: Set<KeyModifier>)
        /// Send the button's ordinary click: it was kept back for nothing.
        case click(button: Int)
    }

    private struct Down {
        var held: Set<KeyModifier>
        var wanted: Set<MousePress>
        var x, y: Double
        /// When a hold fires; nil without a hold rule, or once it cannot any more.
        var holdAt: Double?
        /// The press has already run its rule: only the release is left to keep.
        var done = false
        var second = false
    }

    private var downs: [Int: Down] = [:]
    /// A click that waits to see whether a second one follows.
    private var waiting: [Int: (held: Set<KeyModifier>, click: Bool, until: Double)] = [:]

    public init() {}

    /// The earliest time `timeUp` has something to do.
    public var deadline: Double? {
        (downs.values.compactMap(\.holdAt) + waiting.values.map(\.until)).min()
    }

    /// Whether the press is kept from the app. `wanted`: the presses a rule can run for now.
    public mutating func down(button: Int, held: Set<KeyModifier>, wanted: Set<MousePress>, x: Double, y: Double,
                              at time: Double) -> (swallow: Bool, outputs: [Output]) {
        var outputs: [Output] = []
        let first = waiting.removeValue(forKey: button)
        // The first click was waited for and this is no second one of it: it is settled now.
        if let first, first.held != held || !wanted.contains(.doubleClick) { outputs.append(settle(button, first)) }
        guard MouseButtons.numbers.contains(button), !wanted.isEmpty else { return (false, outputs) }
        var down = Down(held: held, wanted: wanted, x: x, y: y)
        down.second = first.map { $0.held == held && wanted.contains(.doubleClick) } ?? false
        if wanted.contains(.hold), !down.second { down.holdAt = time + MouseButtons.holdTime }
        downs[button] = down
        return (true, outputs)
    }

    /// Whether the release is kept from the app.
    public mutating func up(button: Int, x: Double, y: Double, at time: Double) -> (swallow: Bool, outputs: [Output]) {
        guard let down = downs.removeValue(forKey: button) else { return (false, []) }
        if down.done { return (true, []) }
        if down.second { return (true, [.fire(button: button, press: .doubleClick, held: down.held)]) }
        if down.wanted.contains(where: \.isMovement) {
            let moved = max(abs(x - down.x), abs(y - down.y)) >= MouseButtons.minMovement
            if let way = MouseButtons.direction(dx: x - down.x, dy: y - down.y), down.wanted.contains(way) {
                return (true, [.fire(button: button, press: way, held: down.held)])
            }
            // A movement that is no rule's: nothing is clicked where the pointer ended up.
            if moved { return (true, []) }
        }
        let click = down.wanted.contains(.click)
        if down.wanted.contains(.doubleClick) {
            waiting[button] = (down.held, click, time + MouseButtons.doubleClickWindow)
            return (true, [])
        }
        return (true, [click ? .fire(button: button, press: .click, held: down.held) : .click(button: button)])
    }

    /// The pointer as it is when a hold would fire: a hand that moved is not holding still.
    public mutating func timeUp(at time: Double, pointer: (x: Double, y: Double)) -> [Output] {
        var outputs: [Output] = []
        for (button, down) in downs {
            guard let holdAt = down.holdAt, time >= holdAt else { continue }
            downs[button]?.holdAt = nil
            if max(abs(pointer.x - down.x), abs(pointer.y - down.y)) >= MouseButtons.minMovement { continue }
            downs[button]?.done = true
            outputs.append(.fire(button: button, press: .hold, held: down.held))
        }
        for (button, first) in waiting where time >= first.until {
            waiting[button] = nil
            outputs.append(settle(button, first))
        }
        return outputs
    }

    /// Everything under way is forgotten; nothing is run or clicked. A kept press still keeps its release.
    public mutating func end() {
        waiting = [:]
        for button in downs.keys {
            downs[button]?.done = true
            downs[button]?.holdAt = nil
        }
    }

    private func settle(_ button: Int, _ first: (held: Set<KeyModifier>, click: Bool, until: Double)) -> Output {
        first.click ? .fire(button: button, press: .click, held: first.held) : .click(button: button)
    }
}
