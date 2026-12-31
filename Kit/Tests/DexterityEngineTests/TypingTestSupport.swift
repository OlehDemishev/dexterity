import XCTest
import DexterityCore
@testable import DexterityEngine

/// Fakes for the abbreviations and snippets (#109, ADR-0054): a real key tap that installs nothing, events made by hand
/// that are never posted, a made-up text field they are applied to, and a clipboard of its own. No key is posted, the
/// Mac's clipboard is never read or written.
final class FakeTypingSystem: TypingSystem {
    private let lock = NSLock()
    private var wakeCount = 0
    private var postedEvents: [CGEvent] = []
    let secure = Atomic(false)
    /// A fixed answer, for clicks whose age does not matter; `click()` for one that gets older, as a real one does.
    let sinceClick = Atomic(TimeInterval.infinity)
    private let clickedAt = Atomic<Date?>(nil)
    func click() { clickedAt.set(Date()) }

    var wakes: Int { lock.lock(); defer { lock.unlock() }; return wakeCount }
    /// Events given back outside the tap (only when an insertion cannot go on).
    var posted: [CGEvent] { lock.lock(); defer { lock.unlock() }; return postedEvents }

    func takeWake() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard wakeCount > 0 else { return false }
        wakeCount -= 1
        return true
    }

    func characters(of event: CGEvent) -> String { TypingWorld.characters(of: event) }
    func secureInputIsOn() -> Bool { secure.value }
    func secondsSinceClick() -> TimeInterval { min(sinceClick.value, clickedAt.value.map { Date().timeIntervalSince($0) } ?? .infinity) }
    func wake() { lock.lock(); wakeCount += 1; lock.unlock() }
    func post(_ event: CGEvent) { lock.lock(); postedEvents.append(event); lock.unlock() }
}

final class FakeClipboard: ClipboardAccess {
    private(set) var changeCount = 1
    private(set) var items: ClipboardContents = .init(items: [[.init(type: "public.utf8-plain-text", data: Data("mine".utf8)),
                                                          .init(type: "public.rtf", data: Data("{rtf}".utf8))]])
    private(set) var puts: [String] = []
    private(set) var restores = 0
    private(set) var textReads = 0
    var tooLarge = false
    var putFails = false

    func text() -> String {
        textReads += 1
        let data = items.items.first?.first { $0.type == "public.utf8-plain-text" }?.data
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    func contents(maxBytes: Int) -> ClipboardContents? { tooLarge ? nil : items }
    func put(_ text: String) -> Bool {
        if putFails { return false }
        puts.append(text)
        items = .init(items: [[.init(type: "public.utf8-plain-text", data: Data(text.utf8))]])
        changeCount += 1
        return true
    }
    func copy(_ text: String) -> Bool { put(text) }
    func restore(_ contents: ClipboardContents) {
        restores += 1
        items = contents
        changeCount += 1
    }
    func pasteKeyCode() -> UInt16 { 9 }
    /// Someone else copies.
    func userCopies(_ text: String) {
        items = .init(items: [[.init(type: "public.utf8-plain-text", data: Data(text.utf8))]])
        changeCount += 1
    }
}

final class FakeInputMethods: InputMethodWatching {
    private(set) var changed: ((InputSource) -> Void)?
    private(set) var starts = 0
    func start(changed: @escaping (InputSource) -> Void) {
        starts += 1
        self.changed = changed
        changed(InputSource(composes: false, layout: nil))
    }
    func stop() { changed = nil }
    var composing = false
    func composesNow() -> Bool { composing }
}

/// The app in front: a text with a cursor, to which the events that reach it are applied in order.
final class TypingWorld {
    // Written on the input thread and read by the test on main.
    private let lock = NSRecursiveLock()
    private var _before = ""
    private var _after = ""
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var before: String { get { locked { _before } } set { locked { _before = newValue } } }
    var after: String { get { locked { _after } } set { locked { _after = newValue } } }
    var text: String { locked { _before + _after } }
    /// Every key event that reached the app: "<code><d or u>".
    private var _log: [String] = []
    var log: [String] { locked { _log } }
    /// Keys down in the app's eyes.
    private var _down: Set<Int64> = []
    var down: Set<Int64> { locked { _down } }
    var clipboard: () -> String = { "" }
    /// Every key that went down in the app, with what it typed.
    private var _downs: [(code: Int64, characters: String, command: Bool)] = []
    var downs: [(code: Int64, characters: String, command: Bool)] { locked { _downs } }
    /// The mark (`eventSourceUserData`) of every key event that reached the app.
    private var _marks: [Int64] = []
    var marks: [Int64] { locked { _marks } }

