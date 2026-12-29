import AppKit
import Carbon.HIToolbox
import XCTest
import DexterityCore
@testable import DexterityEngine

/// Who puts the clipboard back, and the other edges of an insertion (#109, ADR-0054). Fakes only.
final class SnippetRestoreTests: XCTestCase {
    private var t: TypingHarness!
    private var mine: ClipboardContents!

    override func setUp() {
        super.setUp()
        t = TypingHarness()
        mine = t.clipboard.items
    }

    override func tearDown() {
        t.tearDown()
        t = nil
        super.tearDown()
    }

    private let lines = Snippet(abbreviation: ";sig", text: "a\nb")

    private func watchdog() { t.onInput { [module = t.module] in module.typingController?.watchdogFired() } }

    private func assertRestored(_ file: StaticString = #filePath, _ line: UInt = #line) {
        XCTAssertEqual(t.clipboard.items, mine, file: file, line: line)
        XCTAssertEqual(t.clipboard.restores, 1, file: file, line: line)
    }

    // MARK: - The restore has an owner

    func testAPasteGivenUpIsUndoneWhileATypedClipboardSnippetFollows() {
        t.save(lines)
        t.save(Snippet(abbreviation: ";clip", text: "<{clipboard}>"))
        t.keys(";sig")
        t.pump(0.05) // Its text is on the clipboard, the wake event not delivered.
        XCTAssertEqual(t.clipboard.puts, ["a\nb"])
        watchdog()
        t.keys(" ;clip")
        t.pump(0.05)
        t.settle()
        t.pump(1.0)
        XCTAssertTrue(t.world.text.hasSuffix("<mine>"), t.world.text)
        assertRestored()
    }

    func testAPasteGivenUpBeforeItIsPreparedNeverTouchesTheClipboardWhenAnotherFollows() {
        t.save(lines)
        t.save(Snippet(abbreviation: ";clip", text: "<{clipboard}>"))
        t.keys(";sig") // The main thread has not prepared it yet.
        watchdog()
        t.keys(" ;clip")
        t.pump(0.05)
        t.settle()
        t.pump(1.0)
        XCTAssertTrue(t.world.text.hasSuffix("<mine>"), t.world.text)
        XCTAssertEqual(t.clipboard.items, mine)
        XCTAssertEqual(t.clipboard.puts, [])
        XCTAssertEqual(t.clipboard.restores, 0)
    }

    /// #129: the insertion is over before the main thread prepares the paste: the clipboard is not taken at all.
    func testAPasteForAnInsertionThatIsOverNeverTakesTheClipboard() {
        for stops in [false, true] {
            t.save(lines)
            t.keys(" ;sig")
            if stops { t.h.engine.stop() } else { watchdog() }
            t.pump(0.3)
            XCTAssertEqual(t.clipboard.puts, [], stops ? "Quit" : "given up")
        }
    }

    func testAnOlderPasteNeverPutsTheOldClipboardUnderANewerOne() {
        t.save(lines)
        t.keys(";sig")
        // The controller is made anew while the first paste is being prepared.
        t.execute(.setSnippetEnabled(id: lines.id, enabled: false))
        t.execute(.setSnippetEnabled(id: lines.id, enabled: true))
        t.keys(" ;sig")
        t.settle()
        XCTAssertTrue(t.world.text.hasSuffix("a\nb"), t.world.text)
        XCTAssertFalse(t.world.text.contains("mine"))
        t.pump(1.0)
        assertRestored()
    }

    /// Given up before the main thread prepared it: the clipboard is not taken (#129).
    func testAPlanThatComesLateEndsItsOwnPaste() {
        t.save(lines)
        t.keys(";sig")
        watchdog()
        t.pump(0.05)
        XCTAssertEqual(t.clipboard.puts, [])
        XCTAssertEqual(t.clipboard.items, mine)
        XCTAssertEqual(t.clipboard.restores, 0)
    }

