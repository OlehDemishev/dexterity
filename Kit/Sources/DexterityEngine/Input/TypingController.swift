import Carbon.HIToolbox
import Foundation
import DexterityCore

/// Marks the event that asks the key tap to go on with an insertion (ADR-0054 point 6). The tap takes it; no app sees it.
let typingWakeMarker: Int64 = 0x4445_5857 // "DEXW"
/// On a key of the user's that an abandoned insertion posts again. It stays the user's: only the tap reads it, to say the key
/// comes late (#110). Nothing waits for it to come back.
let typingGivenBackMarker: Int64 = 0x4445_5847 // "DEXG"

/// What the matching and inserting need from the Mac, on the input thread. The default (`NoTypingSystem`) reads nothing and
/// posts nothing; only `SystemTypingSystem` (`EngineDependencies.live`) types.
protocol TypingSystem: AnyObject {
    /// What the key types, from the event itself (the layout in use, Shift, Option); empty for a dead key.
    func characters(of event: CGEvent) -> String
    func secureInputIsOn() -> Bool
    /// Seconds since a mouse button last went down (a listen-only question to the window server, no event tap).
    func secondsSinceClick() -> TimeInterval
    /// Posts the wake event, which comes back through the key tap.
    func wake()
    /// Posts outside the tap's callback: only to give back keys when an insertion cannot go on.
    func post(_ event: CGEvent)
}

final class NoTypingSystem: TypingSystem {
    func characters(of event: CGEvent) -> String { "" }
    func secureInputIsOn() -> Bool { false }
    func secondsSinceClick() -> TimeInterval { .infinity }
    func wake() {}
    func post(_ event: CGEvent) {}
}

final class SystemTypingSystem: TypingSystem {
    func characters(of event: CGEvent) -> String {
        var length = 0
        var units = [UniChar](repeating: 0, count: 20)
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        // More than fits cannot be counted: as unknown as a dead key.
        guard length >= 0, length <= units.count else { return "" }
        return String(decoding: units.prefix(length), as: UTF16.self)
    }

    func secureInputIsOn() -> Bool { SecureInput.isOn }

    func secondsSinceClick() -> TimeInterval {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? .infinity
    }

    func wake() {
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 127, keyDown: false) else { return }
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: typingWakeMarker)
        event.post(tap: .cghidEventTap)
    }

    func post(_ event: CGEvent) { event.post(tap: .cghidEventTap) }
}

/// Where a text to insert comes from: what the engine knows, asked on the input thread. Snapshots only.
struct TypingEnvironment {
    /// Whether typing may be looked at now: not paused, asleep or recording a trigger, an app known and in front that is
    /// neither Dexterity nor excluded, the app switcher not holding Command.
    var mayMatch: () -> Bool = { false }
    var frontApp: () -> String? = { nil }
    /// Grows when another app comes to the front, a rule runs or the input source changes: each forgets what was typed.
    var generation: () -> Int = { 0 }
    /// An input method (not a plain keyboard layout) is selected: it composes, and nothing is matched.
    var inputMethodIsOn: () -> Bool = { false }
    /// What a key Dexterity posts itself types in the layout in use; nil: not known, the event's own characters count.
    var translate: (_ code: UInt16, _ flags: CGEventFlags) -> String? = { _, _ in nil }
    var session: () -> KeyEngine.KeyTriggerSession = { KeyEngine.KeyTriggerSession() }
    var now: () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    /// Renders the snippet on the main thread (it needs the clipboard, or has many variables), puts it on the clipboard if it
    /// is to be pasted, and answers on the input thread; nil: it cannot be inserted. `wanted` is false once the insertion is
    /// over: then nothing is rendered and the clipboard is left alone.
    var prepare: (Snippet, _ wanted: Atomic<Bool>, @escaping (SnippetPlan?) -> Void) -> Void = { _, _, done in done(nil) }
    /// The paste of `token` was posted (restore the clipboard in a moment) or will not be (restore it now). Every plan that
    /// pastes is ended exactly once, also a late one.
    var pasteEnded: (_ token: Int, _ posted: Bool) -> Void = { _, _ in }
    /// The text of `token` is still the one Dexterity has on the clipboard.
    var pasteStands: (_ token: Int) -> Bool = { _ in false }
    /// Shows why a snippet was not inserted. Never anything of the snippet.
    var refused: (SnippetRefusal) -> Void = { _ in }
    var date: () -> Date = Date.init
    var locale: () -> Locale = { Loc.locale }
}

