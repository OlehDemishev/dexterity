import XCTest
@testable import DexterityCore

/// "Menu shortcuts" (#113, ADR-0057): the hold, the walk over made-up menus, the key names and the columns.
final class MenuHoldTests: XCTestCase {
    private var machine = MenuHoldMachine()
    private var quiet: TimeInterval? = 100
    private var secure = false
    private var downKeys: Set<UInt16> = [54, 55]

    private func command(_ down: Bool, at time: TimeInterval, code: UInt16 = 55, extra: KeyFlags = []) -> [MenuHoldEffect] {
        var flags = down ? KeyFlags.flags(forModifierCode: code)! : []
        flags.formUnion(extra)
        return machine.see(KeyEvent(code: code, kind: .flagsChanged, flags: flags, time: time))
    }

    private func tick(_ now: TimeInterval) -> [MenuHoldEffect] {
        let down = downKeys
        return machine.tick(now: now, MenuHoldSurroundings(secondsSinceActivity: quiet, secureInput: secure) { down.contains($0) })
    }

    func testReadsAtHalfTheHoldAndOpensAtTheHold() {
        XCTAssertEqual(command(true, at: 10), [])
        XCTAssertEqual(machine.deadline, 10.5)
        XCTAssertEqual(tick(10.4), [], "early")
        XCTAssertEqual(tick(10.5), [.read(generation: 1, byHold: true)])
        XCTAssertEqual(machine.deadline, 11)
        XCTAssertFalse(machine.isOpen)
        XCTAssertEqual(tick(11), [.open(generation: 1)])
        XCTAssertTrue(machine.isOpen)
        XCTAssertEqual(command(false, at: 12), [.close])
        XCTAssertNil(machine.deadline)
    }

    func testTheHoldTimeIsTheSetting() {
        machine = MenuHoldMachine(settings: MenuShortcutsSettings(holdSeconds: 3))
        _ = command(true, at: 0)
        XCTAssertEqual(machine.deadline, 1.5)
        _ = tick(1.5)
        XCTAssertEqual(machine.deadline, 3)
    }

    func testWhichCommandKeyIsTheSetting() {
        for (side, code, opens) in [(CommandSide.either, UInt16(54), true), (.either, 55, true), (.left, 55, true), (.left, 54, false),
                                    (.right, 54, true), (.right, 55, false)] {
            machine = MenuHoldMachine(settings: MenuShortcutsSettings(side: side))
            _ = command(true, at: 0, code: code)
            XCTAssertEqual(machine.deadline != nil, opens, "\(side) \(code)")
        }
    }

    /// A key, another modifier or the other Command key: nothing opens until Command is pressed again.
    func testAnythingElseSpoilsUntilTheNextPress() {
        let spoilers: [(String, KeyEvent)] = [
            ("a key", .down(8, at: 0.2, flags: .command)),
            ("a key let go", .up(8, at: 0.2, flags: .command)),
            ("shift", KeyEvent(code: 56, kind: .flagsChanged, flags: [.command, .shift], time: 0.2)),
            ("the other Command", KeyEvent(code: 54, kind: .flagsChanged, flags: KeyFlags(rawValue: 0x10_0018), time: 0.2)),
            ("Caps Lock", KeyEvent(code: 57, kind: .flagsChanged, flags: [.command, .capsLock], time: 0.2))
        ]
        for (name, event) in spoilers {
            machine = MenuHoldMachine()
            _ = command(true, at: 0)
            _ = machine.see(event)
            XCTAssertNil(machine.deadline, name)
            _ = machine.see(.up(8, at: 0.3, flags: .command))
            XCTAssertEqual(tick(5), [], name)
            _ = command(false, at: 6)
            _ = command(true, at: 7)
            XCTAssertEqual(tick(7.5), [.read(generation: machine.generation, byHold: true)], "\(name): the next press is fresh")
        }
    }

