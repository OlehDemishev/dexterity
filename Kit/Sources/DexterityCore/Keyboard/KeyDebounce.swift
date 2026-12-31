import Foundation

/// A worn keyboard's switch can let go and press again within a few thousandths of a second, which types a letter twice (#112).
/// A press that comes that soon after the same key was let go is dropped, together with its up. Nothing is remembered but,
/// for each key, when it was last let go.
public struct KeyDebounce: Sendable {
    /// The choices the settings offer, in seconds.
    public static let choices: [TimeInterval] = [0.02, 0.03, 0.05, 0.08]

    public let window: TimeInterval
    private var letGo: [UInt16: TimeInterval] = [:]
    private var dropped: Set<UInt16> = []

    public init(window: TimeInterval) { self.window = window }

    /// A key went down or up at `time`. False: the event goes no further.
    public mutating func passes(_ code: UInt16, down: Bool, isRepeat: Bool, at time: TimeInterval) -> Bool {
        guard down else {
            letGo[code] = time
            return dropped.remove(code) == nil
        }
        if isRepeat {
            // The key is held after all: from here on it is a press like any other, and its up goes on.
            dropped.remove(code)
            return true
        }
        dropped.remove(code)
        if let last = letGo[code], time >= last, time - last < window {
            dropped.insert(code)
            return false
        }
        return true
    }

    /// Events were missed: nothing known holds any more.
    public mutating func forget() {
        letGo = [:]
        dropped = []
    }
}