    /// The plan was already on its way when the insertion was given up: it still ends its own paste.
    func testAPlanOnItsWayWhenTheInsertionIsGivenUpEndsItsPaste() {
        var environment = TypingEnvironment()
        environment.mayMatch = { true }
        environment.frontApp = { "app" }
        var arrive: ((SnippetPlan?) -> Void)?
        var ended: [Int] = []
        var wanted: Atomic<Bool>?
        environment.prepare = { _, flag, done in wanted = flag; arrive = done }
        environment.pasteEnded = { token, posted in if !posted { ended.append(token) } }
        let controller = TypingController(system: FakeTypingSystem(), environment: environment)
        controller.configure([.snippet(lines)])
        for character in ";sig" {
            _ = controller.goingOn(TypingKeys.event(TypingKeys.code(for: character), down: true, characters: String(character)))
        }
        controller.watchdogFired()
        XCTAssertEqual(wanted?.value, false)
        arrive?(SnippetPlan(how: .paste(keyCode: 9, token: 7), cursorMoves: 0))
        XCTAssertEqual(ended, [7])
    }

    func testAnAbortAfterThePlanRestores() {
        t.save(lines)
        t.keys(";sig")
        t.pump(0.05) // Prepared, the wake event not delivered.
        XCTAssertEqual(t.clipboard.puts.count, 1)
        watchdog()
        t.pump(0.05)
        assertRestored()
    }

    func testARefusedInsertionRestoresAtOnce() {
        t.save(lines)
        t.keys(";sig")
        t.pump(0.05)
        t.front("other")
        XCTAssertTrue(t.system.takeWake())
        t.wake()
        t.pump(0.05)
        XCTAssertFalse(t.world.log.contains("9d"), "nothing is pasted")
        assertRestored()
    }

