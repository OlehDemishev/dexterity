import Foundation

/// Leaves out the contacts that are palms, before the arbiter, for one device's session (#62, ADR-0047). Not thread-safe:
/// the input thread only (ADR-0006), like the session it belongs to.
///
/// - A contact whose size reaches the mode's limit is a palm until it lifts, even if it shrinks.
/// - One that is a palm from its first frames (within `PalmRejection.landingWindow` of landing, before any gesture was
///   decided) is left out: the fingers beside it count as if it were not there.
/// - A finger that becomes a palm later ends the touch's gestures (`Result.turned`: the session abandons the touch):
///   changing the finger count in the middle of a gesture would invent one.
/// - A contact with no size is never a palm (old recordings, devices that say nothing).
///
/// With palm rejection off nothing here runs (`isOn`), and with it on a frame that holds no palm is handed on as it is: its
/// work is a pass over at most a dozen contacts in arrays that were reserved at the start.
final class PalmFilter {
    struct Result {
        /// What the arbiter sees: the frame without the palms.
        var frame: TouchFrame
        /// A finger became a palm on this frame, after the touch had begun to be decided.
        var turned: Bool
    }

    private var limit: Double?
    /// The palms among the contacts down now, in the order they became one.
    private(set) var palms: [Int] = []
    /// The contacts down now and when each was first seen.
    private var seen: [(id: Int, at: Double)] = []
    /// What the touch under way had, for the touch visualizer; they stay until all fingers lift.
    private(set) var leftOut = false
    private(set) var endedTheTouch = false

    init(mode: PalmRejection = .off) {
        palms.reserveCapacity(8)
        seen.reserveCapacity(16)
        configure(mode)
    }

    var isOn: Bool { limit != nil }

    /// A new mode: nothing is remembered. A palm that still rests is found again by its size on the next frame.
    func configure(_ mode: PalmRejection) {
        limit = mode.sizeLimit
        reset()
    }

    func reset() {
        palms.removeAll(keepingCapacity: true)
        seen.removeAll(keepingCapacity: true)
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
        guard let limit else { return Result(frame: frame, turned: false) }
        guard !frame.touches.isEmpty else {
            reset()
            return Result(frame: frame, turned: false)
        }
        forgetLifted(in: frame)
        var turned = false
        for touch in frame.touches {
            var landed = frame.timestamp
            if let index = seen.firstIndex(where: { $0.id == touch.id }) {
                landed = seen[index].at
            } else {
                seen.append((touch.id, frame.timestamp))
            }
            if palms.contains(touch.id) { continue }
            guard let size = touch.size, size >= limit else { continue }
            palms.append(touch.id)
            if !decided, frame.timestamp - landed <= PalmRejection.landingWindow {
                leftOut = true
            } else {
                turned = true
                endedTheTouch = true
            }
        }
        guard !palms.isEmpty else { return Result(frame: frame, turned: false) }
        var without = frame
        without.touches = frame.touches.filter { touch in !palms.contains(touch.id) }
        // No finger left: the touch is over for everything but the palm. What was said about it stays for the visualizer
        // until the palm lifts too.
        return Result(frame: without, turned: turned)
    }

    /// Contacts that are not in `frame` any more are gone: their palm status and landing time with them.
    private func forgetLifted(in frame: TouchFrame) {
        var index = seen.count - 1
        while index >= 0 {
            let id = seen[index].id
            if !frame.touches.contains(where: { $0.id == id }) { seen.remove(at: index) }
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