enum SnippetRefusal {
    case tooLong, clipboardTooLarge
    /// Picked in the "Show snippets" panel and not inserted: the app in front changed, Pause, sleep, a change meanwhile.
    case notInserted
    /// The panel was asked for over Dexterity itself or an excluded app.
    case notHere
    /// A password field or Secure Input.
    case secureInput

    var message: String {
        switch self {
        case .tooLong:
            return Loc.string("The snippet was not inserted: with its variables the text is too long.", comment: "Shown on screen when a snippet (a text that typing an abbreviation inserts) could not be inserted.")
        case .clipboardTooLarge:
            return Loc.string("The snippet was not inserted: the clipboard holds too much to be put back afterwards.", comment: "Shown on screen when a snippet (a text that typing an abbreviation inserts) could not be inserted because pasting it would lose what is on the clipboard.")
        case .notInserted:
            return Loc.string("The snippet was not inserted.", comment: "Shown on screen when a snippet picked in the snippets panel was not inserted, for example because another app came to the front or Dexterity was paused.")
        case .notHere:
            return Loc.string("Snippets are not inserted into Dexterity or into an app you excluded.", comment: "Shown on screen when the snippets panel was asked for while Dexterity itself or an excluded app is in front.")
        case .secureInput:
            return Loc.string("The snippet was not inserted: a password field or Secure Input is active.", comment: "Shown on screen when a snippet was not inserted or the snippets panel was not opened because macOS protects what is typed (Secure Input). Use the macOS term for password fields.")
        }
    }
}

/// A snippet ready to be inserted.
struct SnippetPlan: Equatable {
    enum How: Equatable {
        case type(String)
        /// The text is on the clipboard: ⌘V with this key code (the V of the keyboard layout in use). `token`: who owns
        /// the restore (`SnippetClipboard`).
        case paste(keyCode: UInt16, token: Int)
    }
    var how: How
    var cursorMoves: Int

    var pasteToken: Int? {
        if case .paste(_, let token) = how { return token }
        return nil
    }
}

/// What an abbreviation stands for.
enum TypingTarget: Equatable {
    case rule(Trigger)
    case snippet(Snippet)

    var pattern: AbbreviationPattern {
        switch self {
        case .rule(let trigger): return trigger.typedParts?.pattern ?? AbbreviationPattern(text: "")
        case .snippet(let snippet): return snippet.pattern
        }
    }
}

/// What the key tap asks while abbreviations are armed (ADR-0054). Input thread.
protocol TypedKeySink: AnyObject {
    /// A user's key event while an insertion is under way: it is taken and gets its turn afterwards.
    func takes(_ event: CGEvent) -> Bool
    /// An event that is about to go on to the app. False: it must not (it completes an abbreviation, or waits).
    func goingOn(_ event: CGEvent) -> Bool
    /// As `goingOn(_:)`, for an event Dexterity added modifiers to on its way: what it types is no longer what it carries.
    func goingOn(_ event: CGEvent, flagsAdded: Bool) -> Bool
    /// The wake event came: insert, then give back what waited. `post` sends through the tap, in order; `replay` runs a
    /// user's event through the tap again.
    func wake(post: (CGEvent) -> Void, replay: (CGEvent) -> Void)
    /// Keys were missed (the tap was disabled).
    func tapFailed()
}