    static func characters(of event: CGEvent) -> String {
        var length = 0
        var units = [UniChar](repeating: 0, count: 64)
        event.keyboardGetUnicodeString(maxStringLength: 64, actualStringLength: &length, unicodeString: &units)
        return String(decoding: units.prefix(length), as: UTF16.self)
    }

    func apply(_ event: CGEvent) { locked { applyLocked(event) } }

    private func applyLocked(_ event: CGEvent) {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard event.type == .keyDown || event.type == .keyUp else { return }
        _marks.append(event.getIntegerValueField(.eventSourceUserData))
        _log.append("\(code)\(event.type == .keyDown ? "d" : "u")")
        guard event.type == .keyDown else {
            _down.remove(code)
            return
        }
        _down.insert(code)
        _downs.append((code, Self.characters(of: event), event.flags.contains(.maskCommand)))
        if event.flags.contains(.maskCommand) {
            if code == 9 { before += clipboard() }
            return
        }
        switch code {
        case 51: if !before.isEmpty { before.removeLast() }
        case 123: if !before.isEmpty { after = String(before.removeLast()) + after }
        case 124: if !after.isEmpty { before.append(after.removeFirst()) }
        case 36: before += "\n"
        default: before += Self.characters(of: event)
        }
    }
}

/// Made-up keys: a character has its own key code, so nothing depends on a keyboard layout.
enum TypingKeys {
    static let delete: UInt16 = 51, left: UInt16 = 123, returnKey: UInt16 = 36, tab: UInt16 = 48, escape: UInt16 = 53

    static func code(for character: Character) -> UInt16 {
        switch character {
        case " ": return 49
        case "\n": return returnKey
        default:
            // 200 upwards: no real key, so no list of special keys holds them.
            return 200 + UInt16(character.unicodeScalars.first!.value % 4000)
        }
    }

    /// macOS saying it disabled the tap.
    static func disabled() -> CGEvent {
        let event = event(0, down: true)
        event.type = .tapDisabledByTimeout
        return event
    }

    static func event(_ code: UInt16, down: Bool, characters: String = "", flags: CGEventFlags = [], isRepeat: Bool = false) -> CGEvent {
        let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: CGKeyCode(code), keyDown: down)!
        event.flags = flags
        let units = Array(characters.utf16)
        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        if isRepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        return event
    }
}

/// An engine with the real keyboard module and the real key tap (never installed), driven by hand.
final class TypingHarness {
    let system = FakeTypingSystem()
    let clipboard = FakeClipboard()
    let inputMethods = FakeInputMethods()
    let tap = KeyEventTap(installs: false)
    let world = TypingWorld()
    let poster = FakeKeyPoster()
    let module: KeyboardModule
    let h: EngineHarness
    static let front = "test.front"

