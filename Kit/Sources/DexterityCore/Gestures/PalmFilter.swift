import Foundation

/// Leaves out the contacts that are palms, before the arbiter, for one device's session (#62, ADR-0047). Not thread-safe:
/// the input thread only (ADR-0006), like the session it belongs to.
///
/// - A contact whose size reaches the mode's limit is a palm until it lifts, even if it shrinks.
/// - One that is a palm on its very first frame never reaches the arbiter, also while a gesture goes on: it was never there.
/// - A palm lands small and grows. A finger the arbiter has seen that becomes a palm within `PalmRejection.landingWindow`
///   of landing, before the touch was decided, is left out too and the arbiter starts the touch over with the fingers
///   beside it (`Action.restart`): its first frames would otherwise be a tap, a finger count or a jump of the centre of
///   their own. With no finger left nothing fires at all.
/// - A finger that becomes a palm later ends the touch's gestures (`Action.abandon`): nothing fires until the other
///   fingers have lifted; the palm then counts as not there, and new fingers beside it make gestures again.
/// - A contact with no size is never a palm (old recordings, devices that say nothing).
/// - A gap in time or time going backwards (a lift that was missed) forgets everything, as the arbiter does (rule 5, 6).
///
/// With palm rejection off nothing here runs (`isOn`), and with it on a frame that holds no palm is handed on as it is: its
/// work is a pass over at most a dozen contacts in arrays that were reserved at the start.
final class PalmFilter {
    /// What the arbiter has to do before it reads the filtered frame.
    enum Action {
        case none
        /// A finger the arbiter had seen was a palm from its first frames after all: start the touch over, as if the
        /// fingers beside it had landed now.
        case restart
        /// A finger became a palm later: the touch's gestures end here.
        case abandon
    }

    struct Result {
        /// What the arbiter sees: the frame without the palms.
        var frame: TouchFrame
        var action: Action
    }

    private var limit: Double?
    /// The palms among the contacts down now, in the order they became one.
    private(set) var palms: [Int] = []
    /// The fingers the arbiter has seen and that are down now, and when each was first seen.
    private var fingers: [(id: Int, at: Double)] = []
    private var lastTimestamp: Double?
    /// The newest frame left no finger for the arbiter: the touch's flags are said once and then forgotten.
    private var lastWasEmpty = false
    /// What the touch under way had, for the touch visualizer.
    private(set) var leftOut = false
    private(set) var endedTheTouch = false

    init(mode: PalmRejection = .off) {
        palms.reserveCapacity(8)
        fingers.reserveCapacity(16)
        limit = mode.sizeLimit
    }

    var isOn: Bool { limit != nil }

    /// A new mode: nothing is remembered. The same mode again (rules change, the configuration runs again) keeps what is
    /// known: a palm that rests must not be taken for a finger by a reload.
    func configure(_ mode: PalmRejection) {
        guard mode.sizeLimit != limit else { return }
        limit = mode.sizeLimit
        reset()
    }

    func reset() {
        palms.removeAll(keepingCapacity: true)
        fingers.removeAll(keepingCapacity: true)
        lastTimestamp = nil
        lastWasEmpty = false
        leftOut = false
        endedTheTouch = false
    }

    /// What the touch visualizer says about the touch under way: nil when palm rejection saw nothing.
    var readout: PalmReadout? {
        let readout = PalmReadout(ids: palms, leftOut: leftOut, endedTheTouch: endedTheTouch)
        return readout.isEmpty ? nil : readout
    }

    /// `decided`: the arbiter has decided the touch already (a gesture fired or began).
    func filter(_ frame: TouchFrame, decided: Bool) -> Result {
        guard let limit else { return Result(frame: frame, action: .none) }
        guard !frame.touches.isEmpty else {
            reset()
            return Result(frame: frame, action: .none)
        }
        // A lift was missed (frames stopped, or time went back): what was known about these ids is not to be trusted.
        if let last = lastTimestamp, frame.timestamp < last || frame.timestamp - last > GestureArbiter.staleFirstFrameGap {
            reset()
        }
        lastTimestamp = frame.timestamp
        // The others have lifted: what happened to that touch was said, the palm that rests is just not there.
        if lastWasEmpty {
            endedTheTouch = false
            leftOut = false
        }
        forgetLifted(in: frame)
        var action = Action.none
        for touch in frame.touches {
            if palms.contains(touch.id) { continue }
            let isPalm = touch.size.map { $0 >= limit } ?? false
            guard let index = fingers.firstIndex(where: { $0.id == touch.id }) else {
                if isPalm {
                    // On its very first frame: no recognizer ever saw it.
                    palms.append(touch.id)
                    leftOut = true
                } else {
                    fingers.append((touch.id, frame.timestamp))
                }
                continue
            }
            guard isPalm else { continue }
            let landed = fingers[index].at
            fingers.remove(at: index)
            palms.append(touch.id)
            if !decided, frame.timestamp - landed <= PalmRejection.landingWindow {
                leftOut = true
                if action == .none { action = .restart }
            } else {
                endedTheTouch = true
                action = .abandon
            }
        }
        guard !palms.isEmpty else {
            lastWasEmpty = false
            return Result(frame: frame, action: action)
        }
        var without = frame
        without.touches = frame.touches.filter { touch in !palms.contains(touch.id) }
        lastWasEmpty = without.touches.isEmpty
        return Result(frame: without, action: action)
    }

    /// Contacts that are not in `frame` any more are gone: their palm status and landing time with them.
    private func forgetLifted(in frame: TouchFrame) {
        var index = fingers.count - 1
        while index >= 0 {
            let id = fingers[index].id
            if !frame.touches.contains(where: { $0.id == id }) { fingers.remove(at: index) }
            index -= 1
        }
        index = palms.count - 1
        while index >= 0 {
            let id = palms[index]
            if !frame.touches.contains(where: { $0.id == id }) { palms.remove(at: index) }
            index -= 1
        }
    }
}