extension TypedKeySink {
    func goingOn(_ event: CGEvent, flagsAdded: Bool) -> Bool { goingOn(event) }
}

/// Matches typing against the abbreviations and inserts (ADR-0054). Lives on the input thread.
///
/// **What it keeps about typing** is the matcher's position (`TypedTextReader`), the time of the last key and, only while an
/// insertion is under way (at most `watchdog` seconds), the key events that must wait: the one that completed the
/// abbreviation and those typed after it. No character is stored anywhere else.
///
/// **Order.** The completing key is taken and, from that moment, so is every key the user types. A wake event is posted;
/// when it comes back through the tap, everything goes out through the tap's proxy inside that one callback: the Delete
/// presses, the text, then the keys that waited. Nothing typed can land in between: what was typed before the wake event was
/// taken, what is typed after it is still upstream of the tap.
final class TypingController: TypedKeySink {
    static let watchdog: TimeInterval = 1.0
    static let maxHeld = 200
    /// Below `watchdog` less the wait before the text goes (0.15 s) and what the main thread may be late.
    static let longStay: TimeInterval = 0.6
    /// More dates and times than this in one text are rendered on the main thread, not in the tap's callback.
    static let maxVariablesOnInput = 5

    private struct Pending {
        var token: Int
        /// The key that completed the abbreviation: given back if nothing can be inserted. nil: the snippet was picked in
        /// the panel, and no key waits for it.
        var key: CGEvent?
        var code: UInt16?
        var delete: Int
        var target: TypingTarget
        var front: String?
        /// Asked once more as the text goes: the approval and every end of the panel (`insert`). Abbreviations: always.
        var allowed: () -> Bool = { true }
        var startedAt: TimeInterval
        /// nil while the main thread prepares a paste.
        var plan: SnippetPlan?
        var ready: Bool
        /// The text may go. An abbreviation's: at once. A picked snippet's: a moment after its panel is gone (`release`).
        var released = true
        /// The one-second limit on held keys is running. An abbreviation's: from its completing key.
        var holding = true
        /// The panel of a picked snippet still stays for a second click.
        var panelStays = false
        /// It would stay so long (a slow double-click setting) that a held key's one second could run out meanwhile.
        var staysLong = false
        /// Told false when the insertion is given up while the main thread still prepares it.
        var wanted: Atomic<Bool>?
        /// A picked snippet: a key-down was taken while its panel stayed (false), or Escape before the text could go (true).
        var keyTyped: ((_ escape: Bool) -> Void)?
    }

    private let system: TypingSystem
    var environment: TypingEnvironment
    /// Makes one of Dexterity's own key events (a test replaces it to have one fail).
    var makeEvent: (_ code: UInt16, _ down: Bool, _ flags: CGEventFlags, _ source: CGEventSource?) -> CGEvent? = TypingController.event
    private var targets: [TypingTarget] = []
    private var reader = TypedTextReader()
    private var lastGeneration = 0
    private var lastKeyTime: TimeInterval?
    private var pending: Pending?
    private var tokens = 0
    /// Events that already got their answer (from the key engine) and go out as they are, and the user's, which still get one.
    private var waitingDecided: [CGEvent] = []
    private var waitingTyped: [CGEvent] = []
    /// Keys whose down was taken: their repeats and their up are taken too.
    private var takenKeys: Set<UInt16> = []
    /// Keys that were taken when an end came and may still be held: their repeats stay taken until the up or the next real
    /// press, their ups go on as typed (as `KeyArbiter.repeatGuard`, ADR-0052).
    private var repeatGuard: Set<UInt16> = []
    private var timer: CFRunLoopTimer?

    init(system: TypingSystem, environment: TypingEnvironment) {
        self.system = system
        self.environment = environment
    }

