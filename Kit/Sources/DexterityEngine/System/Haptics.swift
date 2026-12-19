import AppKit
import DexterityCore

/// A tap of the trackpad for what Dexterity does (#62, ADR-0047). The engine decides when (`Engine.playRuleHaptic`,
/// `playStepHaptic`); this only plays. The default in `EngineDependencies` is silent, so a test never moves a real actuator;
/// tests pass a fake that counts.
protocol HapticPlaying: AnyObject, Sendable {
    /// One tap. Any thread; never blocks.
    func play()
}

/// Plays nothing: the default outside `EngineDependencies.live`.
final class NoHaptics: HapticPlaying {
    func play() {}
}

/// macOS's public `NSHapticFeedbackManager` only (ADR-0047), on main, at most one tap every 0.05 s whichever thread asks.
/// macOS plays it only while a finger is on a Force Touch trackpad, so a gesture recognized at the lift may stay silent.
/// The private actuator calls are not used.
final class TrackpadHaptics: HapticPlaying, @unchecked Sendable {
    /// The shortest time between two taps, in seconds.
    static let minInterval: Double = 0.05

    private let lock = NSLock()
    private var last: Double?
    private let now: () -> Double
    private let perform: () -> Void

    /// `perform` is what is played, on main; tests give a counter, so no real actuator moves.
    init(now: @escaping () -> Double = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 },
         perform: @escaping () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }) {
        self.now = now
        self.perform = perform
    }

    func play() {
        // The time is taken inside the lock: two threads cannot both pass the limit with times read before it.
        lock.lock()
        let time = now()
        if let last, time - last < Self.minInterval, time >= last {
            lock.unlock()
            return
        }
        last = time
        lock.unlock()
        let perform = self.perform
        DispatchQueue.main.async { perform() }
    }
}
