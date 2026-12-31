import AppKit
import DexterityCore

/// Marks events Dexterity posts itself so the tap does not catch them again.
let syntheticEventMarker: Int64 = 0x4445_5854 // "DEXT"

/// Whether Dexterity posted this event itself: a question that cannot be undone takes no answer from a rule's keys or a macro (#172).
public func isPostedByDexterity(_ event: CGEvent) -> Bool {
    event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
}

/// Global key-down tap (ADR-0008). Lives on the input thread's run loop (ADR-0006).
/// Needs Accessibility; without it tapCreate returns nil.
///
/// Known limit: while Secure Input is on (password fields, Terminal "Secure Keyboard Entry") macOS
/// hides keys from every event tap. Simple remaps therefore go through hidutil, which still works.
/// What `KeyboardModule` needs from a key tap. Tests pass a fake.
protocol KeyTapping: AnyObject {
    var onKey: ((KeyCombo) -> Bool)? { get set }
    /// Asked first of all for every key the user types, auto-repeats too, before anything else looks at it (#90): true
    /// swallows the key. It is how a key typed while Dexterity holds Command for the app switcher is stopped, so a key
    /// already held down when the gesture began cannot become Command-Q either. Called on the input thread; be fast.
    var swallowsKey: (() -> Bool)? { get set }
    /// The key engine's door (ADR-0048). nil (the default): the tap looks at key-downs only and decides at once, as it always
    /// did. Set: it also sees key-ups and modifier changes, and every event gets the one decision. Input thread only; setting
    /// it on a running tap changes what the tap listens to.
    var onKeyEvent: ((KeyEvent) -> KeyDecision)? { get set }
    /// macOS disabled the tap (too slow, or by user input): the key engine ends everything. Input thread.
    var onDisabled: (() -> Void)? { get set }
    /// A user's key event was held back for a snippet insertion, or one held back was just played again: the times the key
    /// engine sees for them are not the user's (#110). Input thread.
    var onDelayedKey: (() -> Void)? { get set }
    /// The user pressed a key or a modifier went down: a macro that plays stops (ADR-0061). Not for repeats, ups and
    /// Dexterity's own events. Nothing about the key is told. Input thread.
    var onUserPress: (() -> Void)? { get set }
    /// While a macro is recorded (ADR-0061): the user's events are told to it and go on untouched, and nothing else looks
    /// at them. nil (the default): there is no recording, and the tap does what it always did. Input thread only.
    var recording: MacroKeySink? { get set }
    /// While set, the tap also sees modifier changes, so `onUserPress` hears of a modifier. Input thread only.
    var watchesModifiers: Bool { get set }
    /// Told of each of the user's key events as it arrives and never asked for a decision (#113). nil (the default): nobody.
    /// Set: the tap also sees key-ups and modifier changes. Input thread only.
    var observer: KeyObserving? { get set }
    /// The abbreviations (ADR-0054). nil (the default): no character is looked at and the tap does what it always did.
    /// Set: it also sees key-ups and modifier changes, so that what must wait while a text is inserted keeps its order.
    /// Input thread only.
    var typing: TypedKeySink? { get set }
    /// Protection from ⌘Q and ⌘W (ADR-0060). nil (the default): off, and the tap does what it always did. Set: it also sees
    /// key-ups and modifier changes. Input thread only.
    var protection: KeyProtecting? { get set }
    /// Drops the second press of a bouncing key before anything else sees it (#112). nil: off.
    var debounce: KeyDebounce? { get set }
    /// The cleaning lock (ADR-0060), asked before everything else. nil (the default): there is none, and the tap does what it
    /// always did. Set: it also sees key-ups and modifier changes. Input thread only.
    var cleaning: KeyCleaning? { get set }
    /// An event left the cleaning lock with nothing to watch any more: it may be taken away. Input thread, from inside the
    /// callback: do not touch the tap before it returns.
    var onCleaningIdle: (() -> Void)? { get set }
    var isRunning: Bool { get }
    /// Call on the thread that owns `runLoop`.
    func start(on runLoop: CFRunLoop) -> Bool
    func stop()
}

extension KeyTapping {
    /// A tap that records nothing: no recording starts with it.
    var recording: MacroKeySink? {
        get { nil }
        set {}
    }

    var onUserPress: (() -> Void)? {
        get { nil }
        set {}
    }
    var watchesModifiers: Bool {
        get { false }
        set {}
    }

    /// A tap nobody can look at.
    var observer: KeyObserving? {
        get { nil }
        set {}
    }