    func testAModifierOrAKeyDownBeforeCommandMeansItIsNotAlone() {
        XCTAssertEqual(command(true, at: 0, extra: .shift), [])
        XCTAssertNil(machine.deadline)
        _ = command(false, at: 1)
        _ = machine.see(.down(8, at: 2))
        _ = command(true, at: 2.5)
        XCTAssertNil(machine.deadline, "a key is held")
        _ = command(false, at: 3)
        _ = machine.see(.up(8, at: 3.1))
        _ = command(true, at: 3.5)
        XCTAssertNotNil(machine.deadline)
    }

    /// A key that went down long ago and was never seen up: the keyboard's state decides.
    func testAKeyHeldLongStopsItAtTheDeadline() {
        _ = machine.see(.down(8, at: 0))
        downKeys = [55, 8]
        _ = command(true, at: 10)
        XCTAssertNotNil(machine.deadline)
        XCTAssertEqual(tick(10.5), [])
        XCTAssertNil(machine.deadline)
        _ = command(false, at: 11)
        downKeys = [55]
        _ = command(true, at: 12)
        XCTAssertEqual(tick(12.5).count, 1, "it went up unseen")
    }

    func testAClickOrScrollBeforeItOpensStopsIt() {
        for quiet: TimeInterval? in [0, 0.3, nil] {
            machine = MenuHoldMachine()
            self.quiet = 100
            _ = command(true, at: 0)
            _ = tick(0.5)
            self.quiet = quiet
            XCTAssertEqual(tick(1), [.close], "\(String(describing: quiet)): the reading is stopped")
            XCTAssertFalse(machine.isOpen)
            XCTAssertNil(machine.deadline)
        }
    }

    /// Activity from before the Command key went down does not count.
    func testAClickBeforeCommandDoesNotStopIt() {
        quiet = 0.7
        _ = command(true, at: 10)
        XCTAssertEqual(tick(10.5).count, 1)
    }

    func testAnOpenListClosesAtAClickSecureInputOrACommandThatWentUpUnseen() {
        let ends: [(String, () -> Void)] = [
            ("click", { self.quiet = 0.02 }),
            ("unknown", { self.quiet = nil }),
            ("secure input", { self.secure = true }),
            ("command gone", { self.downKeys = [] })
        ]
        for (name, end) in ends {
            machine = MenuHoldMachine()
            (quiet, secure, downKeys) = (100, false, [55])
            _ = command(true, at: 0)
            _ = tick(0.5)
            _ = tick(1)
            XCTAssertEqual(tick(1.1), [], name)
            end()
            XCTAssertEqual(tick(1.2), [.close], name)
            XCTAssertNil(machine.deadline, name)
        }
    }

    func testAKeyClosesAHeldList() {
        _ = command(true, at: 0)
        _ = tick(0.5)
        _ = tick(1)
        XCTAssertEqual(machine.see(.down(1, at: 2, flags: .command)), [.close])
        XCTAssertEqual(machine.see(.up(1, at: 2.1, flags: .command)), [])
        XCTAssertEqual(tick(9), [])
    }

    // MARK: - Opened by the action

    func testTheActionOpensAListThatStays() {
        XCTAssertEqual(machine.action(now: 5), [.read(generation: 1, byHold: false), .open(generation: 1)])
        XCTAssertTrue(machine.isOpen)
        // The modifiers of the trigger, Command among them, and the keys let go: it stays.
        XCTAssertEqual(command(true, at: 5.1), [])
        XCTAssertEqual(command(false, at: 5.2), [])
        XCTAssertEqual(machine.see(.up(8, at: 5.3)), [])
        XCTAssertEqual(machine.see(.down(8, at: 5.35, isRepeat: true)), [], "the trigger's key held")
        XCTAssertTrue(machine.isOpen)
        XCTAssertEqual(machine.see(.down(53, at: 6)), [.close], "Escape")
        XCTAssertFalse(machine.isOpen)
    }