    func testAPlanForAControllerThatIsGoneStillRestores() {
        t.save(lines)
        t.keys(";sig")
        t.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false))
        t.pump(0.05)
        XCTAssertEqual(t.clipboard.puts, [], "nobody is left to paste it (#129)")
        XCTAssertEqual(t.clipboard.items, mine)
    }

    func testTheClipboardVariableReadsTheUsersTextWhileOursIsStillThere() {
        t.save(lines)
        t.save(Snippet(abbreviation: ";clip", text: "<{clipboard}>"))
        t.type(";sig")
        XCTAssertEqual(t.clipboard.text(), "a\nb", "not restored yet")
        t.type(" ;clip")
        XCTAssertEqual(t.world.text, "a\nb <mine>")
        t.pump(1.0)
        assertRestored()
    }

    func testAPasteCarriesTheConcealedAndTransientMarkers() throws {
        // An item of its own: the Mac's clipboard is not touched.
        let types = try XCTUnwrap(SystemClipboard.item(for: "x")).types.map(\.rawValue)
        XCTAssertTrue(types.contains("org.nspasteboard.ConcealedType"), "\(types)")
        XCTAssertTrue(types.contains("org.nspasteboard.TransientType"), "\(types)")
        XCTAssertTrue(types.contains(NSPasteboard.PasteboardType.string.rawValue))
    }

    // MARK: - Work in the tap's callback

    func testALongTextIsPastedEvenWhenItAsksToBeTyped() {
        let long = String(repeating: "x", count: SnippetLimits.maxTypedLength + 1)
        t.save(Snippet(abbreviation: ";long", text: long, insert: .type))
        t.type(";long")
        XCTAssertEqual(t.clipboard.puts, [long])
        XCTAssertEqual(t.world.text, long)
    }

    func testALongTemplateIsNotEvenReadInTheCallback() {
        t.save(Snippet(abbreviation: ";w", text: String(repeating: "{a", count: SnippetLimits.maxTypedLength)))
        t.keys(";w")
        XCTAssertEqual(t.system.wakes, 0)
        t.settle()
    }

    func testManyDatesAreWrittenOnTheMainThread() {
        t.save(Snippet(abbreviation: ";few", text: String(repeating: "{date:y}", count: 5)))
        t.save(Snippet(abbreviation: ";many", text: String(repeating: "{date:y}", count: 6)))
        t.keys(";few")
        XCTAssertEqual(t.system.wakes, 1, "written in the callback")
        t.settle()
        t.keys(" ;many")
        XCTAssertEqual(t.system.wakes, 0, "the main thread has its turn first")
        t.settle()
    }

    func testCharactersThatAppKitTakesForFunctionKeysArePasted() {
        t.save(Snippet(abbreviation: ";del", text: "a\u{F728}", insert: .type))
        t.type(";del")
        XCTAssertEqual(t.clipboard.puts, ["a\u{F728}"])
        XCTAssertFalse(t.world.downs.contains { $0.characters.contains("\u{F728}") })
    }

    // MARK: - Behind the key engine

    /// A key that waited for a double press and went out from the key engine's timer is read, and translated by the layout.
    func testAKeyPostedByTheKeyEnginesTimerCompletesAnAbbreviation() throws {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary
        let list = try XCTUnwrap(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        let pointer = try XCTUnwrap(list.first.flatMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) })
        let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        t.save(Snippet(abbreviation: ";f", text: "found"))
        t.execute(.upsertRule(rule: Rule(name: "twice", trigger: .doublePress("f"), actions: [.showHUD(text: "x")])))
        t.front()
        t.inputMethods.changed?(InputSource(composes: false, layout: layout))
        // The late key comes without characters: only the layout says what it types.
        t.module.typingPosting?.makeEvent = { event in
            let cg = TypingKeys.event(event.code, down: event.isDown ?? true)
            cg.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            return cg
        }
        t.type(";")
        t.down(3, "f")
        t.up(3)
        XCTAssertEqual(t.world.text, ";", "f waits for a second press")
        let end = Date().addingTimeInterval(3)
        while !t.isInserting, t.world.text == ";", Date() < end { t.pump(0.01) }
        t.settle()
        XCTAssertEqual(t.world.text, "found")
    }

    func testTheTapListensToKeyUpsWhileAbbreviationsAreArmed() {
        let up = CGEventMask(1 << CGEventType.keyUp.rawValue)
        XCTAssertEqual(t.tap.mask & up, 0)
        t.save(lines)
        XCTAssertNotEqual(t.tap.mask & up, 0)
    }

    func testEveryEventOfAnInsertionIsMarkedAsDexteritys() {
        t.save(Snippet(abbreviation: ";a", text: "x{cursor}y"))
        t.save(lines)
        for abbreviation in [";a", ";sig"] {
            t.keys(abbreviation)
            let before = t.world.marks.count
            t.settle()
            let marks = t.world.marks.dropFirst(before)
            XCTAssertFalse(marks.isEmpty)
            XCTAssertEqual(Set(marks), [syntheticEventMarker], abbreviation)
        }
    }

    // MARK: - Limits and approvals

    func testNoMoreThanTheMostKeysAreHeld() {
        t.save(Snippet(abbreviation: ";a", text: "1"))
        t.keys(";a") // The completing key's up is the first to wait.
        t.keys(String(repeating: "z", count: (TypingController.maxHeld - 2) / 2))
        t.down(TypingKeys.code(for: "z"), "z")
        XCTAssertEqual(t.onInput { [module = t.module] in module.typingController?.waitingCount }, TypingController.maxHeld)
        XCTAssertTrue(t.isInserting)
        t.up(TypingKeys.code(for: "z"))
        XCTAssertFalse(t.isInserting, "given back")
        XCTAssertEqual(t.system.posted.count, TypingController.maxHeld + 2, "the completing key and all that waited")
    }

    func testAnImportTakesNoMoreThanTheMostSnippets() {
        let many = (0..<SnippetLimits.maxSnippets).map { Snippet(text: "\($0)") }
        guard case .failed = t.h.engine.execute(.importSnippets(snippets: many + [Snippet(text: "more")]), from: .ui) else {
            return XCTFail("5,001 at once")
        }
        let same = Snippet(text: "same")
        guard case .failed = t.h.engine.execute(.importSnippets(snippets: many.map { _ in same } + [same]), from: .ui) else {
            return XCTFail("5,001 entries, one id")
        }
        t.save(Snippet(text: "first"))
        guard case .failed = t.h.engine.execute(.importSnippets(snippets: many), from: .ui) else {
            return XCTFail("5,001 together")
        }
        XCTAssertEqual(t.list().snippets.count, 1)
    }

    func testAFileOverTenMegabytesIsNotWritten() {
        let text = String(repeating: "x", count: SnippetLimits.maxTextLength)
        let big = (0..<600).map { _ in Snippet(text: text) }
        guard case .failed = t.h.engine.execute(.importSnippets(snippets: big), from: .ui) else { return XCTFail("12 MB") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.h.store.snippetsURL.path))
        XCTAssertEqual(t.list().snippets, [])
    }

    func testOnlyWhatWaitsNowCanBeApproved() throws {
        let store = InMemoryRuleApprovalStore()
        t.tearDown()
        t = TypingHarness(approvals: store)
        let gone = Snippet(abbreviation: ";gone", text: "not in the file")
        guard case .failed = t.h.engine.execute(.approveSnippets(fingerprints: [gone.fingerprint.value]), from: .ui) else {
            return XCTFail("nothing waits")
        }
        XCTAssertFalse(store.stored.contains(gone.fingerprint))
    }

    /// Two pasted snippets typed in one go, in an app that reads the clipboard a moment after ⌘V: each gets its own text.
    func testTheSecondPasteWaitsUntilTheAppHasReadTheFirst() {
        t.save(Snippet(abbreviation: ";a", text: "AAA\n"))
        t.save(Snippet(abbreviation: ";b", text: "BBB\n"))
        let lock = NSLock()
        var queue: [CGEvent] = []
        t.tap.eventPoster = { _, event in
            lock.lock()
            queue.append(event.copy()!)
            lock.unlock()
        }
        t.keys(";a;b")
        let end = Date().addingTimeInterval(0.6)
        var due = Date()
        while Date() < end {
            if t.system.takeWake() {
                t.wake()
                due = Date().addingTimeInterval(0.05)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            if Date() >= due {
                lock.lock()
                let events = queue
                queue = []
                lock.unlock()
                events.forEach(t.world.apply)
            }
        }
        XCTAssertEqual(t.world.text, "AAA\nBBB\n")
        XCTAssertFalse(t.isInserting)
    }

    /// An insertion given up while it waits for the paste before it never takes the clipboard from the next one.
    func testAnInsertionGivenUpDuringTheWaitPutsNothing() {
        for (abbreviation, text) in [(";p", "P\n"), (";a", "A\n"), (";b", "B\n")] {
            t.save(Snippet(abbreviation: abbreviation, text: text))
        }
        t.type(";p")
        t.keys(";a")
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        XCTAssertTrue(t.isInserting, "it waits")
        t.execute(.setPaused(paused: true))
        t.execute(.setPaused(paused: false))
        let before = t.world.text
        t.keys(";b")
        t.settle()
        XCTAssertEqual(t.clipboard.puts, ["P\n", "B\n"])
        XCTAssertEqual(t.world.text, before + "B\n")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(t.clipboard.text(), "mine")
    }

    /// Swift takes U+037E (the Greek question mark) for a semicolon: a file that swaps them has another text all the same.
    func testATextChangedToAnEquivalentSpellingWaitsAgain() throws {
        let approved = Snippet(abbreviation: ";run", text: "cd x\u{37E} ls")
        t.save(approved)
        XCTAssertEqual(t.list().waiting, [])
        let file = try String(contentsOf: t.h.store.snippetsURL, encoding: .utf8)
        XCTAssertTrue(file.unicodeScalars.contains("\u{37E}"))
        let changed = String(String.UnicodeScalarView(file.unicodeScalars.map { $0 == "\u{37E}" ? ";" : $0 }))
        try Data(changed.utf8).write(to: t.h.store.snippetsURL)
        t.execute(.reloadConfig)
        XCTAssertEqual(t.list().waiting.count, 1)
        t.type(";run ")
        XCTAssertEqual(t.world.text, ";run ")
        t.execute(.approveSnippets(fingerprints: t.list().waiting.map(\.fingerprint)))
        t.type(";run")
        XCTAssertTrue(t.world.text.utf8.elementsEqual(";run cd x; ls".utf8), "the text that was approved now, not the old one")
    }

    func testAFingerprintIsWorkedOutOncePerChangedSnippet() {
        let snippets = (0..<50).map { Snippet(abbreviation: ";n\($0)", text: "x") }
        t.execute(.importSnippets(snippets: snippets))
        let computed = t.h.engine.snippetPrints.computed
        XCTAssertEqual(computed, 50)
        _ = t.list()
        t.execute(.setSnippetEnabled(id: snippets[0].id, enabled: false))
        XCTAssertEqual(t.h.engine.snippetPrints.computed, computed + 1)
    }
}