    /// A tap that reads no typing (the fakes of tests that do not care).
    var typing: TypedKeySink? {
        get { nil }
        set {}
    }

    /// A tap that drops no bouncing key.
    var debounce: KeyDebounce? {
        get { nil }
        set {}
    }

    /// A tap that keeps nothing back.
    var protection: KeyProtecting? {
        get { nil }
        set {}
    }

    /// A tap that cannot lock. The module sees that and no lock starts.
    var cleaning: KeyCleaning? {
        get { nil }
        set {}
    }
    var onCleaningIdle: (() -> Void)? {
        get { nil }
        set {}
    }
}

/// What keeps keys back from apps after everything else had its say (ADR-0060). Input thread.
protocol KeyProtecting: AnyObject {
    /// Every key and modifier change of the user as it arrives, whatever becomes of it.
    func saw(_ event: KeyEvent)
    /// A key down or up about to reach an app: true keeps it back.
    func keepsBack(_ event: KeyEvent) -> Bool
}

final class KeyEventTap: KeyTapping {
    /// Return true if the combo was handled and must be swallowed. Called on the input thread; be fast.
    var onKey: ((KeyCombo) -> Bool)?
    var swallowsKey: (() -> Bool)?
    var onDisabled: (() -> Void)?
    var onDelayedKey: (() -> Void)?
    var onUserPress: (() -> Void)?
    var recording: MacroKeySink?
    var watchesModifiers = false {
        didSet { reinstallIfMaskChanged() }
    }
    var observer: KeyObserving? {
        didSet { reinstallIfMaskChanged() }
    }
    var typing: TypedKeySink? {
        didSet { reinstallIfMaskChanged() }
    }
    var protection: KeyProtecting? {
        didSet { reinstallIfMaskChanged() }
    }
    /// Sends one event in order with the typed ones, through the tap's proxy. Tests replace it.
    var debounce: KeyDebounce? {
        didSet {
            if (oldValue == nil) != (debounce == nil) { reinstallIfMaskChanged() }
        }
    }
    var eventPoster: (CGEventTapProxy?, CGEvent) -> Void = { proxy, event in
        guard let proxy else { return }
        event.tapPostEvent(proxy)
    }
    /// A replacement as a real event, to be read before it is sent. Tests replace it.
    var makeEvent: (KeyEvent) -> CGEvent? = { $0.makeCGEvent() }
    /// False (tests): `start` installs no tap; the test hands events to `handle`.
    private let installs: Bool
    private var startedWithoutTap = false

    init(installs: Bool = true) {
        self.installs = installs
    }
    /// Armed (ADR-0048) while set. Changing it on a running tap installs the tap again with the other mask.
    var onKeyEvent: ((KeyEvent) -> KeyDecision)? {
        didSet { reinstallIfMaskChanged() }
    }

    var cleaning: KeyCleaning? {
        didSet { reinstallIfMaskChanged() }
    }
    var onCleaningIdle: (() -> Void)?

    private var listensToAll: Bool {
        onKeyEvent != nil || typing != nil || protection != nil || cleaning != nil || watchesModifiers || observer != nil
            || debounce != nil
    }
    /// Whether the installed tap listens to everything.
    private var installedAll = false

    private func reinstallIfMaskChanged() {
        guard installedAll != listensToAll, let runLoop, tap != nil else { return }
        stop()
        if !start(on: runLoop) {
            // The tap is gone, shortcuts included: say so (no key data); the module refreshes its status.
            dexLog("Dexterity: could not install the key tap again after the armed set changed")
        }
    }
    /// The clock of the events' times, seconds (monotonic). Tests set their own.
    var clock: () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    /// Posts events in place of the one the callback swallows, through the tap's proxy so they stay in order with the typed
    /// keys. Tests replace it; the default needs a real proxy.
    var replacementPoster: (CGEventTapProxy?, [KeyEvent]) -> Void = { proxy, events in
        guard let proxy else { return }
        for event in events {
            guard let cg = event.makeCGEvent() else { continue }
            cg.tapPostEvent(proxy)
        }
    }

    /// What the tap listens to: key-downs only, or with key-ups and modifier changes while armed.
    static func eventMask(armed: Bool) -> CGEventMask {
        var mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        if armed {
            mask |= CGEventMask(1 << CGEventType.keyUp.rawValue)
            mask |= CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        }
        return mask
    }

    /// The mask of the tap as it is armed now.
    var mask: CGEventMask { Self.eventMask(armed: listensToAll) }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var swallowedCombo: KeyCombo?
    /// The modifiers Dexterity added to the event being decided (`.passAfter`).
    private var addedFlags: CGEventFlags = []