    func testTheSameTriggerAgainClosesIt() {
        _ = machine.action(now: 0)
        XCTAssertEqual(machine.action(now: 3), [.close])
        XCTAssertFalse(machine.isOpen)
        // A keyboard trigger: its key closes the list first, then its rule runs.
        _ = machine.action(now: 10)
        XCTAssertEqual(machine.see(.down(46, at: 12)), [.close])
        XCTAssertEqual(machine.action(now: 12.01), [])
        XCTAssertFalse(machine.isOpen)
        XCTAssertEqual(machine.action(now: 12.02).count, 2, "once only")
    }

    /// The click or swipe that ran the rule is not over at once: the mouse is watched only after it is quiet.
    func testAClickClosesItOnceTheMouseWasQuiet() {
        _ = machine.action(now: 0)
        quiet = 0
        XCTAssertEqual(tick(0.1), [], "the button of the trigger is still down")
        quiet = 0.05
        XCTAssertEqual(tick(0.2), [])
        quiet = 0.2
        XCTAssertEqual(tick(0.3), [], "quiet: watched from here")
        quiet = 0.5
        XCTAssertEqual(tick(0.4), [])
        quiet = 0.01
        XCTAssertEqual(tick(0.5), [.close])
    }

    func testEveryEndClosesAndTwiceDoesNothing() {
        _ = command(true, at: 0)
        XCTAssertEqual(machine.end(), [], "nothing was read yet")
        XCTAssertNil(machine.deadline)
        _ = command(false, at: 1)
        _ = command(true, at: 2)
        _ = tick(2.5)
        XCTAssertEqual(machine.end(), [.close])
        XCTAssertEqual(machine.end(), [])
        XCTAssertEqual(tick(9), [])
        _ = command(false, at: 10)
        _ = machine.action(now: 11)
        XCTAssertEqual(machine.end(), [.close])
        XCTAssertEqual(machine.end(), [])
    }

    func testAChangedSettingEndsIt() {
        _ = machine.action(now: 0)
        XCTAssertEqual(machine.change(MenuShortcutsSettings(holdSeconds: 2)), [.close])
        XCTAssertEqual(machine.settings.holdSeconds, 2)
    }

    // MARK: - Random

