import XCTest
@testable import DexterityCore

/// Protection from ⌘Q and ⌘W (#112, ADR-0060 point 1): settings, which key counts and the machine, with made-up times.
final class QuitProtectionTests: XCTestCase {
    private let q: UInt16 = 12, w: UInt16 = 13, tab: UInt16 = 48, app = "com.example.app"
    private let cmd: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]

    private func machine(_ quit: QuitProtectionMode = .hold, _ close: QuitProtectionMode = .pressTwice,
                         apps: [String] = [], rule: QuitProtectionApps = .allExceptListed) -> QuitProtection {
        QuitProtection(settings: QuitProtectionSettings(quit: quit, close: close, holdTime: 0.6, secondPressTime: 1,
                                                        appsRule: rule, apps: apps))
    }

    // MARK: - Settings

    func testTheDefaultsAreOffAndLeaveNoOption() {
        let settings = QuitProtectionSettings()
        XCTAssertFalse(settings.isOn)
        XCTAssertEqual(settings.holdTime, 0.6)
        XCTAssertEqual(settings.secondPressTime, 1)
        var module = ModuleSettings()
        module.options[QuitProtectionSettings.optionKey] = "x"
        settings.write(into: &module)
        XCTAssertNil(module.options[QuitProtectionSettings.optionKey])
    }

    func testSettingsAreLenientAndClamped() {
        var module = ModuleSettings()
        module.options[QuitProtectionSettings.optionKey] = #"{"quit":"hold","close":"sing","holdTime":9,"secondPressTime":0.1,"apps":["a.b",3,""],"appsRule":7}"#
        let settings = QuitProtectionSettings(settings: module)
        XCTAssertEqual(settings.quit, .hold)
        XCTAssertEqual(settings.close, .off)
        XCTAssertEqual(settings.holdTime, 1.5)
        XCTAssertEqual(settings.secondPressTime, 0.5)
        XCTAssertEqual(settings.apps, ["a.b"])
        XCTAssertEqual(settings.appsRule, .allExceptListed)
        module.options[QuitProtectionSettings.optionKey] = "not json"
        XCTAssertEqual(QuitProtectionSettings(settings: module), QuitProtectionSettings())
    }

    func testARoundTripKeepsEverything() {
        let settings = QuitProtectionSettings(quit: .pressTwice, close: .hold, holdTime: 1, secondPressTime: 2, appsRule: .onlyListed, apps: ["A.b"])
        var module = ModuleSettings()
        settings.write(into: &module)
        XCTAssertEqual(QuitProtectionSettings(settings: module), settings)
    }

    func testProblemsAreShownAndNothingIsFixed() {
        let twice = QuitProtectionSettings(quit: .hold, apps: ["com.a.B", "com.a.b", "COM.A.B"])
        XCTAssertEqual(twice.apps.count, 3)
        XCTAssertEqual(twice.problems, [.duplicateApp("com.a.b")])
        XCTAssertEqual(QuitProtectionSettings(quit: .hold, appsRule: .onlyListed).problems, [.nothingListed])
        XCTAssertEqual(QuitProtectionSettings(quit: .hold).problems, [])
    }

    func testAppsAreComparedWithoutCase() {
        let all = QuitProtectionSettings(apps: ["com.Example.App"])
        XCTAssertFalse(all.applies(to: "com.example.app"))
        XCTAssertTrue(all.applies(to: "com.other"))
        let only = QuitProtectionSettings(appsRule: .onlyListed, apps: ["com.Example.App"])
        XCTAssertTrue(only.applies(to: "com.example.app"))
        XCTAssertFalse(only.applies(to: "com.other"))
    }

    // MARK: - Which key counts

    func testTheKeyThatTypesTheLetterCounts() {
        // Dvorak: q is at the ANSI place of X (7), w at that of comma (43); the ANSI Q types an apostrophe.
        let dvorak = ProtectedKeys { [7: "q", 43: "w", 12: "'", 13: ","][$0] }
        XCTAssertEqual(dvorak.quit, 7)
        XCTAssertEqual(dvorak.close, 43)
        XCTAssertNil(dvorak.shortcut(of: 12))
        // French: a and q swapped.
        let french = ProtectedKeys { [0: "q", 12: "a", 6: "w", 13: "z"][$0] }
        XCTAssertEqual(french.quit, 0)
        XCTAssertEqual(french.close, 6)
    }

    func testWithoutALatinLetterTheAnsiPlaceCountsAndShowsItsKey() {
        let russian = ProtectedKeys { [12: "й", 13: "ц"][$0] }
        XCTAssertEqual(russian.quit, 12)
        XCTAssertEqual(russian.close, 13)
        XCTAssertEqual(russian.quitLetter, "Й")
        let nothing = ProtectedKeys { _ in nil }
        XCTAssertEqual(nothing, .ansi)
    }

    func testALayoutWhoseAnsiPlaceTypesAnotherLetterHasNoSuchKey() {
        let odd = ProtectedKeys { [12: "x", 13: "w"][$0] }
        XCTAssertNil(odd.quit)
        XCTAssertEqual(odd.close, 13)
    }

    func testExactlyCommand() {
        for flags: KeyFlags in [.command, [.command, .capsLock], [.command, .function, .numericPad]] {
            XCTAssertTrue(QuitProtection.isExactlyCommand(flags))
        }
        for flags: KeyFlags in [[], [.command, .shift], [.command, .option], [.command, .control]] {
            XCTAssertFalse(QuitProtection.isExactlyCommand(flags))
            var guarded = machine()
            XCTAssertFalse(guarded.keepsBack(.down(q, at: 0, flags: flags), app: app))
        }
    }

    // MARK: - Hold

    func testHoldSendsOnceAtTheDeadlineAndSwallowsTheRest() {
        var guarded = machine()
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 10, flags: cmd), app: app))
        XCTAssertEqual(guarded.hint, QuitHint(shortcut: .quit, mode: .hold, letter: "Q"))
        XCTAssertEqual(guarded.deadline, 10.6)
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 10.2, flags: cmd, isRepeat: true), app: app))
        XCTAssertEqual(guarded.timeUp(now: 10.5, app: app, flags: nil), [])
        let sent = guarded.timeUp(now: 10.6, app: app, flags: cmd)
        XCTAssertEqual(sent.map(\.code), [q, q])
        XCTAssertEqual(sent.map(\.isDown), [true, false])
        XCTAssertEqual(sent[0].flags, cmd)
        XCTAssertNil(guarded.deadline)
        XCTAssertEqual(guarded.timeUp(now: 20, app: app, flags: cmd), [])
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 11, flags: cmd, isRepeat: true), app: app))
        // Holding on does not close the next window: another app in front, the repeats stay kept back.
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 11.1, flags: cmd, isRepeat: true), app: "com.other"))
        XCTAssertTrue(guarded.keepsBack(.up(q, at: 12), app: app))
    }

    func testEveryEarlyWayOutSendsNothing() {
        let endings: [(String, (inout QuitProtection) -> Void)] = [
            ("up", { _ = $0.keepsBack(.up(self.q, at: 0.2), app: self.app) }),
            ("command up", { $0.sawModifiers([]) }),
            ("shift added", { $0.sawModifiers([.command, .shift]) }),
            ("another key", { $0.sawPress(self.tab) }),
            ("another app", { $0.appChanged(to: "com.other") }),
            ("unknown app", { $0.appChanged(to: nil) }),
            ("end", { $0.end() })
        ]
        for (name, ending) in endings {
            var guarded = machine()
            XCTAssertTrue(guarded.keepsBack(.down(q, at: 0, flags: cmd), app: app))
            ending(&guarded)
            XCTAssertNil(guarded.hint, name)
            XCTAssertEqual(guarded.timeUp(now: 5, app: app, flags: nil), [], name)
        }
    }

    func testAtTheDeadlineAnotherAppOrNoCommandSendsNothing() {
        var other = machine()
        _ = other.keepsBack(.down(q, at: 0, flags: cmd), app: app)
        XCTAssertEqual(other.timeUp(now: 1, app: "com.other", flags: cmd), [])
        var released = machine()
        _ = released.keepsBack(.down(q, at: 0, flags: cmd), app: app)
        XCTAssertEqual(released.timeUp(now: 1, app: app, flags: []), [])
    }

    // MARK: - Press twice

    func testTheSecondPressGoesOnWithoutItsRepeats() {
        var guarded = machine()
        XCTAssertTrue(guarded.keepsBack(.down(w, at: 0, flags: cmd), app: app))
        XCTAssertEqual(guarded.hint?.mode, .pressTwice)
        XCTAssertTrue(guarded.keepsBack(.down(w, at: 0.1, flags: cmd, isRepeat: true), app: app))
        XCTAssertTrue(guarded.keepsBack(.up(w, at: 0.2), app: app))
        guarded.sawModifiers([])
        XCTAssertNotNil(guarded.hint, "⌘ may be let go between the two")
        XCTAssertFalse(guarded.keepsBack(.down(w, at: 0.9, flags: cmd), app: app))
        XCTAssertNil(guarded.hint)
        XCTAssertTrue(guarded.keepsBack(.down(w, at: 1, flags: cmd, isRepeat: true), app: app))
        XCTAssertFalse(guarded.keepsBack(.up(w, at: 1.1), app: app))
        XCTAssertTrue(guarded.keepsBack(.down(w, at: 1.2, flags: cmd), app: app), "the third is a first one again")
    }

    func testWhatEndsAPair() {
        let endings: [(String, TimeInterval, (inout QuitProtection) -> Void)] = [
            ("too late", 1.0, { _ in }),
            ("another key", 0.5, { $0.sawPress(self.tab) }),
            ("another app", 0.5, { $0.appChanged(to: "com.other"); $0.appChanged(to: self.app) }),
            ("end", 0.5, { $0.end() }),
            ("time up", 0.5, { _ = $0.timeUp(now: 1, app: self.app, flags: nil) })
        ]
        for (name, at, ending) in endings {
            var guarded = machine()
            XCTAssertTrue(guarded.keepsBack(.down(w, at: 0, flags: cmd), app: app))
            _ = guarded.keepsBack(.up(w, at: 0.1), app: app)
            ending(&guarded)
            XCTAssertTrue(guarded.keepsBack(.down(w, at: at, flags: cmd), app: app), name)
        }
    }

    func testQuitThenCloseIsNoPair() {
        var guarded = machine(.pressTwice, .pressTwice)
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 0, flags: cmd), app: app))
        _ = guarded.keepsBack(.up(q, at: 0.1), app: app)
        XCTAssertTrue(guarded.keepsBack(.down(w, at: 0.2, flags: cmd), app: app))
        XCTAssertTrue(guarded.keepsBack(.up(w, at: 0.3), app: app))
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 0.4, flags: cmd), app: app))
    }

    // MARK: - Ups

    func testADownThatWentOnNeverHasItsUpKeptBack() {
        var guarded = machine()
        XCTAssertFalse(guarded.keepsBack(.down(q, at: 0), app: app))
        // ⌘ is added and another keyboard presses Q as well.
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 0.1, flags: cmd), app: app))
        XCTAssertFalse(guarded.keepsBack(.up(q, at: 0.2), app: app))
    }

    func testARepeatThatBecameTheShortcutIsKeptBack() {
        var guarded = machine()
        XCTAssertFalse(guarded.keepsBack(.down(q, at: 0), app: app))
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 0.5, flags: cmd, isRepeat: true), app: app))
        XCTAssertFalse(guarded.keepsBack(.up(q, at: 0.6), app: app))
    }

    func testAfterAnEndUpsGoOnAndTheRepeatsOfATakenKeyStayKept() {
        var guarded = machine()
        _ = guarded.keepsBack(.down(q, at: 0, flags: cmd), app: app)
        guarded.end()
        guarded.end()
        XCTAssertTrue(guarded.keepsBack(.down(q, at: 0.5, flags: cmd, isRepeat: true), app: nil), "a held ⌘Q does not repeat into an app")
        XCTAssertFalse(guarded.keepsBack(.up(q, at: 1), app: nil))
        XCTAssertFalse(guarded.keepsBack(.down(q, at: 2, isRepeat: true), app: app))
    }

    func testOffExcludedAndUnknownKeepNothing() {
        for var guarded in [machine(.off, .off), machine(apps: [app]), machine(apps: ["com.other"], rule: .onlyListed)] {
            for code in [q, w] {
                XCTAssertFalse(guarded.keepsBack(.down(code, at: 0, flags: cmd), app: app))
                XCTAssertFalse(guarded.keepsBack(.down(code, at: 0.1, flags: cmd, isRepeat: true), app: app))
                XCTAssertFalse(guarded.keepsBack(.up(code, at: 0.2), app: app))
            }
        }
        var unknown = machine()
        XCTAssertFalse(unknown.keepsBack(.down(q, at: 0, flags: cmd), app: nil))
    }

    func testTheHintsWords() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(QuitHint(shortcut: .quit, mode: .hold, letter: "Q").text, "Hold ⌘Q to quit")
            XCTAssertEqual(QuitHint(shortcut: .close, mode: .hold, letter: "W").text, "Hold ⌘W to close")
            XCTAssertEqual(QuitHint(shortcut: .quit, mode: .pressTwice, letter: "Q").text, "Press ⌘Q again to quit")
            XCTAssertEqual(QuitHint(shortcut: .close, mode: .pressTwice, letter: "W").text, "Press ⌘W again to close")
        }
    }

    // MARK: - Typed late by the key engine

    func testAShortcutOlderThanWhatEndedItIsKeptBackAndWaitsForNothing() {
        for (what, ending) in [("another key", { (m: inout QuitProtection) in m.sawPress(48, at: 1.2) }),
                               ("⌘ let go", { (m: inout QuitProtection) in m.sawModifiers([], at: 1.2) })] {
            var late = machine()
            ending(&late)
            XCTAssertTrue(late.keepsBack(.down(q, at: 1.1, flags: cmd), app: app), what)
            XCTAssertNil(late.deadline, what)
            XCTAssertNil(late.hint, what)
            XCTAssertTrue(late.keepsBack(.up(q, at: 1.3, flags: []), app: app), "\(what): its up")
            XCTAssertTrue(late.keepsBack(.down(q, at: 1.4, flags: cmd), app: app), what)
            XCTAssertEqual(late.deadline, 2.0, "\(what): the next press is a new one")
        }
    }

    func testPressTwiceDoesNotMindCommandLetGoButAnotherKey() {
        var machine = machine()
        machine.sawModifiers([], at: 1.2)
        XCTAssertTrue(machine.keepsBack(.down(w, at: 1.1, flags: cmd), app: app))
        XCTAssertNotNil(machine.hint)
        machine.end()
        machine.sawPress(tab, at: 1.6)
        XCTAssertTrue(machine.keepsBack(.down(w, at: 1.5, flags: cmd), app: app))
        XCTAssertNil(machine.hint)
    }
}