/// What the tap asks again when the wake event comes: the controller alone, with a world made by hand.
final class TypingWakeTests: XCTestCase {
    private final class World {
        var mayMatch = true
        var canFire = true
        var stands = true
        var fired = 0
    }

    private func insert(_ target: TypingTarget, change: (World) -> Void) -> (World, [Int64]) {
        let world = World()
        var environment = TypingEnvironment()
        environment.mayMatch = { world.mayMatch }
        environment.frontApp = { "app" }
        environment.session = { KeyEngine.KeyTriggerSession(canFire: { _ in world.canFire }, fire: { _ in world.fired += 1 }) }
        environment.pasteStands = { _ in world.stands }
        environment.prepare = { _, _, done in done(SnippetPlan(how: .paste(keyCode: 9, token: 1), cursorMoves: 0)) }
        let system = FakeTypingSystem()
        let controller = TypingController(system: system, environment: environment)
        controller.configure([target])
        for character in ";a" {
            let event = TypingKeys.event(TypingKeys.code(for: character), down: true, characters: String(character))
            _ = controller.goingOn(event)
        }
        XCTAssertTrue(controller.isInserting)
        change(world)
        var posted: [Int64] = []
        controller.wake(post: { posted.append($0.getIntegerValueField(.keyboardEventKeycode)) }, replay: { _ in })
        return (world, posted)
    }

