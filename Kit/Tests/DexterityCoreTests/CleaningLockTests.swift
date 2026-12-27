import XCTest
@testable import DexterityCore

/// The cleaning lock's decisions (ADR-0060 point 3): made-up key codes and times. 0 and 7 are letters; 54 and 55 the right and
/// left ⌘, 56 Shift, 57 Caps Lock.
final class CleaningLockTests: XCTestCase {
    private let left: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]
    private let right: KeyFlags = [.command, KeyFlags(rawValue: 0x10)]
    private let both: KeyFlags = [.command, KeyFlags(rawValue: 0x18)]
    private let shift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]

    private var lock = CleaningLock()

    private func start(at now: TimeInterval = 0, pointer: Bool = false) {
        lock.start(now: now, duration: 120, locksPointer: pointer)
    }

    private func down(_ code: UInt16, at time: TimeInterval, repeated: Bool = false, flags: KeyFlags = []) -> CleaningVerdict {
        lock.key(.down(code, at: time, flags: flags, isRepeat: repeated), now: time).verdict
    }

    private func up(_ code: UInt16, at time: TimeInterval, flags: KeyFlags = []) -> CleaningVerdict {
        lock.key(.up(code, at: time, flags: flags), now: time).verdict
    }

    private func modifier(_ code: UInt16, _ flags: KeyFlags, at time: TimeInterval) -> CleaningVerdict {
        lock.key(KeyEvent(code: code, kind: .flagsChanged, flags: flags, time: time), now: time).verdict
    }

    func testOffNothingIsSwallowed() {
        XCTAssertEqual(down(0, at: 1), .pass())
        XCTAssertEqual(up(0, at: 2), .pass())
        XCTAssertEqual(modifier(55, left, at: 3), .pass())
        XCTAssertFalse(lock.pointer(.down(0), now: 4).swallow)
        XCTAssertNil(lock.timeUp(now: 1000))
    }

    func testLockedKeysRepeatsAndModifiersAreSwallowed() {
        start()
        XCTAssertEqual(down(0, at: 1), .swallow)
        XCTAssertEqual(down(0, at: 1.5, repeated: true), .swallow)
        XCTAssertEqual(up(0, at: 2), .swallow)
        XCTAssertEqual(modifier(56, shift, at: 3), .swallow)
        XCTAssertEqual(modifier(56, [], at: 4), .swallow)
        XCTAssertEqual(modifier(57, .capsLock, at: 5), .swallow)
        XCTAssertEqual(modifier(57, [], at: 6), .swallow, "Caps Lock going out is not a release")
    }

    func testAKeyDownBeforeTheLockComesUp() {
        XCTAssertEqual(modifier(55, left, at: 0), .pass())
        XCTAssertEqual(down(7, at: 0, flags: left), .pass())
        start(at: 1)
        XCTAssertEqual(down(7, at: 2, repeated: true, flags: left), .swallow)
        XCTAssertEqual(up(7, at: 3, flags: left), .pass())
        XCTAssertEqual(modifier(55, [], at: 4), .pass())
    }

    /// The app never saw the modifiers pressed during the lock: they do not show on a release that goes on.
    func testAReleaseThatGoesOnDoesNotCarrySwallowedModifiers() {
        XCTAssertEqual(down(7, at: 0), .pass())
        start(at: 1)
        XCTAssertEqual(modifier(56, shift, at: 2), .swallow)
        XCTAssertEqual(up(7, at: 3, flags: shift), .pass(clearing: [56]))
        XCTAssertEqual(up(8, at: 4), .pass(), "a modifier that does not show is not cleared")
    }

    func testASwallowedPressKeepsItsReleaseAfterTheLockIsOver() {
        for reason in CleaningEnd.allCases where !reason.mayBeBlind {
            lock = CleaningLock()
            start()
            XCTAssertEqual(down(0, at: 1), .swallow)
            XCTAssertEqual(modifier(55, left, at: 1), .swallow)
            lock.end(reason)
            XCTAssertTrue(lock.owesKeyUps)
            XCTAssertEqual(down(0, at: 2, repeated: true), .swallow, "\(reason): a repeat belongs to its press")
            XCTAssertEqual(down(7, at: 2), .pass(), "\(reason): a new press goes on")
            XCTAssertEqual(up(0, at: 3), .swallow, "\(reason)")
            XCTAssertEqual(modifier(55, [], at: 3), .swallow, "\(reason)")
            XCTAssertFalse(lock.owesKeyUps)
            XCTAssertEqual(down(0, at: 4), .pass())
            XCTAssertEqual(up(0, at: 5), .pass())
        }
    }

    func testAfterABlindEndNoReleaseIsKeptBack() {
        for reason in CleaningEnd.allCases where reason.mayBeBlind {
            lock = CleaningLock()
            start(pointer: true)
            XCTAssertEqual(down(0, at: 1), .swallow)
            XCTAssertTrue(lock.pointer(.down(0), now: 1).swallow)
            lock.end(reason)
            XCTAssertFalse(lock.owesKeyUps, "\(reason)")
            XCTAssertEqual(up(0, at: 2), .pass(), "\(reason)")
            XCTAssertFalse(lock.pointer(.up(0), now: 2).swallow, "\(reason)")
        }
    }

    func testABlindEndAfterAnotherEndForgetsTheReleases() {
        start()
        XCTAssertEqual(down(0, at: 1), .swallow)
        lock.end(.time)
        XCTAssertFalse(lock.end(.secureInput), "it was over already")
        XCTAssertEqual(up(0, at: 2), .pass())
    }

    func testPastTheDeadlineNothingNewIsSwallowed() {
        start(at: 10, pointer: true)
        XCTAssertEqual(lock.nextDeadline, 130)
        XCTAssertEqual(lock.timeLeft(now: 70), 60)
        XCTAssertEqual(down(0, at: 129.9), .swallow)
        let late = lock.key(.down(7, at: 130), now: 130)
        XCTAssertEqual(late.ended, .time)
        XCTAssertEqual(late.verdict, .pass())
        XCTAssertFalse(lock.isLocked)
        XCTAssertFalse(lock.pointer(.scrolled, now: 131).swallow)
        start(at: 200, pointer: true)
        XCTAssertFalse(lock.pointer(.down(1), now: 320).swallow, "the pointer's tap looks at the time too")
        XCTAssertFalse(lock.isLocked)
    }

    func testBothCommandKeysForThreeSecondsEndIt() {
        start()
        XCTAssertEqual(modifier(55, left, at: 1), .swallow)
        XCTAssertEqual(lock.commandProgress(now: 2), 0)
        XCTAssertEqual(modifier(54, both, at: 2), .swallow)
        XCTAssertEqual(lock.nextDeadline, 5)
        XCTAssertEqual(lock.commandProgress(now: 3.5), 0.5)
        XCTAssertNil(lock.timeUp(now: 4.9))
        XCTAssertEqual(lock.timeUp(now: 5), .commandKeys)
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(modifier(54, left, at: 6), .swallow)
        XCTAssertEqual(modifier(55, [], at: 6), .swallow)
    }

    func testOneCommandKeyIsNotEnough() {
        start()
        _ = modifier(55, left, at: 1)
        XCTAssertNil(lock.timeUp(now: 30))
        _ = modifier(55, [], at: 31)
        _ = modifier(54, right, at: 31)
        XCTAssertNil(lock.timeUp(now: 60))
    }

    func testAnyOtherKeyOrModifierStartsTheThreeSecondsOver() {
        start()
        _ = modifier(55, left, at: 0)
        _ = modifier(54, both, at: 0)
        _ = down(0, at: 2, flags: both)
        XCTAssertEqual(lock.commandProgress(now: 2), 0, "a key is held")
        XCTAssertNil(lock.timeUp(now: 6))
        _ = up(0, at: 6, flags: both)
        XCTAssertEqual(lock.commandProgress(now: 7.5), 0.5, "from its release")
        _ = modifier(56, both.union(shift), at: 8)
        XCTAssertEqual(lock.commandProgress(now: 8), 0)
        XCTAssertNil(lock.timeUp(now: 20))
        _ = modifier(56, both, at: 20)
        XCTAssertNil(lock.timeUp(now: 22.9))
        // A tapped key starts over too.
        _ = down(0, at: 22, flags: both)
        _ = up(0, at: 22.5, flags: both)
        XCTAssertNil(lock.timeUp(now: 25.4))
        XCTAssertEqual(lock.timeUp(now: 25.5), .commandKeys)
    }

    func testAKeyHeldSinceBeforeTheLockStartsTheThreeSecondsOverWithEveryRepeat() {
        start()
        _ = modifier(55, left, at: 0)
        _ = modifier(54, both, at: 0)
        _ = down(7, at: 2.9, repeated: true, flags: both)
        XCTAssertNil(lock.timeUp(now: 3))
    }

    func testThePointerIsSwallowedOnlyWhenItIsLockedToo() {
        start()
        XCTAssertFalse(lock.pointer(.down(0), now: 1).swallow)
        XCTAssertFalse(lock.pointer(.scrolled, now: 1).swallow)
        XCTAssertFalse(lock.pointer(.up(0), now: 1).swallow)
        lock.end(.button)
        start(pointer: true)
        XCTAssertTrue(lock.pointer(.down(0), now: 1).swallow)
        XCTAssertTrue(lock.pointer(.dragged(0), now: 1).swallow)
        XCTAssertTrue(lock.pointer(.scrolled, now: 1).swallow)
        XCTAssertTrue(lock.pointer(.up(0), now: 2).swallow)
        XCTAssertFalse(lock.pointer(.up(1), now: 2).swallow, "down before the lock")
    }

    // MARK: - Settings and the action

    func testTheSettingsAreReadLenientlyAndTheDefaultsLeaveNoOption() throws {
        var module = ModuleSettings()
        XCTAssertEqual(CleaningLockSettings(settings: module), CleaningLockSettings())
        XCTAssertEqual(CleaningLockSettings().minutes, 2)
        XCTAssertFalse(CleaningLockSettings().locksPointer)
        CleaningLockSettings().write(into: &module)
        XCTAssertNil(module.options[CleaningLockSettings.optionKey])
        let chosen = CleaningLockSettings(minutes: 5, locksPointer: true, screen: .sign)
        chosen.write(into: &module)
        XCTAssertEqual(CleaningLockSettings(settings: module), chosen)
        for (json, expected) in [(#"{"minutes":100}"#, CleaningLockSettings(minutes: 10)),
                                 (#"{"minutes":0}"#, CleaningLockSettings(minutes: 0.5)),
                                 (#"{"minutes":"x","locksPointer":3,"screen":"blue","later":1}"#, CleaningLockSettings()),
                                 ("nonsense", CleaningLockSettings())] {
            module.options[CleaningLockSettings.optionKey] = json
            XCTAssertEqual(CleaningLockSettings(settings: module), expected, json)
        }
        XCTAssertEqual(CleaningLockSettings(minutes: .nan).minutes, 2)
    }

    func testTheActionIsWrittenApprovedAndNeverRunFromOutside() throws {
        let data = try JSONEncoder().encode(Action.lockForCleaning)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"lockForCleaning":{}}"#)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: data), .lockForCleaning)
        XCTAssertTrue(Action.lockForCleaning.needsApproval)
        XCTAssertFalse(Action.lockForCleaning.executesCode)
        XCTAssertFalse(Action.lockForCleaning.isContinuous)
        XCTAssertEqual(Action.lockForCleaning.kind, .lockForCleaning)
        XCTAssertEqual(ActionKind.lockForCleaning.makeDefault(), .lockForCleaning)
        XCTAssertTrue(ActionCatalog.kinds.contains(.lockForCleaning))

        let rule = Rule(name: "Clean", trigger: .trackpadTap(fingers: 5), actions: [.lockForCleaning], allowExternalRun: true)
        XCTAssertTrue(rule.needsApproval)
        let other = Rule(name: "Clean", trigger: .trackpadTap(fingers: 5), actions: [.middleClick], allowExternalRun: true)
        XCTAssertNotEqual(rule.fingerprint, other.fingerprint)
        XCTAssertTrue(Transport.ui.mayRun(rule))
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertFalse(transport.mayRun(rule), transport.rawValue)
            XCTAssertEqual(transport.decision(for: .runActions(actions: [.lockForCleaning])), .deny)
            for command in [Command.getCleaningLock, .saveCleaningLock(settings: CleaningLockSettings()),
                            .startCleaningLock, .endCleaningLock] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport.rawValue) \(command.summary)")
            }
        }
        for command in [Command.getCleaningLock, .startCleaningLock, .endCleaningLock] {
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
        }
    }

    /// Privacy (ADR-0060 point 7): the lock's files write nothing about keys to any log.
    func testTheLocksFilesDoNotLog() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var paths = ["Kit/Sources/DexterityCore/Keyboard/CleaningLock.swift", "Kit/Sources/DexterityEngine/Input/CleaningLock.swift",
                     "Kit/Sources/DexterityEngine/Input/CleaningPointerTap.swift"]
        paths += try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("App/Sources/Cleaning").path)
            .map { "App/Sources/Cleaning/\($0)" }
        for path in paths {
            var text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            // The one line that says the pointer tap could not be made: a fixed text, nothing of an event.
            text = text.replacingOccurrences(of: #"dexLog("Dexterity: could not create the pointer tap of the cleaning lock")"#, with: "")
            for word in ["dexLog", "print(", "NSLog", "os_log", "Logger("] {
                XCTAssertFalse(text.contains(word), "\(path) has \(word)")
            }
        }
    }

    // MARK: - Found in the review

    func testAButtonHeldOverTheEndIsNotRememberedForTheNextLock() {
        for reason in CleaningEnd.allCases {
            var lock = CleaningLock()
            lock.start(now: 0, duration: 60, locksPointer: true)
            XCTAssertTrue(lock.pointer(.down(0), now: 1).swallow)
            lock.end(reason)
            // Its release came when no tap was there; the button is pressed again before the next lock, unseen.
            lock.start(now: 10, duration: 60, locksPointer: true)
            XCTAssertFalse(lock.pointer(.up(0), now: 11).swallow, "\(reason): the app has this press and needs its release")
        }
    }

    func testAnArrowsOwnFnDoesNotStopTheThreeSeconds() {
        let both: KeyFlags = [.command, KeyFlags(rawValue: 0x18)]
        var lock = CleaningLock()
        lock.start(now: 0, duration: 60, locksPointer: false)
        var arrow = KeyEvent(code: 123, kind: .down, flags: both.union(KeyFlags.keyOwnFlags(of: 123)), time: 1)
        XCTAssertTrue(arrow.flags.contains(.function))
        _ = lock.key(arrow, now: 1)
        XCTAssertNil(lock.timeUp(now: 5), "a key is down")
        arrow.kind = .up
        _ = lock.key(arrow, now: 6)
        XCTAssertNil(lock.timeUp(now: 8.9))
        XCTAssertEqual(lock.timeUp(now: 9), .commandKeys)
    }
}