    /// Random keys, modifiers, clicks and ends: a held list opens only if Command was down alone for the whole time, it always
    /// closes, and every answer is a value (the machine has no way to change an event).
    func testRandomStreams() {
        let seed = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        var random = SeededRandom(seed: seed)
        var opened = 0
        for round in 0..<600 {
            machine = MenuHoldMachine(settings: MenuShortcutsSettings(holdSeconds: 0.6))
            var now = 10.0
            var held: Set<UInt16> = []
            var lastActivity = 0.0
            var aloneSince: TimeInterval?
            var byHold = false
            func flags() -> KeyFlags {
                var flags = KeyFlags()
                for code in held { flags.formUnion(KeyFlags.flags(forModifierCode: code) ?? []) }
                return flags
            }
            func check(_ effects: [MenuHoldEffect], _ step: Int) {
                let message = "MODEL_SEED=\(seed) round \(round) step \(step)"
                for effect in effects {
                    if case .open = effect {
                        opened += 1
                        byHold = true
                        guard let since = aloneSince else { return XCTFail("opened with Command not alone, \(message)") }
                        XCTAssertGreaterThanOrEqual(now - since, 0.6 - 1e-6, message)
                        XCTAssertLessThan(lastActivity, since, message)
                    }
                    if effect == .close { byHold = false }
                }
                if byHold { XCTAssertTrue(held.contains(55) || held.contains(54), message) }
            }
            for step in 0..<80 {
                now += [0.01, 0.05, 0.2, 0.4, 0.7].randomElement(using: &random)!
                switch Int.random(in: 0..<10, using: &random) {
                case 0...4:
                    // A modifier goes down or up.
                    let code: UInt16 = [55, 55, 55, 54, 56].randomElement(using: &random)!
                    let down = !held.contains(code)
                    if down { held.insert(code) } else { held.remove(code) }
                    let event = KeyEvent(code: code, kind: .flagsChanged, flags: flags(), time: now)
                    let effects = machine.see(event)
                    if down, held.count == 1, code == 55 || code == 54 { aloneSince = now } else { aloneSince = nil }
                    check(effects, step)
                case 5:
                    let effects = machine.see(.down(8, at: now, flags: flags()))
                    check(effects + machine.see(.up(8, at: now, flags: flags())), step)
                    aloneSince = nil
                case 6:
                    lastActivity = now
                case 7:
                    check(machine.end(), step)
                    aloneSince = nil
                default:
                    break
                }
                while let deadline = machine.deadline, deadline <= now {
                    let down = held
                    let real = now
                    now = deadline
                    let quiet = lastActivity == 0 ? 100 : max(0, now - lastActivity)
                    check(machine.tick(now: now, MenuHoldSurroundings(secondsSinceActivity: now < lastActivity ? 0 : quiet) { down.contains($0) }), step)
                    now = real
                }
            }
            // Everything let go: nothing stays.
            now += 5
            for code in held {
                held.remove(code)
                check(machine.see(KeyEvent(code: code, kind: .flagsChanged, flags: flags(), time: now)), 100)
            }
            XCTAssertFalse(machine.isOpen, "MODEL_SEED=\(seed) round \(round)")
            XCTAssertNil(machine.deadline, "MODEL_SEED=\(seed) round \(round)")
        }
        XCTAssertGreaterThan(opened, 20, "MODEL_SEED=\(seed): the streams must reach an open list")
    }
}

// MARK: - The menus

/// Made-up menus that count every question.
private final class FakeMenus: MenuSource {
    final class Node {
        var title: String
        var keys: MenuKeyFacts
        var enabled: Bool
        var children: [Node]
        var submenu: Bool
        init(_ title: String, _ character: String? = nil, enabled: Bool = true, _ children: [Node]? = nil) {
            self.title = title
            keys = MenuKeyFacts(character: character)
            self.enabled = enabled
            self.children = children ?? []
            submenu = children != nil
        }
    }

    var bar: [Node]
    var titlesAsked: [String] = []
    var questions = 0
    /// After this many questions the app no longer answers.
    var diesAfter = Int.max

    init(_ bar: [Node]) { self.bar = bar }

    private func ask() throws {
        questions += 1
        if questions > diesAfter { throw MenuSourceDead() }
    }

    func barItems() throws -> [Node] {
        try ask()
        return bar
    }

    func menu(ofBarItem node: Node) throws -> Node? {
        try ask()
        return node
    }

    func items(of menu: Node) throws -> [Node] {
        try ask()
        return menu.children
    }

    func facts(of item: Node) throws -> MenuItemFacts<Node>? {
        try ask()
        return MenuItemFacts(keys: item.keys, enabled: item.enabled, submenu: item.submenu ? item : nil)
    }

    func title(of node: Node) throws -> String? {
        try ask()
        titlesAsked.append(node.title)
        return node.title
    }
}

final class MenuWalkerTests: XCTestCase {
    private typealias Node = FakeMenus.Node

    private func menus() -> FakeMenus {
        FakeMenus([
            Node("Apple", nil, [Node("Force Quit", "q")]),
            Node("File", nil, [
                Node("New", "n"),
                Node("Secret recent file"),
                Node("Open Recent", nil, [Node("Private budget"), Node("Clear Menu")]),
                Node(""),
                Node("Export", nil, [Node("As PDF", "p", enabled: false), Node("Deeper", nil, [Node("As Text", "t")])])
            ]),
            Node("History", nil, [Node("A visited page")]),
            Node("Edit", nil, [Node("Undo", "z")])
        ])
    }

