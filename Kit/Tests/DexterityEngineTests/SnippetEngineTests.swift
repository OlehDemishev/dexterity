import Carbon.HIToolbox
import XCTest
import DexterityCore
@testable import DexterityEngine

/// Text triggers and snippets through the engine, the keyboard module and the key tap (#109, ADR-0054). Fakes only.
final class SnippetEngineTests: XCTestCase {
    private var t: TypingHarness!

    override func setUp() {
        super.setUp()
        t = TypingHarness()
    }

    override func tearDown() {
        t.tearDown()
        t = nil
        super.tearDown()
    }

    private let address = Snippet(name: "Address", abbreviation: ";addr", text: "12 Main Street")

    private func assertNothingHeld(_ file: StaticString = #filePath, _ line: UInt = #line) {
        XCTAssertEqual(t.world.down, [], "a key stayed down in the app", file: file, line: line)
        XCTAssertFalse(t.isInserting, file: file, line: line)
        XCTAssertEqual(t.onInput { [module = t.module] in module.typingController?.waitingCount ?? 0 }, 0, file: file, line: line)
    }

    // MARK: - Off unless used

    func testWithoutSnippetsNothingIsReadAndTheTapIsAsBefore() {
        XCTAssertNil(t.tap.typing)
        XCTAssertNil(t.tap.onKeyEvent)
        XCTAssertNil(t.module.typingController)
        XCTAssertEqual(t.inputMethods.starts, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.h.store.snippetsURL.path))
        t.type(";addr ")
        XCTAssertEqual(t.world.text, ";addr ")
    }

    func testASnippetWithoutAnAbbreviationOrSwitchedOffArmsNothing() {
        t.save(Snippet(text: "menu only"))
        t.save(Snippet(abbreviation: ";off", text: "x", enabled: false))
        XCTAssertNil(t.tap.typing)
        t.save(address)
        XCTAssertNotNil(t.tap.typing)
        t.execute(.setSnippetEnabled(id: address.id, enabled: false))
        XCTAssertNil(t.tap.typing)
        XCTAssertNil(t.module.typingController)
    }

    // MARK: - Inserting

    func testTheAbbreviationIsReplacedAndNothingStaysDown() {
        t.save(address)
        t.type("to ;addr, ok")
        XCTAssertEqual(t.world.text, "to 12 Main Street, ok")
        assertNothingHeld()
        XCTAssertEqual(t.clipboard.puts, [], "typed, not pasted")
        XCTAssertEqual(t.clipboard.textReads, 0)
    }

    func testTheKeyThatCompletesItIsHeldBack() {
        t.save(address)
        t.keys(";addr")
        XCTAssertEqual(t.world.text, ";add", "the r never reached the app")
        XCTAssertTrue(t.isInserting)
        t.settle()
        XCTAssertEqual(t.world.text, "12 Main Street")
        assertNothingHeld()
    }

    func testWhatIsTypedWhileItRunsComesAfterTheText() {
        t.save(address)
        t.keys(";addr")
        t.keys(" and more")
        XCTAssertEqual(t.world.text, ";add", "everything waits")
        t.wake()
        XCTAssertEqual(t.world.text, "12 Main Street and more")
        assertNothingHeld()
    }

    func testASecondAbbreviationTypedWhileTheFirstRunsGetsItsTurn() {
        t.save(address)
        t.keys(";addr ;addr!")
        t.wake()
        t.settle()
        XCTAssertEqual(t.world.text, "12 Main Street 12 Main Street!")
        assertNothingHeld()
    }

    func testTheCompletingKeysUpNeverArrivesAlone() {
        t.save(address)
        t.keys(";add")
        let r = TypingKeys.code(for: "r")
        t.down(r, "r")
        t.down(r, "r", isRepeat: true)
        t.settle()
        t.down(r, "r", isRepeat: true)
        t.up(r)
        XCTAssertEqual(t.world.text, "12 Main Street")
        XCTAssertFalse(t.world.log.contains("\(r)d"))
        XCTAssertFalse(t.world.log.contains("\(r)u"))
        assertNothingHeld()
    }

    func testALostUpOfTheHeldKeyDoesNotEatItsNextPress() {
        t.save(address)
        t.keys(";add")
        let r = TypingKeys.code(for: "r")
        t.down(r, "r")
        t.settle()
        t.press(r, "r")
        XCTAssertEqual(t.world.text, "12 Main Streetr")
        assertNothingHeld()
    }

    func testAHeldShiftIsNotCarriedIntoTheDeletesOrTheText() {
        t.save(Snippet(abbreviation: ";ok!", text: "fine"))
        t.keys(";ok")
        t.press(TypingKeys.code(for: "!"), "!", flags: .maskShift)
        var flags: [CGEventFlags] = []
        let world = t.world
        t.tap.eventPoster = { _, event in
            flags.append(event.flags.intersection([.maskShift, .maskCommand, .maskAlternate, .maskControl]))
            world.apply(event)
        }
        t.wake()
        XCTAssertEqual(t.world.text, "fine")
        XCTAssertEqual(flags.filter { !$0.isEmpty }.count, 0)
    }

    func testAChangedFrontAppGetsNothingInsertedAndTheKeyGoesOn() {
        t.save(address)
        t.keys(";addr")
        t.front("other.app")
        t.wake()
        XCTAssertEqual(t.world.text, ";addr", "the held key is given back, nothing is deleted")
        assertNothingHeld()
    }

    func testAClickWhileItRunsInsertsNothing() {
        t.save(address)
        t.keys(";addr")
        t.system.sinceClick.set(0)
        t.wake()
        XCTAssertEqual(t.world.text, ";addr")
    }

    func testWithoutTheWakeEventTheKeysAreGivenBack() {
        t.save(address)
        t.keys(";addr x")
        t.pump(TypingController.watchdog + 0.3)
        XCTAssertFalse(t.isInserting)
        let posted = t.system.posted.map { "\($0.getIntegerValueField(.keyboardEventKeycode))\($0.type == .keyDown ? "d" : "u")" }
        XCTAssertEqual(posted.first, "\(TypingKeys.code(for: "r"))d")
        XCTAssertEqual(posted.count, 6, "the r, its up, the space and the x, down and up")
    }

    func testPauseSleepAndStoppingTheModuleGiveTheKeysBack() {
        let commands: [Command] = [.setPaused(paused: true), .setModuleEnabled(moduleID: "keyboard", enabled: false)]
        for command in commands {
            let t = TypingHarness()
            defer { t.tearDown() }
            t.save(address)
            t.keys(";addr x")
            t.execute(command)
            _ = t.onInput { true }
            XCTAssertFalse(t.isInserting, command.summary)
            XCTAssertEqual(t.system.posted.count, 4 + 2, "\(command.summary): r down, up, space and x")
        }
    }

    // MARK: - How it reaches the app

    func testSeveralLinesArePastedAndTheClipboardComesBack() {
        t.save(Snippet(abbreviation: ";sig", text: "Best\nOleh", insert: .type))
        let before = t.clipboard.items
        t.type(";sig")
        XCTAssertEqual(t.world.text, "Best\nOleh")
        XCTAssertEqual(t.clipboard.puts, ["Best\nOleh"])
        XCTAssertFalse(t.world.log.contains("36d"), "Return is never pressed")
        t.pump(1.0)
        XCTAssertEqual(t.clipboard.items, before)
        XCTAssertEqual(t.clipboard.restores, 1)
        assertNothingHeld()
    }

    func testSomethingCopiedMeanwhileIsNotRestoredOver() {
        t.save(Snippet(abbreviation: ";sig", text: "a\nb"))
        t.type(";sig")
        t.clipboard.userCopies("new")
        t.pump(1.0)
        XCTAssertEqual(t.clipboard.restores, 0)
        XCTAssertEqual(t.clipboard.text(), "new")
    }

    func testTwoPastesInARowStillRestoreTheUsersClipboard() {
        t.save(Snippet(abbreviation: ";sig", text: "a\nb"))
        let before = t.clipboard.items
        t.type(";sig ;sig")
        t.pump(1.0)
        XCTAssertEqual(t.clipboard.items, before)
        XCTAssertEqual(t.clipboard.restores, 1)
    }

    func testQuitRestoresTheClipboardAtOnce() {
        t.save(Snippet(abbreviation: ";sig", text: "a\nb"))
        let before = t.clipboard.items
        t.type(";sig")
        t.h.engine.stop()
        XCTAssertEqual(t.clipboard.items, before)
    }

    func testAClipboardThatCannotBeKeptIsNotTouched() {
        var shown: [String] = []
        t.h.engine.onShowHUD = { shown.append($0) }
        t.clipboard.tooLarge = true
        t.save(Snippet(abbreviation: ";sig", text: "a\nb"))
        t.type(";sig")
        t.pump()
        XCTAssertEqual(t.clipboard.puts, [])
        XCTAssertEqual(t.world.text, ";sig", "the key goes on as typed")
        XCTAssertEqual(shown.count, 1)
        assertNothingHeld()
    }

    func testTheClipboardVariableReadsTheUsersClipboardOnlyWhenAskedAndTypesOneLine() {
        t.save(address)
        t.type(";addr ")
        XCTAssertEqual(t.clipboard.textReads, 0)
        t.save(Snippet(abbreviation: ";clip", text: "[{clipboard}]{cursor}."))
        t.type(";clip")
        XCTAssertEqual(t.world.before, "12 Main Street [mine]")
        XCTAssertEqual(t.world.after, ".")
        XCTAssertEqual(t.clipboard.puts, [])
    }

    func testAClipboardOfSeveralLinesIsPastedNeverTyped() {
        t.clipboard.userCopies("rm -rf x\n")
        t.save(Snippet(abbreviation: ";clip", text: "{clipboard}", insert: .type))
        t.type(";clip")
        XCTAssertEqual(t.clipboard.puts, ["rm -rf x\n"])
        XCTAssertFalse(t.world.log.contains("36d"))
    }

    // MARK: - Rules

    func testATextTriggerRunsItsRuleAndDeletesTheAbbreviation() {
        let rule = Rule(name: "Pause", trigger: .typed(";pause"), actions: [.showHUD(text: "hi")])
        t.execute(.upsertRule(rule: rule))
        var shown: [String] = []
        t.h.engine.onShowHUD = { shown.append($0) }
        t.type("x ;PAUSE y")
        t.pump()
        XCTAssertEqual(t.world.text, "x  y")
        XCTAssertEqual(shown, ["hi"])
        XCTAssertFalse(t.h.engine.status.lastEvent.lowercased().contains("pause"), "nothing typed in the status")
        assertNothingHeld()
    }

    func testARuleThatCannotRunHereDoesNotTakePart() {
        let rule = Rule(name: "There", trigger: .typed(";p"), onlyInApps: ["other.app"], actions: [.showHUD(text: "hi")])
        t.execute(.upsertRule(rule: rule))
        t.type(";p")
        XCTAssertEqual(t.world.text, ";p")
        t.front("other.app")
        t.type(";p")
        XCTAssertEqual(t.world.text, ";p")
        assertNothingHeld()
    }

    func testARuleThatCannotRunHereLeavesTheAbbreviationToASnippetAndNothingWaits() {
        t.execute(.upsertRule(rule: Rule(name: "There", trigger: .typed(";p"), onlyInApps: ["other.app"], actions: [.showHUD(text: "hi")])))
        t.keys(";p")
        XCTAssertFalse(t.isInserting)
        XCTAssertEqual(t.world.text, ";p")
        t.save(Snippet(abbreviation: ";p", text: "snippet"))
        t.type(" ;p")
        XCTAssertEqual(t.world.text, ";p snippet")
    }

    func testASnippetLimitedToAnAppDoesNotTakePartElsewhere() {
        t.save(Snippet(abbreviation: ";a", text: "x", exceptApps: [TypingHarness.front]))
        t.type(";a")
        XCTAssertEqual(t.world.text, ";a")
    }

    func testARuleFromOutsideWaitsAndIsNotArmed() {
        let rule = Rule(name: "Shell", trigger: .typed(";sh"), actions: [.runShell(command: "true")])
        XCTAssertEqual(t.h.engine.execute(.upsertRule(rule: rule), from: .cli), .ok)
        XCTAssertNil(t.tap.typing)
    }

    // MARK: - Forgetting

    private func assertForgotten(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ between: (TypingHarness) -> Void) {
        let t = TypingHarness()
        defer { t.tearDown() }
        t.save(address, file: file, line: line)
        t.type(";ad")
        between(t)
        t.type("dr")
        XCTAssertFalse(t.world.text.contains("Main"), what, file: file, line: line)
        t.type(" ;addr")
        XCTAssertTrue(t.world.text.contains("Main"), "\(what): and it works again", file: file, line: line)
    }

    func testEveryReasonToForget() {
        assertForgotten("another app, and back") { $0.front("other.app"); $0.front() }
        assertForgotten("a cursor key") { $0.press(TypingKeys.left) }
        assertForgotten("Tab") { $0.press(TypingKeys.tab, "\t") }
        assertForgotten("Return") { $0.press(TypingKeys.returnKey, "\r") }
        assertForgotten("Escape") { $0.press(TypingKeys.escape, "\u{1b}") }
        assertForgotten("a Command shortcut") { $0.press(TypingKeys.code(for: "a"), "a", flags: .maskCommand) }
        assertForgotten("a Control shortcut") { $0.press(TypingKeys.code(for: "a"), "a", flags: .maskControl) }
        assertForgotten("a dead key") { $0.press(TypingKeys.code(for: "e"), "") }
        // A new chord changes what the key engine is armed with: an end.
        assertForgotten("an end of the key engine") {
            $0.execute(.upsertRule(rule: Rule(name: "chord", trigger: .chord("j", "k"), actions: [.showHUD(text: "x")])))
        }
        assertForgotten("Pause") { $0.execute(.setPaused(paused: true)); $0.execute(.setPaused(paused: false)) }
        assertForgotten("a changed set") { $0.save(Snippet(abbreviation: ";zz", text: "z")) }
        assertForgotten("a rule that ran") { _ = $0.h.engine.execute(.runActions(actions: [.showHUD(text: "x")]), from: .ui) }
        assertForgotten("an input source change") { $0.inputMethods.changed?(InputSource(composes: false, layout: nil)) }
        assertForgotten("the key tap disabled") { t in
            _ = t.onInput { [tap = t.tap] in tap.handle(type: .tapDisabledByTimeout, event: TypingKeys.event(0, down: true)) != nil }
        }
    }

    /// The click and Secure Input are asked about at each key: what was typed before one counts no more.
    func testAClickOrSecureInputInTheMiddleForgets() {
        t.save(address)
        t.type(";ad")
        t.system.sinceClick.set(0)
        t.type("d")
        t.system.sinceClick.set(.infinity)
        t.type("r")
        XCTAssertEqual(t.world.text, ";addr")
        t.type(" ;ad")
        t.system.secure.set(true)
        t.type("d")
        t.system.secure.set(false)
        t.type("r")
        XCTAssertEqual(t.world.text, ";addr ;addr")
        t.type(" ;addr")
        XCTAssertEqual(t.world.text, ";addr ;addr 12 Main Street")
    }

    func testSecureInputThatComesOnWhileItRunsInsertsNothing() {
        t.save(address)
        t.keys(";addr")
        t.system.secure.set(true)
        t.wake()
        XCTAssertEqual(t.world.text, ";addr")
    }

    func testNothingIsMatchedWhileAnInputMethodComposesOrInDexterityOrAnExcludedApp() {
        t.save(address)
        t.inputMethods.changed?(InputSource(composes: true, layout: nil))
        t.type(";addr")
        XCTAssertEqual(t.world.text, ";addr")
        t.inputMethods.changed?(InputSource(composes: false, layout: nil))
        t.h.engine.frontApp.bundleID.set(nil)
        t.type(";addr")
        XCTAssertEqual(t.world.text, ";addr;addr")
    }

    func testNothingIsReadInAnExcludedApp() throws {
        t.save(address)
        t.h.clock.advance(5)
        try writeText(#"{"excludedApps":["game"]}"#, to: t.h.store.configURL)
        t.execute(.reloadConfig)
        t.front("game")
        t.type(";addr")
        XCTAssertEqual(t.world.text, ";addr")
        t.front()
        t.type(" ;addr")
        XCTAssertEqual(t.world.text, ";addr 12 Main Street")
    }

    func testAnApprovalSharedByTwoSnippetsStaysWhileOneOfThemDoes() {
        let twin = Snippet(abbreviation: ";addr", text: address.text)
        t.execute(.importSnippets(snippets: [address, twin]))
        t.execute(.deleteSnippet(id: address.id))
        XCTAssertEqual(t.list().waiting, [])
    }

    // MARK: - Behind the key engine

    func testAKeyThatWaitedAsATapHoldKeyCompletesAnAbbreviation() {
        t.save(Snippet(abbreviation: ";f", text: "found"))
        t.execute(.saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "f", modifiers: .cmd)])))
        t.maps(3, to: "f")
        t.front()
        t.type(";")
        t.down(3, "f")
        XCTAssertEqual(t.world.text, ";", "f waits for the key engine")
        t.up(3)
        t.settle()
        XCTAssertEqual(t.world.text, "found")
        assertNothingHeld()
    }

    /// Reads a layout's table (nothing is selected or changed).
    func testKeysDexterityPostsItselfAreTranslatedWithTheirOwnFlags() throws {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary
        let list = try XCTUnwrap(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        let pointer = try XCTUnwrap(list.first.flatMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) })
        let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        func read(_ code: UInt16, _ flags: CGEventFlags = []) -> String {
            KeyboardLayout.characters(layout: layout, code: code, flags: flags, keyboardType: 40)
        }
        XCTAssertEqual(read(0), "a")
        XCTAssertEqual(read(0, .maskShift), "A")
        XCTAssertEqual(read(18, .maskShift), "!")
        XCTAssertEqual(read(14, .maskAlternate), "", "the dead key of the acute accent")
    }

    /// Keys the key engine decides while a text is inserted are read when they are typed, not passed by.
    func testKeysDecidedByTheKeyEngineWhileItRunsAreStillRead() {
        t.save(Snippet(abbreviation: ";a", text: "1"))
        t.save(Snippet(abbreviation: "bc", text: "2", wordStart: false))
        t.keys(";a")
        t.onInput { [module = t.module, world = t.world] in
            for character in "bcd" {
                let event = TypingKeys.event(TypingKeys.code(for: character), down: true, characters: String(character))
                event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
                if module.typingController?.goingOn(event) == true { world.apply(event) }
            }
        }
        t.wake()
        t.settle()
        XCTAssertEqual(t.world.text, "12d")
    }

    /// #129: an end forgets what it took, as the key engine does (ADR-0052): a later up is the app's, or a key whose up was
    /// missed while the tap was blind would stay down. Repeats of the key still held stay swallowed.
    func testAfterAnEndTheUpOfATakenKeyGoesOnAndItsRepeatsDoNot() {
        for tapDisabled in [true, false] {
            t.save(address)
            t.type(" ")
            t.world.before = ""
            t.keys(";add")
            let r = TypingKeys.code(for: "r")
            t.down(r, "r")
            t.settle()
            if tapDisabled {
                t.deliver(TypingKeys.disabled())
            } else {
                t.onInput { [module = t.module] in module.typingController?.end() }
            }
            t.down(r, "r", isRepeat: true)
            XCTAssertEqual(t.world.text, "12 Main Street", "the repeat of the held key is not typed")
            let before = t.world.log.filter { $0 == "\(r)u" }.count
            t.up(r)
            XCTAssertEqual(t.world.log.filter { $0 == "\(r)u" }.count, before + 1, "the up goes on")
            t.press(r, "r")
            XCTAssertEqual(t.world.text, "12 Main Streetr", "the next press is typed")
        }
    }

    /// #129: Super can hold Shift or Option. The event keeps the characters it was made with; the matcher reads what the app
    /// makes of the flags it goes on with.
    func testAKeyThatGoesOnWithHeldShiftIsReadAsTheAppGetsIt() {
        t.save(Snippet(abbreviation: ";A", text: "upper", exactCase: true))
        t.save(Snippet(abbreviation: ";a", text: "lower", exactCase: true))
        t.keys(";")
        let a = TypingKeys.code(for: "a")
        t.onInput { [tap = t.tap] in
            tap.onKeyEvent = { $0.kind == .down ? .passAfter([], flags: .shift) : .pass }
        }
        t.onInput { [module = t.module] in
            module.typingController?.environment.translate = { _, flags in flags.contains(.maskShift) ? "A" : "a" }
        }
        t.down(a, "a")
        t.settle()
        XCTAssertEqual(t.world.text, "upper")
    }

    /// #129: a key event that cannot be made posts nothing: never a down without its up.
    func testATextIsNeverTypedWithADownAndNoUp() {
        t.save(address)
        t.onInput { [module = t.module] in
            let real = module.typingController!.makeEvent
            module.typingController!.makeEvent = { code, down, flags, source in
                code == 0 && !down ? nil : real(code, down, flags, source)
            }
        }
        t.type(";addr")
        XCTAssertEqual(t.world.down, [])
        XCTAssertFalse(t.world.log.contains("0d"))
    }

    /// #129: with a stay of 0.8 s plus the wait before the text, held keys would reach their one second: a key let go ends
    /// the stay.
    func testAKeyLetGoEndsAStayThatWouldUseUpTheWait() {
        t.save(address)
        // A key's up, and a modifier's: macOS reports that one as a change of the flags.
        for type: CGEventType in [.keyUp, .flagsChanged] {
            var ended = false
            t.onInput { [module = t.module] in
                let controller = module.typingController!
                XCTAssertTrue(controller.insert(self.address, front: TypingHarness.front, panelStays: 0.8,
                                                keyTyped: { _ in ended = true }, allowed: { true }))
                let event = TypingKeys.event(type == .keyUp ? TypingKeys.returnKey : 55, down: false)
                event.type = type
                _ = controller.takes(event)
                controller.dropPicked()
            }
            XCTAssertTrue(ended, "\(type.rawValue)")
        }
    }

    // MARK: - Privacy

    func testNothingTypedStaysInMemory() {
        t.save(address)
        let secret = "Zq9#XvKw7!"
        t.type(secret)
        t.type(" ;ad")
        var found: [String] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ value: Any, _ path: String, _ depth: Int) {
            guard depth < 12 else { return }
            if let text = value as? String {
                for piece in ["Zq", "q9", "9#", "Xv", "Kw", "w7"] where text.contains(piece) { found.append(path) }
                return
            }
            if let character = value as? Character, "ZqX#KvW7".contains(character) { found.append(path) }
            // The abbreviations themselves are known: what matters is what was typed.
            if value is TypingTarget || value is [TypingTarget] { return }
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .class {
                guard seen.insert(ObjectIdentifier(value as AnyObject)).inserted else { return }
            }
            for child in mirror.children { walk(child.value, path + "." + (child.label ?? "_"), depth + 1) }
        }
        t.onInput { [module = t.module] in walk(module.typingController as Any, "typing", 0) }
        XCTAssertEqual(found, [])
        XCTAssertGreaterThan(seen.count, 1, "the walk went somewhere")
    }

    func testNothingOfASnippetInStatusOrLogsAndCommandsAreForTheAppOnly() throws {
        t.save(Snippet(name: "SECRETNAME", abbreviation: ";secretabbr", text: "SECRETTEXT"))
        t.type(";secretabbr")
        t.pump()
        let status = String(decoding: try JSONEncoder().encode(t.h.engine.status), as: UTF8.self)
        XCTAssertFalse(status.lowercased().contains("secret"))
        for command: Command in [.listSnippets, .saveSnippet(snippet: address), .approveSnippets(fingerprints: []),
                                 .importSnippets(snippets: [address]), .deleteSnippet(id: address.id),
                                 .setSnippetEnabled(id: address.id, enabled: true)] {
            XCTAssertTrue(command.isUIOnly)
            XCTAssertFalse(command.summary.contains("Main Street"))
            for transport: Transport in [.cli, .url, .http, .mcp] { XCTAssertEqual(transport.decision(for: command), .deny) }
        }
        // The files that read typing say nothing.
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardizedFileURL
        for file in ["DexterityEngine/Input/TypingController.swift", "DexterityEngine/Actions/SnippetClipboard.swift",
                     "DexterityCore/Snippets/AbbreviationMatcher.swift", "DexterityCore/Snippets/TypedTextReader.swift",
                     "DexterityCore/Snippets/SnippetRendering.swift", "DexterityCore/Snippets/Snippet.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
                XCTAssertFalse(text.contains(word), "\(file): \(word)")
            }
        }
    }

    // MARK: - Approvals and the file

    private func write(_ json: String) throws {
        t.h.clock.advance(5)
        try writeText(json, to: t.h.store.snippetsURL)
        t.execute(.reloadConfig)
        t.front()
    }

    func testASnippetFromTheFileWaitsUntilApprovedAndAChangeWaitsAgain() throws {
        try write(#"{"snippets":[{"abbreviation":";a","text":"one"}]}"#)
        XCTAssertNil(t.tap.typing)
        t.type(";a")
        XCTAssertEqual(t.world.text, ";a")
        let waiting = t.list().waiting
        XCTAssertEqual(waiting.map(\.snippet.text), ["one"])
        XCTAssertEqual(t.h.engine.status.waitingSnippets, 1)
        // A save made from nothing allowed approves nothing.
        t.save(waiting[0].snippet)
        XCTAssertEqual(t.list().waiting.count, 1)
        t.execute(.approveSnippets(fingerprints: [waiting[0].fingerprint]))
        t.type(" ;a")
        XCTAssertEqual(t.world.text, ";a one")
        try write(#"{"snippets":[{"abbreviation":";a","text":"two"}]}"#)
        XCTAssertEqual(t.list().waiting.count, 1)
        XCTAssertNil(t.tap.typing)
    }

    func testAnEditInTheWindowIsApprovedAndTheOldApprovalWithdrawn() throws {
        t.save(address)
        var changed = address
        changed.text = "new place"
        t.execute(.saveSnippet(snippet: changed, basedOn: address.fingerprint.value))
        XCTAssertEqual(t.list().waiting, [])
        try write(String(decoding: try SnippetTransfer.export([address]), as: UTF8.self))
        XCTAssertEqual(t.list().waiting.count, 1, "the old text is no longer approved")
    }

    func testImportApprovesAndReplacesByID() {
        t.execute(.importSnippets(snippets: [address, Snippet(abbreviation: ";b", text: "bee")]))
        XCTAssertEqual(t.list().waiting, [])
        var other = address
        other.text = "elsewhere"
        t.execute(.importSnippets(snippets: [other]))
        XCTAssertEqual(t.list().snippets.map(\.text), ["elsewhere", "bee"])
        t.type(";addr")
        XCTAssertEqual(t.world.text, "elsewhere")
        t.execute(.deleteSnippet(id: address.id))
        XCTAssertEqual(t.list().snippets.map(\.text), ["bee"])
    }

    func testASaveNeverOverwritesAChangeOnDisk() throws {
        t.save(address)
        t.h.clock.advance(5)
        try writeText(#"{"snippets":[]}"#, to: t.h.store.snippetsURL)
        XCTAssertNotEqual(t.h.engine.execute(.saveSnippet(snippet: Snippet(text: "x")), from: .ui), .ok)
        XCTAssertEqual(t.list().snippets, [])
    }

    func testUnreadableEntriesSurviveASave() throws {
        try write(#"{"snippets":[{"text":""},{"abbreviation":";a","text":"one","insert":"shout"}]}"#)
        XCTAssertEqual(t.list().unreadable, 2)
        t.save(address)
        let file = try String(contentsOf: t.h.store.snippetsURL, encoding: .utf8)
        XCTAssertTrue(file.contains("shout"))
    }
}