    /// Called on the input thread when an insertion is over, however it ended.
    var onIdle: (() -> Void)?
    var hasTargets: Bool { !targets.isEmpty }
    /// The up of a key whose down was taken is still to come.
    var owesUps: Bool { !takenKeys.isEmpty || !repeatGuard.isEmpty }
    var isEmpty: Bool { reader.isEmpty }
    /// Tests: an insertion is under way.
    var isInserting: Bool { pending != nil }
    var waitingCount: Int { waitingDecided.count + waitingTyped.count }

    /// The abbreviations changed: an insertion under way gives back its keys, and nothing typed counts any more.
    func configure(_ targets: [TypingTarget]) {
        guard targets != self.targets else { return }
        abort()
        self.targets = targets
        reader = TypedTextReader(patterns: targets.map(\.pattern))
        forget()
    }

    func forget() {
        reader.forget()
        lastKeyTime = nil
    }

    /// The abbreviations are gone: an insertion under way gives back its keys, and nothing typed counts any more.
    func drop() {
        abort()
        forget()
    }

    /// Pause, sleep, the module stopping, a disabled tap: nothing is inserted, what waited is given back.
    func end() {
        abort()
        // An up that was missed meanwhile must never make a later, real one disappear.
        repeatGuard.formUnion(takenKeys)
        takenKeys = []
        forget()
    }

    // MARK: - The tap

    func takes(_ event: CGEvent) -> Bool {
        guard pending != nil else { return false }
        guard let copy = event.copy() else { return false }
        if takesEscape(event) { return true }
        startHolding()
        waitingTyped.append(copy)
        if waitingTyped.count > Self.maxHeld {
            abort()
        } else if pending?.panelStays == true, event.type == .keyDown || pending?.staysLong == true {
            // A key: no second click is coming, so the panel need not stay. A modifier or a key let go may well come between the
            // two clicks (⌘ of the shortcut that opened the panel), so it ends the stay only where that would use up the second.
            pending?.panelStays = false
            pending?.keyTyped?(false)
        }
        return true
    }