    func testACancelledReadingAsksNothingMoreAndATimedOutOneOnlyForNames() {
        for cancelled in [true, false] {
            let source = menus()
            var questions = 0
            // Over once "As Text", two submenus deep, was read.
            let list = MenuWalker.read(source, appleMenu: false, isCancelled: { cancelled && source.titlesAsked.contains("As Text") }, shouldStop: {
                questions += 1
                return source.titlesAsked.contains("As Text")
            })
            XCTAssertFalse(list.complete)
            XCTAssertGreaterThan(questions, 5)
            let after = source.titlesAsked.drop { $0 != "As Text" }.dropFirst()
            XCTAssertEqual(Array(after), cancelled ? [] : ["Deeper", "Export", "File"])
        }
    }

    func testOrderPathsAndOnlyItemsWithAShortcut() {
        let source = menus()
        let list = MenuWalker.read(source, appleMenu: false) { false }
        XCTAssertTrue(list.complete)
        XCTAssertEqual(list.menus.map(\.title), ["File", "Edit"])
        XCTAssertEqual(list.menus[0].rows.map(\.text), ["New", "Export ▸ As PDF", "Export ▸ Deeper ▸ As Text"])
        XCTAssertEqual(list.menus[0].rows.map(\.keys), ["⌘N", "⌘P", "⌘T"])
        XCTAssertEqual(list.menus[0].rows.map(\.enabled), [true, false, true])
    }

    /// ADR-0057 point 8: only the titles of items with a shortcut and of the menus that lead to them are asked.
    func testNoOtherTitleIsAsked() {
        let source = menus()
        _ = MenuWalker.read(source, appleMenu: false) { false }
        XCTAssertEqual(Set(source.titlesAsked), ["File", "New", "Export", "As PDF", "Deeper", "As Text", "Edit", "Undo"])
    }

    func testTheAppleMenuOnlyWhenAsked() {
        XCTAssertEqual(MenuWalker.read(menus(), appleMenu: true) { false }.menus.first?.title, "Apple")
        let source = menus()
        _ = MenuWalker.read(source, appleMenu: false) { false }
        XCTAssertFalse(source.titlesAsked.contains("Force Quit"), "not even read")
    }

    func testTimeOverKeepsWhatCameAndSaysSo() {
        let source = menus()
        var questions = 0
        // The bar, the File menu, its items, then "New": facts and title.
        let list = MenuWalker.read(source, appleMenu: false) {
            questions += 1
            return questions > 6
        }
        XCTAssertFalse(list.complete)
        XCTAssertEqual(list.menus.map(\.title), ["File"])
        XCTAssertEqual(list.menus[0].rows.map(\.text), ["New"])
    }

    func testAHungAppIsAskedNothingMore() {
        for after in 0...20 {
            let source = menus()
            source.diesAfter = after
            let list = MenuWalker.read(source, appleMenu: false) { false }
            XCTAssertFalse(list.complete, "\(after)")
            XCTAssertEqual(source.questions, after + 1, "\(after): the reading ends at the first silence")
        }
    }

    func testTwoThousandItems() {
        let items = (0..<2000).map { Node("Item \($0)", $0 % 2 == 0 ? "a" : nil) }
        let list = MenuWalker.read(FakeMenus([Node("Apple", nil, []), Node("Big", nil, items)]), appleMenu: false) { false }
        XCTAssertTrue(list.complete)
        XCTAssertEqual(list.menus.first?.rows.count, 1000)
        let endless = (0..<(MenuWalker.maxItems + 1)).map { Node("Item \($0)", "a") }
        XCTAssertFalse(MenuWalker.read(FakeMenus([Node("Apple", nil, []), Node("Big", nil, endless)]), appleMenu: false) { false }.complete)
    }

    func testAMenuThatHoldsItselfEnds() {
        let loop = Node("Loop", nil, [Node("Inside", "a")])
        loop.children.append(loop)
        let list = MenuWalker.read(FakeMenus([Node("Apple", nil, []), Node("Top", nil, [loop])]), appleMenu: false) { false }
        XCTAssertFalse(list.isEmpty)
    }
}