    init(root: URL? = nil, approvals: RuleApprovalStoring = InMemoryRuleApprovalStore(), watchInterval: TimeInterval = 0.05,
         switcherKeys: SwitcherKeyBackend = NoSwitcherKeys(), mouseKeys: MouseKeysBackend = NoMouseKeys()) {
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster,
                                secureInputIsOn: { [system] in system.secure.value }, now: KeyTest.now,
                                watchInterval: watchInterval, modifierFlags: { [] }, typingSystem: system,
                                mouseKeys: mouseKeys)
        h = EngineHarness(root: root, keyboardModule: module, ruleApprovals: approvals, switcherKeys: switcherKeys, clipboard: clipboard,
                          inputMethods: inputMethods, secureInput: { [system] in system.secure.value })
        let world = self.world
        world.clipboard = { [clipboard] in clipboard.items.items.first?.first.map { String(decoding: $0.data, as: UTF8.self) } ?? "" }
        tap.eventPoster = { _, event in world.apply(event) }
        // The key engine's replacements carry the character of their made-up code, as a keyboard layout would give it.
        tap.makeEvent = { [layout] event in
            let cg = TypingKeys.event(event.code, down: event.isDown ?? true, characters: layout.value[event.code] ?? "",
                                      flags: CGEventFlags(rawValue: event.flags.rawValue))
            cg.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            return cg
        }
        tap.replacementPoster = { [weak tap] _, events in
            guard let tap else { return }
            for event in events { if let cg = tap.makeEvent(event) { world.apply(cg) } }
        }
        h.engine.start()
        front()
    }

    /// What the made-up layout types for a key code, for replacements.
    let layout: Atomic<[UInt16: String]> = {
        var map: [UInt16: String] = [49: " "]
        for scalar in "abcdefghijklmnopqrstuvwxyz;:ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#!.,".unicodeScalars {
            map[TypingKeys.code(for: Character(scalar))] = String(scalar)
        }
        return Atomic(map)
    }()

    func maps(_ code: UInt16, to characters: String) {
        var map = layout.value
        map[code] = characters
        layout.set(map)
    }

    func front(_ bundle: String = TypingHarness.front) { h.engine.frontApp.activated(bundle) }

    func tearDown() {
        h.tearDown()
        tap.replacementPoster = { _, _ in }
        tap.eventPoster = { _, _ in }
    }

    func onInput<T>(_ body: @escaping () -> T) -> T { h.engine.inputThread.performSync(body) }

    /// What the tap's callback does with one event; what it lets through reaches the world.
    @discardableResult
    func deliver(_ event: CGEvent) -> Bool {
        let tap = self.tap, world = self.world
        return onInput {
            guard let out = tap.handle(type: event.type, event: event) else { return false }
            world.apply(out.takeUnretainedValue())
            return true
        }
    }

    func down(_ code: UInt16, _ characters: String = "", flags: CGEventFlags = [], isRepeat: Bool = false) {
        deliver(TypingKeys.event(code, down: true, characters: characters, flags: flags, isRepeat: isRepeat))
    }

    func up(_ code: UInt16, flags: CGEventFlags = []) { deliver(TypingKeys.event(code, down: false, flags: flags)) }

    func press(_ code: UInt16, _ characters: String = "", flags: CGEventFlags = []) {
        down(code, characters, flags: flags)
        up(code, flags: flags)
    }

    /// Each character down and up, without waking: what follows a completed abbreviation waits.
    func keys(_ text: String) {
        for character in text { press(TypingKeys.code(for: character), String(character)) }
    }

    /// Types, and delivers the wake event after every key that asked for one, as the event system would a moment later.
    func type(_ text: String) {
        for character in text {
            press(TypingKeys.code(for: character), String(character))
            settle()
        }
    }

    var isInserting: Bool { onInput { [module] in module.typingController?.isInserting ?? false } }

    /// Waits for the main thread's part of an insertion and delivers the wake events, until no insertion is under way.
    func settle(file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(3)
        repeat {
            if system.takeWake() {
                wake()
            } else if !isInserting {
                return
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.002))
            }
        } while Date() < end
        XCTFail("the insertion did not finish", file: file, line: line)
    }

    /// The wake event comes through the tap.
    func wake() {
        let event = TypingKeys.event(127, down: false)
        event.setIntegerValueField(.eventSourceUserData, value: typingWakeMarker)
        XCTAssertFalse(deliver(event), "the wake event never reaches an app")
    }

    func execute(_ command: Command, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(command, from: .ui), .ok, file: file, line: line)
    }

    func save(_ snippet: Snippet, file: StaticString = #filePath, line: UInt = #line) {
        execute(.saveSnippet(snippet: snippet), file: file, line: line)
    }

    func list() -> SnippetList {
        guard case .snippets(let list) = h.engine.execute(.listSnippets, from: .ui) else {
            XCTFail("no list")
            return SnippetList(snippets: [], waiting: [])
        }
        return list
    }

    /// Runs the main queue for a moment (statuses, restores).
    func pump(_ seconds: TimeInterval = 0.05) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