    /// Escape between the choice and the text takes the choice back. It is swallowed, with its up, and the rest of what
    /// waited goes on.
    private func takesEscape(_ event: CGEvent) -> Bool {
        guard let insertion = pending, insertion.key == nil, !insertion.released, event.type == .keyDown,
              event.flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl]),
              event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) else { return false }
        takenKeys.insert(UInt16(kVK_Escape))
        abort(silently: true)
        insertion.keyTyped?(true)
        return true
    }

    /// Keys wait at most `watchdog` seconds, counted from the first one (or, with none, from the panel closing). Nothing
    /// that happens later starts the time again.
    private func startHolding() {
        guard pending?.holding == false else { return }
        pending?.holding = true
        startWatchdog()
    }

    func goingOn(_ event: CGEvent) -> Bool { goingOn(event, flagsAdded: false) }

    func goingOn(_ event: CGEvent, flagsAdded: Bool) -> Bool {
        if pending != nil {
            guard let copy = event.copy() else { return true }
            startHolding()
            waitingDecided.append(copy)
            return false
        }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        switch event.type {
        case .keyUp:
            let taken = takenKeys.remove(code) != nil
            let guarded = repeatGuard.remove(code) != nil
            // With no abbreviation the controller stayed only for this up.
            if taken || guarded, !owesUps, !hasTargets { onIdle?() }
            return !taken
        case .keyDown:
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if takenKeys.contains(code) || repeatGuard.contains(code) {
                if isRepeat { return false }
                // Its up was lost: this is a new press.
                takenKeys.remove(code)
                repeatGuard.remove(code)
                if !owesUps, !hasTargets { onIdle?() }
            }
            return !completes(event, code: code, isRepeat: isRepeat, flagsAdded: flagsAdded)
        default:
            return true
        }
    }

    func tapFailed() { end() }

    /// Reads the key; true if it completed an abbreviation and was taken.
    private func completes(_ event: CGEvent, code: UInt16, isRepeat: Bool, flagsAdded: Bool) -> Bool {
        guard !reader.isEmpty else { return false }
        guard environment.mayMatch(), !system.secureInputIsOn(), !environment.inputMethodIsOn() else {
            forget()
            return false
        }
        let now = environment.now()
        let generation = environment.generation()
        if generation != lastGeneration {
            lastGeneration = generation
            forget()
        }
        // A click since the last key: the cursor may be anywhere.
        if let last = lastKeyTime, system.secondsSinceClick() <= now - last + 0.05 { forget() }
        lastKeyTime = now

        let front = environment.frontApp()
        var session: KeyEngine.KeyTriggerSession?
        let key = TypedKey(code: code, flags: KeyFlags(rawValue: event.flags.rawValue), isRepeat: isRepeat,
                           characters: characters(of: event, code: code, flagsAdded: flagsAdded), time: now)
        let match = reader.read(key) { index in
            switch targets[index] {
            case .snippet(let snippet):
                return snippet.appliesToApp(front)
            case .rule(let trigger):
                if session == nil { session = environment.session() }
                return session?.canFire(trigger) ?? false
            }
        }
        guard let match, let copy = event.copy() else { return false }
        begin(match, key: copy, code: code, front: front, now: now)
        return true
    }

    /// A key of the user's carries its characters. One Dexterity posts itself (it waited, or a layer made it) is
    /// translated with its own flags.
    private func characters(of event: CGEvent, code: UInt16, flagsAdded: Bool) -> String {
        if flagsAdded || event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker,
           let translated = environment.translate(code, event.flags) {
            return translated
        }
        return system.characters(of: event)
    }

    private func begin(_ match: AbbreviationMatch, key: CGEvent, code: UInt16, front: String?, now: TimeInterval) {
        forget()
        tokens += 1
        let token = tokens
        let target = targets[match.pattern]
        takenKeys.insert(code)
        pending = Pending(token: token, key: key, code: code, delete: match.delete, target: target, front: front,
                          startedAt: now, plan: nil, ready: false)
        startWatchdog()
        switch target {
        case .rule: ready(token, nil)
        case .snippet(let snippet): plan(snippet, token: token)
        }
    }

    /// A snippet picked in the "Show snippets" panel (ADR-0054 point 9): inserted as after an abbreviation, with nothing to
    /// delete and no key to give back, into `front` only. From here, the moment of the choice, to the wake event the user's
    /// keys wait, as ever. The text goes only after `release`; `panelStays` is how long the panel is still there before that.
    /// False: another insertion is under way.
    ///
    /// Held keys wait at most `watchdog` seconds from the first. With none held the insertion still ends by itself,
    /// `watchdog` after the panel should be gone.
    func insert(_ snippet: Snippet, front: String, panelStays: TimeInterval = 0,
                keyTyped: @escaping (_ escape: Bool) -> Void = { _ in }, allowed: @escaping () -> Bool) -> Bool {
        guard pending == nil else { return false }
        forget()
        tokens += 1
        let token = tokens
        pending = Pending(token: token, key: nil, code: nil, delete: 0, target: .snippet(snippet), front: front,
                          allowed: allowed, startedAt: environment.now(), plan: nil, ready: false, released: false,
                          holding: false, panelStays: panelStays > 0, staysLong: panelStays > Self.longStay,
                          keyTyped: keyTyped)
        startWatchdog(after: panelStays + Self.watchdog)
        plan(snippet, token: token)
        return true
    }

    /// The panel of the picked snippet is gone. A click from here on may move the cursor; one before it was on the panel, or
    /// elsewhere, which the panel itself hears.
    func panelClosed() {
        guard pending?.released == false else { return }
        pending?.panelStays = false
        pending?.startedAt = environment.now()
        startHolding()
    }

    /// The picked snippet's text may go: the keyboard is back at the app.
    func release() {
        guard pending?.released == false else { return }
        pending?.released = true
        if pending?.ready == true { system.wake() }
    }

    /// The picked snippet is not wanted any more: the keys are given back. The caller says why.
    func dropPicked() {
        guard let pending, pending.key == nil else { return }
        abort(silently: true)
    }

    private func plan(_ snippet: Snippet, token: Int) {
        // The length first: a long text is not even looked through here.
        if snippet.insert == .paste || snippet.text.utf16.count > SnippetLimits.maxTypedLength
            || SnippetTemplate.readsClipboard(snippet.text)
            || SnippetTemplate.dateCount(snippet.text) > Self.maxVariablesOnInput {
            prepare(snippet, token: token)
            return
        }
        guard let rendered = SnippetTemplate.render(snippet.text, date: environment.date(), locale: environment.locale()) else {
            environment.refused(.tooLong)
            prepared(token, nil)
            return
        }
        if SnippetTemplate.isTyped(rendered.text, insert: snippet.insert) {
            ready(token, SnippetPlan(how: .type(rendered.text), cursorMoves: rendered.cursorMoves))
        } else {
            prepare(snippet, token: token)
        }
    }

    private func prepare(_ snippet: Snippet, token: Int) {
        let end = environment.pasteEnded
        let wanted = Atomic(true)
        pending?.wanted = wanted
        environment.prepare(snippet, wanted) { [weak self] plan in
            if let self {
                self.prepared(token, plan)
            } else if let paste = plan?.pasteToken {
                // Nobody is left to paste it: the clipboard still comes back.
                end(paste, false)
            }
        }
    }

    /// The main thread's answer (input thread). One for an insertion that is over only ends its own paste.
    func prepared(_ token: Int, _ plan: SnippetPlan?) {
        guard pending?.token == token else {
            if let paste = plan?.pasteToken { environment.pasteEnded(paste, false) }
            return
        }
        // Without a plan the wake gives the keys back, through the tap and so in order.
        ready(token, plan)
    }

    private func ready(_ token: Int, _ plan: SnippetPlan?) {
        guard pending?.token == token else { return }
        pending?.plan = plan
        pending?.ready = true
        if pending?.released == true { system.wake() }
    }

    func wake(post: (CGEvent) -> Void, replay: (CGEvent) -> Void) {
        guard let insertion = pending, insertion.ready, insertion.released else { return }
        pending = nil
        cancelTimer()
        let fine = insertion.allowed() && environment.mayMatch() && !system.secureInputIsOn() && environment.frontApp() == insertion.front
            && system.secondsSinceClick() > environment.now() - insertion.startedAt
        var inserted = false
        if fine {
            switch insertion.target {
            case .rule(let trigger):
                let session = environment.session()
                if session.canFire(trigger) {
                    press(51, times: insertion.delete, post: post)
                    session.fire(trigger)
                    inserted = true
                }
            case .snippet:
                // A text that is no longer on the clipboard is not pasted: something else would be.
                if let plan = insertion.plan, plan.pasteToken.map(environment.pasteStands) ?? true {
                    press(51, times: insertion.delete, post: post)
                    insert(plan, post: post)
                    inserted = true
                }
            }
        }
        if let paste = insertion.plan?.pasteToken { environment.pasteEnded(paste, inserted) }
        if !inserted {
            if let key = insertion.key, let code = insertion.code {
                takenKeys.remove(code)
                post(marked(key))
            } else if insertion.plan != nil {
                // Without a plan, why was said already (too long, the clipboard).
                environment.refused(.notInserted)
            }
        }
        let decided = waitingDecided, typed = waitingTyped
        waitingDecided = []
        waitingTyped = []
        // These already have the key engine's answer, but the matcher has not read them: they are typed now, in this order. One
        // may complete another abbreviation; the rest then waits for that one.
        for event in decided {
            let out = marked(event)
            if goingOn(out) { post(out) }
        }
        // One of these may complete another abbreviation: the rest then waits for that one, in the same order.
        for event in typed { replay(event) }
        if pending == nil { onIdle?() }
    }

    /// The insertion cannot go on: the keys that waited go out as they were typed. The user's are not marked as Dexterity's,
    /// so they go through the key tap again like any key.
    private func abort(silently: Bool = false) {
        guard let insertion = pending else { return }
        pending = nil
        insertion.wanted?.set(false)
        // What goes out here is not read.
        forget()
        cancelTimer()
        if let code = insertion.code { takenKeys.remove(code) }
        if let paste = insertion.plan?.pasteToken { environment.pasteEnded(paste, false) }
        let decided = waitingDecided, typed = waitingTyped
        waitingDecided = []
        waitingTyped = []
        if let key = insertion.key {
            system.post(marked(key))
        } else if !silently {
            environment.refused(.notInserted)
        }
        for event in decided { system.post(marked(event)) }
        for event in typed {
            event.setIntegerValueField(.eventSourceUserData, value: typingGivenBackMarker)
            system.post(event)
        }
        onIdle?()
    }

    private func marked(_ event: CGEvent) -> CGEvent {
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        return event
    }

    // MARK: - Events of an insertion

    private func insert(_ plan: SnippetPlan, post: (CGEvent) -> Void) {
        // One source for the whole text: making one for every event costs more than the event.
        let source = CGEventSource(stateID: .privateState)
        switch plan.how {
        case .type(let text):
            for chunk in SnippetTemplate.chunks(text) {
                let units = Array(chunk.utf16)
                // Both are made before either is posted: never a down without its up.
                guard let down = makeEvent(0, true, [], source), let up = makeEvent(0, false, [], source) else { break }
                for event in [down, up] {
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    post(event)
                }
            }
        case .paste(let keyCode, _):
            press(keyCode, times: 1, flags: .maskCommand, source: source, post: post)
        }
        press(123, times: plan.cursorMoves, source: source, post: post)
    }

    private func press(_ code: UInt16, times: Int, flags: CGEventFlags = [],
                       source: CGEventSource? = CGEventSource(stateID: .privateState), post: (CGEvent) -> Void) {
        for _ in 0..<max(0, times) {
            // Down and up together, so nothing can stay down. Both are made before either is posted.
            guard let down = makeEvent(code, true, flags, source),
                  let up = makeEvent(code, false, flags, source) else { return }
            post(down)
            post(up)
        }
    }

    /// A key event of Dexterity's own with exactly these flags: what the user holds (Shift, Hyper) is not carried into it.
    private static func event(code: UInt16, down: Bool, flags: CGEventFlags = [], source: CGEventSource?) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code),
                                  keyDown: down) else { return nil }
        event.flags = flags.union(KeySender.ownFlags(of: code))
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        return event
    }

    // MARK: - Watchdog

    private func startWatchdog(after seconds: TimeInterval = TypingController.watchdog) {
        cancelTimer()
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + seconds, 0, 0, 0) { [weak self] _ in
            self?.watchdogFired()
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
        self.timer = timer
    }

    /// The wake event or the main thread's answer did not come in time: the keys are given back.
    func watchdogFired() { abort() }

    private func cancelTimer() {
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
    }
}

/// Posts the key engine's late keys (ADR-0048) past the matcher first: it reads them, takes the one that completes an
/// abbreviation and holds those that must wait. Without abbreviations it only passes on.
final class TypingKeyPosting: KeyPosting {
    private let base: KeyPosting
    var typing: TypedKeySink?
    var makeEvent: (KeyEvent) -> CGEvent? = { $0.makeCGEvent() }

    init(_ base: KeyPosting) { self.base = base }

    func post(_ events: [KeyEvent]) {
        guard let typing else {
            base.post(events)
            return
        }
        for event in events {
            guard let cg = makeEvent(event) else { continue }
            if typing.goingOn(cg) { base.post([event]) }
        }
    }
}