final class MenuKeyTests: XCTestCase {
    private func text(_ character: String? = nil, key: Int? = nil, glyph: Int? = nil, modifiers: Int = 0) -> String? {
        MenuKeyFacts(character: character, virtualKey: key, glyph: glyph, modifiers: modifiers).text
    }

    func testModifiers() {
        XCTAssertEqual(text("s"), "⌘S")
        XCTAssertEqual(text("s", modifiers: 1), "⇧⌘S")
        XCTAssertEqual(text("s", modifiers: 7), "⌃⌥⇧⌘S")
        XCTAssertEqual(text("s", modifiers: 8), "S")
        XCTAssertEqual(text("f", modifiers: 8 | 4), "⌃F")
        XCTAssertNil(text("f", modifiers: 16), "a modifier nobody knows is left out, not guessed")
    }

    func testKeysThatTypeNothing() {
        XCTAssertEqual(text(key: 123), "⌘←")
        XCTAssertEqual(text(key: 51), "⌘⌫")
        XCTAssertEqual(text(key: 96), "⌘F5")
        XCTAssertEqual(text(glyph: 0x1B), "⌘⎋")
        XCTAssertEqual(text(glyph: 0x6F), "⌘F1")
        XCTAssertEqual(text(glyph: 0x8F), "⌘F16")
        XCTAssertEqual(text("\u{F700}"), "⌘↑")
        XCTAssertEqual(text("\u{8}"), "⌘⌫")
        XCTAssertEqual(text("\r"), "⌘↩")
        XCTAssertEqual(text(" "), "⌘" + KeyCodes.displayName(for: "space"))
        XCTAssertEqual(text("s", key: 1), "⌘S", "a code that types a character is not what is shown")
    }

    func testWhatCannotBeNamedIsLeftOut() {
        XCTAssertNil(text())
        XCTAssertNil(text(""))
        XCTAssertNil(text(key: 0), "0 is also what an item without a shortcut may say")
        XCTAssertNil(text(glyph: 0))
        XCTAssertNil(text(glyph: 0x61))
        XCTAssertNil(text("\u{2}"))
        XCTAssertNil(text("\u{200B}"))
        XCTAssertNil(text("\u{F8FF}"))
        XCTAssertNil(text("ab"))
    }
}

final class MenuColumnTests: XCTestCase {
    private func rows(_ columns: MenuColumns) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for case .row(let menu, _) in columns.columns.flatMap({ $0 }) { result[menu, default: 0] += 1 }
        return result
    }

    func testAFewMakeOneColumn() {
        let columns = MenuColumns.pack(rowCounts: [2, 0, 3], lines: 40, maxColumns: 5)
        XCTAssertEqual(columns.columns, [[.title(menu: 0), .row(menu: 0, row: 0), .row(menu: 0, row: 1), .gap,
                                          .title(menu: 2), .row(menu: 2, row: 0), .row(menu: 2, row: 1), .row(menu: 2, row: 2)]])
        XCTAssertEqual(columns.missing, 0)
    }

    func testManySpreadOverColumnsAndNoColumnIsTooLong() {
        for lines in [2, 5, 17, 30, 60] {
            for count in 1...6 {
                let counts = [12, 30, 1, 7, 45, 3, 22].prefix(count + 1).map { $0 }
                let columns = MenuColumns.pack(rowCounts: counts, lines: lines, maxColumns: 4)
                XCTAssertLessThanOrEqual(columns.columns.count, 4)
                for column in columns.columns {
                    XCTAssertLessThanOrEqual(column.count, lines, "\(lines) \(counts)")
                    if case .title = column.last { XCTFail("a title at the end of a column, \(lines) \(counts)") }
                    XCTAssertNotEqual(column.first, .gap)
                }
                // Whole menus: each is there with all its rows, or counted as missing.
                let shown = rows(columns)
                for (menu, count) in shown { XCTAssertEqual(count, counts[menu], "\(lines) \(counts)") }
                XCTAssertEqual(shown.count + columns.missing, counts.count, "\(lines) \(counts)")
            }
        }
    }

    func testGapsThatColumnsMakeUnnecessaryDoNotMakeAColumnTooLong() {
        let columns = MenuColumns.pack(rowCounts: [4, 5, 2], lines: 5, maxColumns: 3)
        XCTAssertEqual(columns.columns.map(\.count), [5, 5, 5])
        XCTAssertEqual(columns.missing, 0)
    }

    func testWhatHasNoRoomIsCountedByWholeMenus() {
        let columns = MenuColumns.pack(rowCounts: [5, 300, 4], lines: 10, maxColumns: 2)
        XCTAssertEqual(columns.missing, 1)
        XCTAssertEqual(rows(columns), [0: 5, 2: 4])
        XCTAssertEqual(MenuColumns.pack(rowCounts: [300], lines: 10, maxColumns: 2), MenuColumns(columns: [], missing: 1))
    }
}