    var isRunning: Bool { tap != nil || startedWithoutTap }

    /// Call on the thread that owns `runLoop`.
    func start(on runLoop: CFRunLoop) -> Bool {
        if tap != nil { return true }
        if !installs {
            startedWithoutTap = true
            return true
        }
        let mask = self.mask
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyTapCallback,
            userInfo: userInfo
        ) else {
            dexLog("Dexterity: could not create the key tap (Accessibility not granted?)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(runLoop, source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        self.runLoop = runLoop
        installedAll = listensToAll
        return true
    }

    /// The source out of its run loop first, then the port: a disabled tap that is not invalidated stays in the system's
    /// list of event taps. Called on the run loop's own thread, so no callback runs beside it.
    static func dismantle(_ port: CFMachPort?, source: CFRunLoopSource?, from runLoop: CFRunLoop?) {
        if let source, let runLoop { CFRunLoopRemoveSource(runLoop, source, .defaultMode) }
        if let port { CFMachPortInvalidate(port) }
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        Self.dismantle(tap, source: source, from: runLoop)
        tap = nil
        source = nil
        runLoop = nil
        startedWithoutTap = false
    }

    func handle(type: CGEventType, event: CGEvent, proxy: CGEventTapProxy? = nil) -> Unmanaged<CGEvent>? {
        // macOS disables a tap whose callback is too slow; switch it back on. What the key engine held is let go first:
        // keys were missed meanwhile.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onDisabled?()
            observer?.tapFailed()
            typing?.tapFailed()
            cleaning?.tapFailed()
            debounce?.forget()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // The wake event of an insertion never reaches an app, also one that comes after the abbreviations are gone.
        if event.getIntegerValueField(.eventSourceUserData) == typingWakeMarker {
            typing?.wake(post: { eventPoster(proxy, $0) }, replay: { held in
                if let out = handle(type: held.type, event: held, proxy: proxy) { eventPoster(proxy, out.takeUnretainedValue()) }
                // After: a down played again must not start a press either.
                onDelayedKey?()
            })
            return nil
        }
        guard type == .keyDown || (listensToAll && (type == .keyUp || type == .flagsChanged)) else {
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }
        // A bouncing key goes no further (#112). One an insertion gave back was judged when it arrived.
        if debounce != nil, type != .flagsChanged, event.getIntegerValueField(.eventSourceUserData) != typingGivenBackMarker {
            let key = KeyEvent(type: type, event: event, time: clock())
            // The event's own time: events that arrive in a burst after a stall are not a bounce.
            if debounce?.passes(key.code, down: key.kind == .down, isRepeat: key.isRepeat, at: key.eventTime ?? key.time) == false {
                return nil
            }
        }
        // A macro is recorded: the key only goes on (ADR-0061). Not while Command is held for the app switcher: the key
        // would become a shortcut.
        if let recording, swallowsKey?() != true, recording.heard(type, event) {
            return Unmanaged.passUnretained(event)
        }
        // A key an abandoned insertion gave back is the user's like any other, but it comes late: after it is decided, no
        // modifier press counts (a down starts one, so before would be too early).
        let givenBack = event.getIntegerValueField(.eventSourceUserData) == typingGivenBackMarker
        // A key of the user's: told before anything can take it. One given back was told when it arrived.
        if let onUserPress, !givenBack, Self.isPress(type: type, event: event) { onUserPress() }
        // Before too: an up given back late must not finish a press the user has begun meanwhile.
        if givenBack { onDelayedKey?() }
        defer { if givenBack { onDelayedKey?() } }
        // Its up ends the swallowing of its repeats: the next press may go unseen (Secure Input).
        if type == .keyUp, let swallowed = swallowedCombo,
           swallowed.key == KeyCodes.name(for: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))) {
            swallowedCombo = nil
        }
        // First of all (ADR-0060 point 6): the cleaning lock.
        if let cleaning {
            // A key an insertion gives back was typed before the lock: it goes where it was meant to.
            if givenBack, cleaning.isLocked { return Unmanaged.passUnretained(event) }
            // Given back after the lock: it was judged when it was typed.
            let verdict = givenBack ? .pass() : cleaning.judge(KeyEvent(type: type, event: event, time: clock()))
            if !cleaning.watches { onCleaningIdle?() }
            switch verdict {
            case .swallow:
                return nil
            case .pass(let clearing):
                // The app never got these modifiers' presses: their flags must not show.
                if !clearing.isEmpty {
                    var flags = KeyFlags(rawValue: event.flags.rawValue)
                    for code in clearing { flags = flags.releasing(modifierCode: code) }
                    event.flags = CGEventFlags(rawValue: flags.rawValue)
                }
                // While locked nothing else looks at any key.
                if cleaning.isLocked { return Unmanaged.passUnretained(event) }
            }
        }
        // Looked at before anything below can take it, and only looked at. Never while the keyboard is locked for cleaning or a macro
        // is recorded. Not what an insertion gives back: it was seen as typed.
        if let observer, !givenBack { observer.saw(KeyEvent(type: type, event: event, time: clock())) }
        // Told of the key at once, also one that waits for an insertion or that something else takes: another key, or ⌘ let
        // go, ends what the protection waits for.
        if let protection { protection.saw(KeyEvent(type: type, event: event, time: clock())) }
        addedFlags = []
        guard let typing else { return decide(type: type, event: event, proxy: proxy) }
        // While a text is being inserted every key waits for its turn.
        if typing.takes(event) {
            onDelayedKey?()
            return nil
        }
        guard let out = decide(type: type, event: event, proxy: proxy) else { return nil }
        // With Shift or Option added the app reads other characters than the event was made with.
        return typing.goingOn(event, flagsAdded: !addedFlags.isDisjoint(with: [.maskShift, .maskAlternate])) ? out : nil
    }

    /// A key going down for the first time, or a modifier going down: not a repeat, not an up.
    private static func isPress(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .keyDown: return event.getIntegerValueField(.keyboardEventAutorepeat) == 0
        // A modifier whose direction cannot be told (Caps Lock) counts too: when in doubt, a macro stops.
        case .flagsChanged: return KeyEvent(type: type, event: event, time: 0).isDown != false
        default: return false
        }
    }

    /// The decision about a user's event, as it was before there were abbreviations.
    private func decide(type: CGEventType, event: CGEvent, proxy: CGEventTapProxy?) -> Unmanaged<CGEvent>? {
        // Nothing about the key is looked at: only whether it is to be swallowed (ADR-0015).
        if type == .keyDown, swallowsKey?() == true {
            swallowedCombo = nil
            return nil
        }
        if let onKeyEvent {
            return handleArmed(type: type, event: event, proxy: proxy, onKeyEvent: onKeyEvent)
        }
        // Key-ups and modifier changes are seen only for the abbreviations' and the protection's sake: no rule looks at them.
        guard type == .keyDown else { return type == .keyUp && keptBack(type: type, event: event) ? nil : Unmanaged.passUnretained(event) }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let combo = KeyCombo(keyCode: code, flags: event.flags)

        // Auto-repeat of a handled combo: swallow, but do not run the rule again.
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return isRepeatOfSwallowed(combo) || keptBack(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
        }
        if onKey?(combo) == true {
            swallowedCombo = combo
            return nil
        }
        swallowedCombo = nil
        return keptBack(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
    }

    /// Last of all (ADR-0060 point 6): what no rule took may still be ⌘Q or ⌘W.
    private func keptBack(type: CGEventType, event: CGEvent) -> Bool {
        guard let protection else { return false }
        return protection.keepsBack(KeyEvent(type: type, event: event, time: clock()))
    }

    /// The armed path (ADR-0048): the key engine decides first. A key it lets pass goes on to the rules as before (downs
    /// only), so a shortcut still works for a key the engine had no use for.
    private func handleArmed(type: CGEventType, event: CGEvent, proxy: CGEventTapProxy?,
                             onKeyEvent: (KeyEvent) -> KeyDecision) -> Unmanaged<CGEvent>? {
        let keyEvent = KeyEvent(type: type, event: event, time: clock())
        switch onKeyEvent(keyEvent) {
        case .swallow:
            swallowedCombo = nil
            return nil
        case .replace(let events):
            swallowedCombo = nil
            send(events, proxy: proxy)
            return nil
        case .passAfter(let events, let flags):
            // The engine holds modifiers for the user (Hyper, Super): these go first, then this event goes on with their flags, so
            // the system's own modifier state, which does not know them, does not matter. The shortcut rules see it as it is now.
            if !events.isEmpty { send(events, proxy: proxy) }
            addedFlags = CGEventFlags(rawValue: flags.rawValue & ~event.flags.rawValue)
            event.flags = CGEventFlags(rawValue: event.flags.rawValue | flags.rawValue)
            return passed(type: type, event: event, keyEvent: keyEvent)
        case .pass:
            return passed(type: type, event: event, keyEvent: keyEvent)
        }
    }

    /// The key engine's replacements. With abbreviations armed each is read before it goes, and the one that completes
    /// an abbreviation is kept back.
    private func send(_ events: [KeyEvent], proxy: CGEventTapProxy?) {
        var events = events
        if let protection {
            // The user's keys the engine held and now types meet the protection as those the tap passes do. What it posts of
            // its own (a rule's key, a layer's, a modifier) does not.
            events = events.filter { event in
                if event.kind == .flagsChanged { protection.saw(event) }
                return !(event.isTyped && protection.keepsBack(event))
            }
        }
        guard let typing else {
            replacementPoster(proxy, events)
            return
        }
        for event in events {
            guard let cg = makeEvent(event) else { continue }
            if typing.goingOn(cg) { eventPoster(proxy, cg) }
        }
    }

    /// An event that goes on: a key-down still goes to the rules as before (nothing but the key's code and flags is looked at).
    private func passed(type: CGEventType, event: CGEvent, keyEvent: KeyEvent) -> Unmanaged<CGEvent>? {
        guard type == .keyDown else { return type == .keyUp && keptBack(type: type, event: event) ? nil : Unmanaged.passUnretained(event) }
        let combo = KeyCombo(keyCode: keyEvent.code, flags: event.flags)
        if keyEvent.isRepeat {
            return isRepeatOfSwallowed(combo) || keptBack(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
        }
        if onKey?(combo) == true {
            swallowedCombo = combo
            return nil
        }
        swallowedCombo = nil
        return keptBack(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
    }

    /// By the key alone: the modifiers of a held shortcut change under it (let go first, or a Hyper or tap-hold key let go
    /// by the rule itself, as the snippets panel does). Every new press decides again, so nothing else is caught.
    private func isRepeatOfSwallowed(_ combo: KeyCombo) -> Bool { combo.key == swallowedCombo?.key }
}

extension KeyEvent {
    /// Reads a tap's event. Nothing but the code, the kind, the repeat flag, the modifier flags and the time (ADR-0015).
    init(type: CGEventType, event: CGEvent, time: TimeInterval) {
        let kind: Kind
        switch type {
        case .keyUp: kind = .up
        case .flagsChanged: kind = .flagsChanged
        default: kind = .down
        }
        self.init(code: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)), kind: kind,
                  isRepeat: type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                  flags: KeyFlags(rawValue: event.flags.rawValue), time: time)
        // Judged against the clock the event's own time is counted on, not `time`, which a test may make up.
        eventTime = EventTimestamp.seconds(event.timestamp, now: TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9,
                                           nanosecondsPerTick: Self.nanosecondsPerTick)
    }

    private static let nanosecondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return base.denom == 0 ? 1 : Double(base.numer) / Double(base.denom)
    }()

    /// A keyboard event for this one, marked as Dexterity's own (ADR-0048, rule 8) so the tap lets it through. nil only if it
    /// could not be made (nothing is posted). A modifier change is a `flagsChanged` event with its flags, as the keyboard makes
    /// it (a key-down of Shift would not release it); one the engine does not know the direction of is posted as it was.
    func makeCGEvent(source: CGEventSource? = CGEventSource(stateID: .hidSystemState)) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: isDown ?? true) else { return nil }
        if kind == .flagsChanged { event.type = .flagsChanged }
        event.flags = CGEventFlags(rawValue: flags.rawValue)
        if kind != .flagsChanged {
            // The flags a key has on a real keyboard (Fn on the arrows and function keys): other apps' hot keys compare them (rule 8),
            // and a layer turns keys into the arrows.
            event.flags.formUnion(KeySender.ownFlags(of: code))
            // A repeat is a repeat to the app (an arrow key held down keeps going, a text field still sees the key held).
            if isRepeat, kind == .down { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        }
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        return event
    }
}

private func keyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<KeyEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event, proxy: proxy)
}

extension KeyCombo {
    init(keyCode: UInt16, flags: CGEventFlags) {
        var modifiers: [KeyModifier] = []
        if flags.contains(.maskControl) { modifiers.append(.ctrl) }
        if flags.contains(.maskAlternate) { modifiers.append(.opt) }
        if flags.contains(.maskShift) { modifiers.append(.shift) }
        if flags.contains(.maskCommand) { modifiers.append(.cmd) }
        self.init(key: KeyCodes.name(for: keyCode), modifiers: modifiers)
    }

    var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .ctrl: flags.insert(.maskControl)
            case .opt: flags.insert(.maskAlternate)
            case .shift: flags.insert(.maskShift)
            case .cmd: flags.insert(.maskCommand)
            }
        }
        return flags
    }
}