    private let key = [Int64(TypingKeys.code(for: "a"))]

    func testARuleThatMayNoLongerRunIsNotRun() {
        let rule = TypingTarget.rule(.typed(";a"))
        XCTAssertEqual(insert(rule) { _ in }.0.fired, 1)
        for change in [{ (world: World) in world.canFire = false }, { (world: World) in world.mayMatch = false }] {
            let (world, posted) = insert(rule, change: change)
            XCTAssertEqual(world.fired, 0)
            XCTAssertEqual(posted, key, "the held key goes on")
        }
    }

    func testNothingIsInsertedWhenTypingMayNoLongerBeLookedAt() {
        let snippet = TypingTarget.snippet(Snippet(abbreviation: ";a", text: "1"))
        XCTAssertNotEqual(insert(snippet) { _ in }.1, key)
        XCTAssertEqual(insert(snippet) { $0.mayMatch = false }.1, key)
    }

    func testATextNoLongerOnTheClipboardIsNotPasted() {
        let snippet = TypingTarget.snippet(Snippet(abbreviation: ";a", text: "1", insert: .paste))
        XCTAssertTrue(insert(snippet) { _ in }.1.contains(9))
        XCTAssertEqual(insert(snippet) { $0.stands = false }.1, key)
    }
}

/// Every rule that typing runs asks, whatever it does (#109): a file from outside must not switch on the reading of typing.
final class TypedRuleApprovalTests: XCTestCase {
    private let rule = Rule(id: UUID(), name: "harmless", trigger: .typed(";x"), actions: [.showHUD(text: "hi")])

    func testARuleWithATypedTriggerNeedsApprovalWhateverItDoes() {
        XCTAssertTrue(rule.needsApproval)
        var shortcut = rule
        shortcut.trigger = .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd]))
        XCTAssertFalse(shortcut.needsApproval)
    }

    func testFromOutsideItWaitsAndNothingIsRead() {
        let t = TypingHarness()
        defer { t.tearDown() }
        XCTAssertEqual(t.h.engine.execute(.upsertRule(rule: rule, basedOn: nil), from: .cli), .ok)
        XCTAssertEqual(t.h.engine.status.waitingRules, 1)
        XCTAssertNil(t.tap.typing)
        XCTAssertNil(t.module.typingController)
        t.type(";x")
        XCTAssertEqual(t.world.text, ";x")
        // Approved as shown, it runs.
        t.execute(.approveRules(fingerprints: [rule.fingerprint.value]))
        XCTAssertNotNil(t.tap.typing)
    }

    func testSavedInTheEditorItIsApprovedByTheSave() {
        let t = TypingHarness()
        defer { t.tearDown() }
        t.execute(.upsertRule(rule: rule, basedOn: nil))
        XCTAssertEqual(t.h.engine.status.waitingRules, 0)
        XCTAssertNotNil(t.tap.typing)
    }

    func testTheWaitingListShowsTheAbbreviationAndBothOptions() {
        var typed = rule
        typed.trigger = .typed("a\u{202E}b\"", wordStart: false, exactCase: true)
        let items = ApprovalDisplay.items(typed)
        XCTAssertEqual(items.map(\.kind), [.abbreviation, .typingOptions])
        XCTAssertFalse(items[0].text.contains("\u{202E}"))
        XCTAssertFalse(items[0].text.contains("\""))
        XCTAssertTrue(items[0].hasHiddenCharacters)
        Loc.$override.withValue("en") {
            XCTAssertEqual(ApprovalDisplay.items(typed)[1].text, "Also inside a word.\nCapital letters must match.")
            XCTAssertEqual(ApprovalDisplay.items(rule)[1].text, "Only at the start of a word.\nCapital letters do not matter.")
        }
    }
}