final class MenuShortcutsSettingsTests: XCTestCase {
    func testDefaultsAndLimits() {
        let settings = MenuShortcutsSettings()
        XCTAssertEqual(settings.holdSeconds, 1)
        XCTAssertEqual(settings.side, .either)
        XCTAssertFalse(settings.showAppleMenu)
        XCTAssertEqual(MenuShortcutsSettings(holdSeconds: 0.1).holdSeconds, 0.5)
        XCTAssertEqual(MenuShortcutsSettings(holdSeconds: 9).holdSeconds, 3)
        XCTAssertEqual(MenuShortcutsSettings(holdSeconds: .nan).holdSeconds, 1)
    }

    func testReadsLenientlyAndWritesNothingForTheDefaults() {
        var module = ModuleSettings()
        module.options[MenuShortcutsSettings.optionKey] = #"{"holdSeconds":"x","side":"both","exceptions":["com.example.a",3],"new":1}"#
        XCTAssertEqual(MenuShortcutsSettings(settings: module), MenuShortcutsSettings(exceptions: ["com.example.a"]))
        XCTAssertEqual(ModuleOptions.unreadable(in: module), [])
        module.options[MenuShortcutsSettings.optionKey] = "not json"
        XCTAssertEqual(ModuleOptions.unreadable(in: module), [MenuShortcutsSettings.optionKey])
        MenuShortcutsSettings().write(into: &module)
        XCTAssertNil(module.options[MenuShortcutsSettings.optionKey])
        let chosen = MenuShortcutsSettings(holdSeconds: 2, side: .right, showAppleMenu: true, exceptions: ["com.example.a"])
        chosen.write(into: &module)
        XCTAssertEqual(MenuShortcutsSettings(settings: module), chosen)
        XCTAssertTrue(chosen.isException("com.Example.A"))
    }
}

final class MenuShortcutsActionTests: XCTestCase {
    func testTheActionIsOneKeyOfJSONAndNeedsNoApproval() throws {
        let data = try JSONEncoder().encode(Action.showMenuShortcuts)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"showMenuShortcuts":{}}"#)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: data), .showMenuShortcuts)
        let rule = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.cmd, .opt])),
                        actions: [.showMenuShortcuts])
        XCTAssertFalse(rule.needsApproval)
        XCTAssertFalse(rule.executesCode)
        XCTAssertNotEqual(rule.fingerprint,
                          Rule(id: rule.id, name: "", trigger: rule.trigger, actions: [.showSnippets]).fingerprint)
        XCTAssertEqual(ActionKind.showMenuShortcuts.makeDefault(), .showMenuShortcuts)
        XCTAssertFalse(Action.showMenuShortcuts.title.isEmpty)
    }
}
