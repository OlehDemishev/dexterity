import Foundation

/// One touch session per device (#53): each device has its own `GestureArbiter`, so two trackpads used
/// at once never mix their fingers, and a device that goes away takes its session with it.
///
/// - Frames name their device (`TouchFrame.device`). A frame of a device that is not in `devices` is
///   dropped: it is a late frame of a device that is gone, and must not start a session that never lifts.
/// - Frames without a device (recordings made before #53, tests) share one session of their own.
/// - `configure` and `reset` apply to every session; a session mid-touch stays silent until its own
///   fingers lift (GestureArbiter rule 4).
/// - A continuous gesture under way (ADR-0036) ends when its device goes, and on `configure` and `reset`:
///   those return its `ended` event, tagged with the device, so whoever follows it lets go.
/// - A tap that waits for a second one (GestureArbiter rule 9) is dropped, never fired, on the same occasions;
///   so is a hold whose fingers rest (rule 12): its recognizer goes with the reconfiguration or the session.
///
/// - With palm rejection on (`GestureSettings.palmRejection`, ADR-0047) each session has a `PalmFilter` in front of its
///   arbiter: the one place where palms are left out. Off, no frame is looked at for it. A Magic Mouse has none. The
///   recorder and the clicks read the frames before they get here, so they see every contact.
///
/// Not thread-safe: call it from the input thread only (ADR-0006).
public final class TouchSessions {
    public private(set) var devices: [Int: TouchDevice] = [:]
    private var arbiters: [Int: GestureArbiter] = [:]
    private var palmFilters: [Int: PalmFilter] = [:]
    private let unnamed: GestureArbiter
    private let unnamedPalm: PalmFilter
    private var palmMode: PalmRejection
    private var activeTriggers: Set<Trigger> = []
    private var shapes = ShapeLibrary.readyMade
    private var settings: GestureSettings

    public init(settings: GestureSettings) {
        self.settings = settings
        palmMode = settings.palmRejection
        unnamed = GestureArbiter(settings: settings)
        unnamedPalm = PalmFilter(mode: settings.palmRejection)
    }

    /// An event of one device's session; `device` nil for the session of frames without a device.
    public typealias DeviceEvent = (device: Int?, event: GestureEvent)

    /// Arms every session, those of devices that appear later too, for exactly these triggers (ADR-0005). `shapes` are the
    /// known drawn shapes (ADR-0046): a change of them rebuilds the recognizers like a change of rules, and a drawing under
    /// way is dropped.
    @discardableResult
    public func configure(activeTriggers: Set<Trigger>, settings: GestureSettings,
                          shapes: ShapeLibrary = .readyMade) -> [DeviceEvent] {
        self.activeTriggers = activeTriggers
        self.settings = settings
        self.shapes = shapes
        palmMode = settings.palmRejection
        unnamedPalm.configure(palmMode)
        for (id, filter) in palmFilters { filter.configure(devices[id]?.kind == .magicMouse ? .off : palmMode) }
        var events = unnamed.configure(activeTriggers: activeTriggers, settings: settings, shapes: shapes).map { (Int?.none, $0) }
        for id in arbiters.keys.sorted() {
            let more = arbiters[id]?.configure(activeTriggers: activeTriggers, settings: settings, shapes: shapes) ?? []
            events += more.map { (Int?(id), $0) }
        }
        return events
    }

    /// Forgets every touch in progress, e.g. when the device streams restart and lifts may have been lost.
    @discardableResult
    public func reset() -> [DeviceEvent] {
        unnamedPalm.reset()
        palmFilters.values.forEach { $0.reset() }
        var events = unnamed.reset().map { (Int?.none, $0) }
        for id in arbiters.keys.sorted() {
            events += (arbiters[id]?.reset() ?? []).map { (Int?(id), $0) }
        }
        return events
    }

    /// The devices present now. A new one gets a fresh session; one that is gone loses its session,
    /// so fingers it had down never fire; the others keep theirs, mid-touch or not. Returns the end of a
    /// continuous gesture a gone device had under way.
    @discardableResult
    public func setDevices(_ list: [TouchDevice]) -> [DeviceEvent] {
        let present = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var events: [DeviceEvent] = []
        for id in arbiters.keys.sorted() where present[id] == nil {
            events += (arbiters[id]?.close() ?? []).map { (Int?(id), $0) }
            arbiters[id] = nil
            palmFilters[id] = nil
        }
        for id in present.keys where arbiters[id] == nil {
            let arbiter = GestureArbiter(settings: settings, device: present[id])
            arbiter.configure(activeTriggers: activeTriggers, settings: settings, shapes: shapes)
            arbiters[id] = arbiter
            // A Magic Mouse has a palm on it all the time: its contacts are not judged by size (ADR-0047).
            palmFilters[id] = PalmFilter(mode: present[id]?.kind == .magicMouse ? .off : palmMode)
        }
        devices = present
        return events
    }

    /// Feeds a frame to its device's session. Returns the triggers that fired (a continuous gesture
    /// counts when it begins).
    public func process(_ frame: TouchFrame) -> [Trigger] {
        processEvents(frame, shouldBegin: { _ in true }).compactMap(\.firedTrigger)
    }

    /// Feeds a frame to its device's session; `shouldBegin`, `mayWait` and `rules` as in `GestureArbiter.processEvents`.
    public func processEvents(_ frame: TouchFrame, shouldBegin: (Trigger) -> Bool,
                              mayWait: (Trigger) -> Bool = { _ in true },
                              rules: () -> TouchRules? = { nil }) -> [GestureEvent] {
        guard let id = frame.device else {
            return feed(unnamed, unnamedPalm, frame, shouldBegin: shouldBegin, mayWait: mayWait, rules: rules)
        }
        guard let arbiter = arbiters[id], let filter = palmFilters[id] else { return [] }
        return feed(arbiter, filter, frame, shouldBegin: shouldBegin, mayWait: mayWait, rules: rules)
    }

    /// One frame into one session, through its palm filter (ADR-0047). Palm rejection off: straight to the arbiter, as
    /// before. On: a contact that is a palm is left out of the frame; a finger that became one ends the touch's gestures
    /// first (`GestureArbiter.abandonTouch`).
    private func feed(_ arbiter: GestureArbiter, _ filter: PalmFilter, _ frame: TouchFrame,
                      shouldBegin: (Trigger) -> Bool, mayWait: (Trigger) -> Bool, rules: () -> TouchRules?) -> [GestureEvent] {
        guard filter.isOn else {
            return arbiter.processEvents(frame, shouldBegin: shouldBegin, mayWait: mayWait, rules: rules)
        }
        let result = filter.filter(frame, decided: arbiter.touchIsDecided)
        var events: [GestureEvent] = []
        switch result.action {
        case .none: break
        case .restart: events = arbiter.restartTouch()
        case .abandon: events = arbiter.abandonTouch()
        }
        return events + arbiter.processEvents(result.frame, shouldBegin: shouldBegin, mayWait: mayWait, rules: rules)
    }

    /// What palm rejection did to the touch under way on a device: its palms, a contact left out, a finger that became one
    /// (nil: nothing, or it is off). For the touch visualizer.
    public func palmReadout(device: Int?) -> PalmReadout? {
        guard let id = device else { return unnamedPalm.readout }
        return palmFilters[id]?.readout
    }

    /// The fingers on a device clicked the trackpad (#56): the touch under way there is no tap.
    public func noteClick(device: Int?) {
        guard let id = device else { return unnamed.noteClick() }
        arbiters[id]?.noteClick()
    }

    /// The wait `token` of a device's session is over (GestureArbiter rule 9): its waiting tap fires unless
    /// a new touch decides. Nothing for a device that is gone or a token that no longer waits.
    public func expireWaitingTap(device: Int?, token: Int) -> [GestureEvent] {
        guard let id = device else { return unnamed.expireWaitingTap(token: token) }
        return arbiters[id]?.expireWaitingTap(token: token) ?? []
    }

    /// Drops every waiting tap without firing it (Pause, sleep).
    public func dropWaitingTaps() {
        unnamed.dropWaitingTap()
        arbiters.values.forEach { $0.dropWaitingTap() }
    }

    /// Every wait is over at once, as if each timer had fired: replays and tests, which have no timers.
    public func expireWaitingTaps() -> [DeviceEvent] {
        var events: [DeviceEvent] = []
        if let token = unnamed.waitingToken {
            events += unnamed.expireWaitingTap(token: token).map { (Int?.none, $0) }
        }
        for id in arbiters.keys.sorted() {
            guard let arbiter = arbiters[id], let token = arbiter.waitingToken else { continue }
            events += arbiter.expireWaitingTap(token: token).map { (Int?(id), $0) }
        }
        return events
    }

    /// The timer `token` of a device's resting fingers ran out (GestureArbiter rule 12): their hold fires if
    /// they still rest. Nothing for a device that is gone or a token that no longer counts.
    public func holdTimeUp(device: Int?, token: Int) -> [GestureEvent] {
        guard let id = device else { return unnamed.holdTimeUp(token: token) }
        return arbiters[id]?.holdTimeUp(token: token) ?? []
    }

    /// The hold whose fingers rest on a device fires now, as if its timer had run out: the touch visualizer's
    /// check when the real session's timer fired, and tests. Nothing if no fingers rest for a hold.
    public func expireHold(device: Int?) -> [GestureEvent] {
        let arbiter = device.map { arbiters[$0] } ?? unnamed
        guard let arbiter, let token = arbiter.holdToken else { return [] }
        return arbiter.holdTimeUp(token: token)
    }

    /// Pause, sleep: no hold and no tap beside resting fingers of a touch under way fires (rule 12).
    public func interruptRests() {
        unnamed.interruptRests()
        arbiters.values.forEach { $0.interruptRests() }
    }

    /// The recognizers of a device's session (nil: frames without a device), as they are after the last
    /// frame. Read-only, for the touch visualizer's check (#54).
    func recognizers(of device: Int?) -> [GestureRecognizer] {
        guard let id = device else { return unnamed.recognizers }
        return arbiters[id]?.recognizers ?? []
    }

    /// The rules of the latest touch on a device (GestureArbiter rule 16), nil when every armed gesture applied. For the
    /// touch visualizer, which may open in the middle of a touch.
    public func touchRules(device: Int?) -> TouchRules? {
        guard let id = device else { return unnamed.touchRules }
        return arbiters[id]?.touchRules
    }

    /// The device a frame came from, if it is present.
    public func device(_ id: Int?) -> TouchDevice? {
        id.flatMap { devices[$0] }
    }
}
