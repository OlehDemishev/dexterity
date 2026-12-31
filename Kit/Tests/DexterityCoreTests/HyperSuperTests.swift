import XCTest
@testable import DexterityCore

/// The Hyper and Super keys on the key engine (#105): settings, the recognizer, and what the arbiter does with the modifiers it
/// holds. Key timelines are written by hand with made-up times (ADR-0015); no real typing, no real key.
final class HyperSuperTests: XCTestCase {
    private typealias K = KeyTest
    private let hyper = K.hyperKey
    private let ctrl: UInt16 = 59, opt: UInt16 = 58, shift: UInt16 = 56, cmd: UInt16 = 55
    private let allFour: KeyFlags = [.control, .option, .shift, .command]

    private func tokens(_ events: [KeyEvent]) -> [String] { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" } }
    private func tokens(_ decision: KeyDecision) -> [String] {
        switch decision {
        case .pass: return ["pass"]
        case .swallow: return ["swallow"]
        case .replace(let events): return ["replace"] + tokens(events)
        case .passAfter(let events, _): return ["passAfter"] + tokens(events)
        }
    }

    private func arbiter(_ tap: HeldModifiersRecognizer.Tap = .key(KeyCombo(key: "escape", modifiers: []))) -> KeyArbiter {
        KeyArbiter(recognizers: [K.hyper(tap: tap)])
    }

    // MARK: - Hyper held with another key

    func testHeldWithAnotherKeyTheKeyActsAsAllFourModifiersAndTheKeyCarriesThem() {
        var a = arbiter()
        var world = KeyWorld()
        func step(_ event: KeyEvent) -> KeyDecision {
            let d = a.handle(event)
            world.apply(d, to: event)
            return d
        }
        XCTAssertEqual(step(.down(hyper, at: 1.00)), .swallow, "the key waits for what comes next")
        let d = step(.down(4, at: 1.05))
        XCTAssertEqual(tokens(d), ["passAfter", "59d", "58d", "56d", "55d"], "the modifiers go down, then the key goes on as it is")
        guard case .passAfter(_, let flags) = d else { return XCTFail() }
        XCTAssertTrue(flags.contains(allFour), "the key reaches the app with all four, though the system knows none of them")
        XCTAssertEqual(a.heldModifierFlags.intersection(allFour), allFour)
        XCTAssertEqual(tokens(step(.down(4, at: 1.10, isRepeat: true))), ["passAfter"], "a repeat of the key carries them too")
        XCTAssertEqual(tokens(step(.up(4, at: 1.15))), ["passAfter"], "and its up")
        XCTAssertEqual(step(.down(hyper, at: 1.16, isRepeat: true)), .swallow, "repeats of Hyper's key are stopped")
        XCTAssertEqual(tokens(step(.up(hyper, at: 1.20))), ["replace", "55u", "56u", "58u", "59u"], "the modifiers go up, in reverse")
        XCTAssertTrue(a.isIdle)
        XCTAssertEqual(world.down, [])
        XCTAssertEqual(world.kindViolations, [])
        // The key that went on carried all four flags in the world.
        XCTAssertTrue(world.log.first { $0.code == 4 && $0.kind == .down }!.flags.contains(allFour))
    }

    /// Shrunk from `KeyModelTests` seed 14712953060732556961, round 44224 (#223). The user lets Shift go while Hyper's next press
    /// still waits; Hyper's up still shows Shift. The release goes out first, so the tap's Escape is typed without it.
    func testATapAfterTheUsersShiftReleaseIsTypedWithoutShift() {
        var a = arbiter()
        let physicalShift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        _ = a.handle(.down(hyper, at: 1.00))
        _ = a.handle(.down(4, at: 1.02))
        _ = a.handle(KeyEvent(code: shift, kind: .flagsChanged, flags: physicalShift, time: 1.04))
        _ = a.handle(.down(hyper, at: 1.06, flags: physicalShift))
        _ = a.handle(KeyEvent(code: shift, kind: .flagsChanged, flags: [], time: 1.08))
        let decision = a.handle(.up(hyper, at: 1.10, flags: physicalShift))
        guard case .replace(let events) = decision else { return XCTFail("\(decision)") }
        let release = events.lastIndex { $0.code == shift && $0.isDown == false }
        let escape = events.firstIndex { $0.code == 53 && $0.isDown == true }
        XCTAssertNotNil(release)
        XCTAssertNotNil(escape, "\(tokens(events))")
        if let release, let escape {
            XCTAssertLessThan(release, escape)
            XCTAssertFalse(events[escape].flags.contains(.shift))
        }
    }

    /// Shrunk from `KeyModelTests` seed 14568892244071287940, round 361. The user's Shift is down when Hyper takes over, the
    /// user lets it go, and Hyper's own up never arrives: Hyper still wants Shift and nothing can know better. The next press of
    /// Hyper's key heals it (ADR-0050 point 7). With the up, nothing is left.
    func testAHoldWhoseUpNeverCameKeepsItsShiftUntilTheKeyIsPressedAgain() {
        for upArrives in [true, false] {
            var a = arbiter(.nothing)
            let physicalShift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
            _ = a.handle(KeyEvent(code: shift, kind: .flagsChanged, flags: physicalShift, time: 1.0))
            _ = a.handle(.down(hyper, at: 1.1, flags: physicalShift))
            _ = a.handle(.down(4, at: 1.2, flags: physicalShift))
            _ = a.handle(.up(4, at: 1.3, flags: physicalShift))
            _ = a.handle(KeyEvent(code: shift, kind: .flagsChanged, flags: [], time: 1.4))
            if upArrives { _ = a.handle(.up(hyper, at: 1.5)) }
            let after = a.handle(.down(18, at: 2.0))
            if upArrives {
                XCTAssertEqual(after, .pass)
                continue
            }
            guard case .passAfter(_, let flags) = after else { return XCTFail("\(after)") }
            XCTAssertTrue(flags.contains(.shift))
            _ = a.handle(.up(18, at: 2.1))
            _ = a.handle(.down(hyper, at: 3.0))
            _ = a.handle(.up(hyper, at: 3.1))
            XCTAssertEqual(a.handle(.down(18, at: 4.0)), .pass, "healed")
            XCTAssertTrue(a.heldModifierFlags.isEmpty)
        }
    }

    func testModifierEventsShowTheFlagsAKeyboardWould() {
        var a = arbiter()
        _ = a.handle(.down(hyper, at: 1))
        guard case .passAfter(let downs, _) = a.handle(.down(4, at: 1.01)) else { return XCTFail() }
        XCTAssertEqual(downs.map(\.flags.rawValue.nonzeroBitCount), [2, 4, 6, 8].map { $0 }, "each one adds its two bits (general and its own)")
        XCTAssertEqual(downs.map(\.isDown), [true, true, true, true])
        guard case .replace(let ups) = a.handle(.up(hyper, at: 1.3)) else { return XCTFail() }
        XCTAssertEqual(ups.map(\.isDown), [false, false, false, false])
        XCTAssertEqual(ups.last?.flags.intersection(allFour), [], "after the last up none is left")
        XCTAssertEqual(ups.first?.flags.intersection(allFour), [.control, .option, .shift], "the first up leaves the others down")
    }

    func testAModifierThatIsAlreadyDownIsNotPressedAgain() {
        var a = arbiter()
        let physicalShift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        _ = a.handle(.down(hyper, at: 1, flags: physicalShift))
        guard case .passAfter(let downs, _) = a.handle(.down(4, at: 1.01, flags: physicalShift)) else { return XCTFail() }
        XCTAssertEqual(tokens(downs), ["59d", "58d", "55d"], "the user's own Shift stays theirs")
        guard case .replace(let ups) = a.handle(.up(hyper, at: 1.2, flags: physicalShift)) else { return XCTFail() }
        XCTAssertEqual(tokens(ups), ["55u", "58u", "59u"])
        XCTAssertTrue(ups.allSatisfy { $0.flags.contains(.shift) }, "and it is still down in every event")
    }

    func testKeysTypedBehindTheWaitingKeyKeepTheirOrderAndCarryTheModifiers() {
        var a = arbiter()
        var world = KeyWorld()
        for event in [KeyEvent.down(hyper, at: 1), .down(4, at: 1.02), .up(4, at: 1.04), .down(5, at: 1.05)] {
            world.apply(a.handle(event), to: event)
        }
        XCTAssertEqual(world.log.map(\.code).filter { $0 == 4 || $0 == 5 }, [4, 4, 5], "in the order they were typed")
        XCTAssertTrue(world.log.filter { $0.code == 4 || $0.code == 5 }.allSatisfy { $0.flags.contains(allFour) })
    }

    // MARK: - Hyper alone

    func testPressedAndLetGoAloneItGivesEscape() {
        var a = arbiter()
        XCTAssertEqual(a.handle(.down(hyper, at: 1)), .swallow)
        let d = a.handle(.up(hyper, at: 1.1))
        XCTAssertEqual(tokens(d), ["replace", "53d", "53u"])
        XCTAssertTrue(a.isIdle)
        XCTAssertEqual(a.heldCodes, [])
    }

    func testPressedAloneWhileTheUserHoldsShiftGivesShiftEscape() {
        var a = arbiter()
        let shiftDown: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        _ = a.handle(.down(hyper, at: 1, flags: shiftDown))
        guard case .replace(let events) = a.handle(.up(hyper, at: 1.1, flags: shiftDown)) else { return XCTFail() }
        XCTAssertEqual(tokens(events), ["53d", "53u"])
        XCTAssertTrue(events.allSatisfy { $0.flags.contains(.shift) })
    }

    func testTheTapCanBeNothing() {
        var a = arbiter(.nothing)
        XCTAssertEqual(a.handle(.down(hyper, at: 1)), .swallow)
        XCTAssertEqual(a.handle(.up(hyper, at: 1.1)), .swallow, "nothing is typed at all")
        XCTAssertTrue(a.isIdle)
    }

    func testTheTapCanBeTheKeyItself() {
        var a = arbiter(.itself)
        XCTAssertEqual(a.handle(.down(hyper, at: 1)), .swallow)
        XCTAssertEqual(tokens(a.handle(.up(hyper, at: 1.1))), ["replace", "80d", "80u"])
    }

    func testHeldAloneForTheWholeTimeTheModifiersGoDownAndAUpGivesNoEscape() {
        var a = arbiter()
        XCTAssertEqual(a.handle(.down(hyper, at: 1)), .swallow)
        XCTAssertEqual(a.deadline, 1.5, "it waits no longer than its own time")
        XCTAssertEqual(tokens(a.timeUp(now: 1.49)), [], "not yet")
        XCTAssertEqual(tokens(a.timeUp(now: 1.5)), ["59d", "58d", "56d", "55d"])
        XCTAssertEqual(a.heldCodes.count, 4)
        // A key typed later carries the modifiers.
        XCTAssertEqual(tokens(a.handle(.down(4, at: 2.0))), ["passAfter"])
        XCTAssertEqual(tokens(a.handle(.up(4, at: 2.1))), ["passAfter"])
        XCTAssertEqual(tokens(a.handle(.up(hyper, at: 2.5))), ["replace", "55u", "56u", "58u", "59u"])
        XCTAssertTrue(a.isIdle)
    }

    func testTheTimerNeverTypesTheKeyItself() {
        var a = arbiter()
        _ = a.handle(.down(hyper, at: 1))
        let posted = a.timeUp(now: 5)
        XCTAssertFalse(posted.contains { $0.code == hyper }, "F19 never reaches an app because the user held the key a while")
    }

    // MARK: - The other keys

    func testAKeyThatIsNotHyperIsNotAffected() {
        var a = arbiter()
        XCTAssertEqual(a.handle(.down(4, at: 1)), .pass)
        XCTAssertEqual(a.handle(.up(4, at: 1.1)), .pass)
        XCTAssertEqual(a.heldModifierFlags, [])
    }

    func testKeysThatMayNotWaitGoOnAsTyped() {
        var a = arbiter()
        XCTAssertEqual(a.handle(.down(hyper, at: 1), canWait: false), .pass, "paused, asleep, Dexterity in front: as typed")
        XCTAssertEqual(a.handle(.up(hyper, at: 1.1)), .pass)
        XCTAssertTrue(a.isIdle)
    }

    func testTheUpOfAKeyTypedBeforeHyperGoesOnAndAHyperUpAfterAnEndGoesOn() {
        var a = arbiter()
        _ = a.handle(.down(hyper, at: 1))
        _ = a.handle(.down(4, at: 1.01))
        let ended = a.endAll()
        XCTAssertEqual(tokens(ended), ["55u", "56u", "58u", "59u"])
        XCTAssertEqual(a.handle(.up(hyper, at: 1.3)), .pass, "no fate outlives an end: an orphan up is harmless")
        XCTAssertEqual(a.handle(.up(4, at: 1.4)), .pass)
    }

    // MARK: - Every way of ending leaves no modifier down

    func testEveryStateEndsWithNoModifierDown() {
        func run(_ name: String, _ events: [KeyEvent], end: (inout KeyArbiter) -> [KeyEvent]) {
            var a = arbiter()
            var world = KeyWorld()
            for event in events { world.apply(a.handle(event), to: event) }
            world.receive(end(&a))
            XCTAssertEqual(world.down.subtracting([4]), [], name)
            XCTAssertTrue(a.isIdle, name)
        }
        let waiting: [KeyEvent] = [.down(hyper, at: 1)]
        let active: [KeyEvent] = [.down(hyper, at: 1), .down(4, at: 1.01)]
        let activeAndWaiting: [KeyEvent] = active + [.up(4, at: 1.02)]
        for (name, events) in [("waiting", waiting), ("active", active), ("active with typing", activeAndWaiting)] {
            run("\(name): endAll", events) { $0.endAll() }
            run("\(name): endAll with real flags", events) { $0.endAll(flags: []) }
            run("\(name): a different armed set", events) { $0.configure([]) }
            run("\(name): the same set again", events) { $0.configure([K.hyper(tap: .nothing)]) }
        }
    }

    func testEndAllWhileOnlyWaitingTypesNothingAndPostsNoModifier() {
        var a = arbiter()
        _ = a.handle(.down(hyper, at: 1))
        XCTAssertEqual(a.endAll(), [], "nothing was put down yet, so nothing is let go; the key is forgotten, not typed")
        XCTAssertEqual(a.timeUp(now: 9), [])
    }

    // MARK: - Super

    func testSuperActsAsItsOwnCombinationOnly() {
        var a = KeyArbiter(recognizers: [K.superKey(tap: .nothing)])
        XCTAssertEqual(a.handle(.down(K.superKey, at: 1)), .swallow)
        guard case .passAfter(let downs, let flags) = a.handle(.down(4, at: 1.02)) else { return XCTFail() }
        XCTAssertEqual(tokens(downs), ["59d", "55d"], "Control and Command only")
        XCTAssertTrue(flags.contains([.control, .command]))
        XCTAssertFalse(flags.contains(.shift) || flags.contains(.option))
    }

    func testSuperTapTypesItsKeyWithItsModifiers() {
        var a = KeyArbiter(recognizers: [HeldModifiersRecognizer(code: K.superKey, modifiers: [.cmd], tap: .key(KeyCombo(key: "space", modifiers: [.opt])))])
        _ = a.handle(.down(K.superKey, at: 1))
        guard case .replace(let events) = a.handle(.up(K.superKey, at: 1.1)) else { return XCTFail() }
        XCTAssertEqual(tokens(events), ["58d", "49d", "49u", "58u"])
    }

    func testSuperAndHyperTogetherEachOwnItsKey() {
        var a = KeyArbiter(recognizers: [K.hyper(tap: .nothing), K.superKey(tap: .nothing)])
        _ = a.handle(.down(hyper, at: 1))
        _ = a.handle(.down(4, at: 1.02))  // Hyper held
        // Super's key pressed while Hyper is held: the key after it decides.
        XCTAssertEqual(tokens(a.handle(.down(K.superKey, at: 1.1))), ["swallow"])
        guard case .passAfter(let downs, _) = a.handle(.down(5, at: 1.12)) else { return XCTFail() }
        XCTAssertEqual(downs.count, 0, "every modifier of Super is down already (Hyper holds all four)")
        _ = a.endAll()
        XCTAssertEqual(a.heldCodes, [])
    }

    func testAnUnknownTapKeyTypesNothing() {
        var a = KeyArbiter(recognizers: [HeldModifiersRecognizer(code: K.superKey, modifiers: [.cmd], tap: .key(KeyCombo(key: "keycode:x", modifiers: [])))])
        _ = a.handle(.down(K.superKey, at: 1))
        XCTAssertEqual(a.handle(.up(K.superKey, at: 1.1)), .swallow)
    }

    // MARK: - The recognizer's id

    func testTheIdChangesWithEveryParameterAndNeverNamesAKey() {
        let base = HeldModifiersRecognizer(code: 80, modifiers: [.ctrl], tap: .nothing, holdTime: 0.5)
        let others = [HeldModifiersRecognizer(code: 79, modifiers: [.ctrl], tap: .nothing, holdTime: 0.5),
                      HeldModifiersRecognizer(code: 80, modifiers: [.ctrl, .opt], tap: .nothing, holdTime: 0.5),
                      HeldModifiersRecognizer(code: 80, modifiers: [.ctrl], tap: .itself, holdTime: 0.5),
                      HeldModifiersRecognizer(code: 80, modifiers: [.ctrl], tap: .key(KeyCombo(key: "escape", modifiers: [])), holdTime: 0.5),
                      HeldModifiersRecognizer(code: 80, modifiers: [.ctrl], tap: .key(KeyCombo(key: "escape", modifiers: [.cmd])), holdTime: 0.5),
                      HeldModifiersRecognizer(code: 80, modifiers: [.ctrl], tap: .nothing, holdTime: 0.4)]
        XCTAssertEqual(Set(others.map(\.id) + [base.id]).count, 7)
        XCTAssertNil(others[3].id.range(of: "escape"))
    }

    // MARK: - Settings

    func testNothingInTheFileMeansBothAreOffAndNothingIsWrittenForTheDefaults() {
        let settings = HyperSuperSettings(settings: ModuleSettings())
        XCTAssertFalse(settings.hyper.enabled)
        XCTAssertFalse(settings.super.enabled)
        XCTAssertEqual(settings.recognizers().count, 0)
        var file = ModuleSettings(options: ["keyRemaps": "[]"])
        settings.write(into: &file)
        XCTAssertEqual(file.options, ["keyRemaps": "[]"], "other options are untouched, none added")
    }

    func testSettingsRoundTripThroughTheFile() {
        var settings = HyperSuperSettings()
        settings.hyper = HyperSettings(enabled: true, key: .f13, tap: .nothing, holdTime: 0.3)
        settings.super = SuperSettings(enabled: true, key: .f17, modifiers: [.shift, .cmd], tap: KeyCombo(key: "space", modifiers: [.ctrl]),
                                       ordinaryApps: ["com.example.game", "COM.EXAMPLE.GAME", " ", "com.example.other"])
        XCTAssertEqual(settings.super.ordinaryApps, ["com.example.game", "com.example.other"])
        var file = ModuleSettings()
        settings.write(into: &file)
        XCTAssertEqual(HyperSuperSettings(settings: file), settings)
        // Switching both off and back to the defaults removes the options again.
        HyperSuperSettings().write(into: &file)
        XCTAssertEqual(file.options, [:])
    }

    func testReadingIsLenient() {
        let file = ModuleSettings(options: [
            "hyper": #"{"enabled":true,"key":"nonsense","tap":"dance","holdTime":99}"#,
            "super": "not json at all"
        ])
        let settings = HyperSuperSettings(settings: file)
        XCTAssertTrue(settings.hyper.enabled)
        XCTAssertEqual(settings.hyper.key, .capsLock, "an unknown key is the default")
        XCTAssertEqual(settings.hyper.tap, .escape)
        XCTAssertEqual(settings.hyper.holdTime, 1.0, "clamped")
        XCTAssertEqual(settings.super, SuperSettings(), "unreadable: the default, off")
        let sparse = HyperSuperSettings(settings: ModuleSettings(options: ["super": "{}"]))
        XCTAssertFalse(sparse.super.enabled)
        XCTAssertEqual(sparse.super.modifiers, SuperSettings.defaultModifiers)
        XCTAssertEqual(HyperSettings(holdTime: .nan).holdTime, HyperSettings.defaultHoldTime)
        // The key itself is no tap for Caps Lock (it would type F19).
        let caps = HyperSuperSettings(settings: ModuleSettings(options: ["hyper": #"{"key":"capsLock","tap":"itself"}"#]))
        XCTAssertEqual(caps.hyper.tap, .escape)
    }

    func testAnOptionThatCannotBeReadStaysInTheFileUntilTheNextSave() {
        var file = ModuleSettings(options: ["hyper": "garbage"])
        XCTAssertFalse(HyperSuperSettings(settings: file).hyper.enabled)
        XCTAssertEqual(file.options["hyper"], "garbage", "reading changes nothing")
        HyperSuperSettings(hyper: HyperSettings(enabled: true)).write(into: &file)
        XCTAssertNotEqual(file.options["hyper"], "garbage")
    }

    func testTheFormatKeepsTheSchemaVersion() {
        // No new format version: a file with no hyper or super options is exactly as it was (ADR-0004).
        XCTAssertEqual(ConfigSchema.currentVersion, 1)
    }

    func testCapsLockIsRemappedToF19OnlyWhileItIsUsed() {
        var settings = HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .capsLock))
        XCTAssertEqual(settings.remaps, [HIDKeyRemap(fromUsage: 0x39, toUsage: 0x6E)])
        settings.hyper.enabled = false
        XCTAssertEqual(settings.remaps, [])
        settings.hyper = HyperSettings(enabled: true, key: .f13)
        XCTAssertEqual(settings.remaps, [], "another key needs no remap")
        XCTAssertEqual(HyperKeyChoice.capsLock.eventCode, 80, "F19")
        for key in HyperKeyChoice.allCases where key != .capsLock { XCTAssertNil(key.remappedTo) }
    }

    func testEveryChoiceHasItsOwnKeyCodeAndNoneIsAModifierOrATypedKey() {
        let codes = HyperKeyChoice.allCases.map(\.eventCode)
        XCTAssertEqual(Set(codes).count, codes.count)
        for code in codes {
            XCTAssertNil(KeyFlags.deviceBit(forModifierCode: code), "a modifier key's state is known to the system")
            XCTAssertNil(KeyCodes.byCode[code], "a key a person types is never Hyper's")
        }
    }

    // MARK: - Problems are shown, never fixed silently (#67)

    func testAUserRemapOfTheSameKeyIsAProblemAndSwitchesItOff() {
        let settings = HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .capsLock))
        let remap = KeyRemap(fromUsage: 0x39, toUsage: 0x29)
        XCTAssertEqual(settings.problems(remaps: [remap]), [HyperSuperProblem(role: .hyper, reason: .keyRemapped)])
        XCTAssertFalse(settings.effective(remaps: [remap]).hyper.enabled)
        XCTAssertEqual(settings.effective(remaps: [remap]).remaps, [], "and nothing of it is applied")
        XCTAssertEqual(settings.problems(remaps: []), [])
        // F19 taken by a remap of the user's makes Caps Lock unusable too.
        XCTAssertEqual(settings.problems(remaps: [KeyRemap(fromUsage: 0x04, toUsage: 0x6E)]).count, 1)
        XCTAssertEqual(settings.problems(remaps: [KeyRemap(fromUsage: 0xE3, toUsage: 0xE2)]), [], "an unrelated remap is fine")
    }

    func testSuperProblems() {
        var settings = HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13), super: SuperSettings(enabled: true, key: .f13))
        XCTAssertEqual(settings.problems(remaps: []), [HyperSuperProblem(role: .super, reason: .sameKey)])
        settings.super.key = .f16
        settings.super.modifiers = []
        XCTAssertEqual(settings.problems(remaps: []), [HyperSuperProblem(role: .super, reason: .noModifiers)])
        settings.super.modifiers = [.cmd]
        settings.super.tap = KeyCombo(key: "keycode:zzz", modifiers: [])
        XCTAssertEqual(settings.problems(remaps: []), [HyperSuperProblem(role: .super, reason: .unknownTapKey)])
        XCTAssertFalse(settings.effective(remaps: []).super.enabled)
        XCTAssertTrue(settings.effective(remaps: []).hyper.enabled, "one problem does not take the other away")
        // Off means no problem.
        settings.super.enabled = false
        XCTAssertEqual(settings.problems(remaps: []), [])
        for reason in [HyperSuperProblem.Reason.keyRemapped, .sameKey, .noModifiers, .unknownTapKey] {
            XCTAssertFalse(HyperSuperProblem(role: .super, reason: reason).message.isEmpty)
        }
    }

    func testSuperStaysOrdinaryInTheListedAppsOnly() {
        let settings = SuperSettings(enabled: true, ordinaryApps: ["com.example.game"])
        XCTAssertTrue(settings.staysOrdinary(in: "com.example.game"))
        XCTAssertTrue(settings.staysOrdinary(in: "COM.example.GAME"))
        XCTAssertFalse(settings.staysOrdinary(in: "com.example.other"))
        XCTAssertFalse(settings.staysOrdinary(in: nil))
    }

    func testRecognizersAreHyperThenSuperAndOnlyTheOnesThatAreOn() {
        var settings = HyperSuperSettings(hyper: HyperSettings(enabled: true), super: SuperSettings(enabled: true))
        XCTAssertEqual(settings.recognizers().count, 2)
        XCTAssertTrue(settings.recognizers()[0].id.hasPrefix("held-modifiers-80-15-"), "Hyper first, all four modifiers")
        settings.hyper.enabled = false
        XCTAssertEqual(settings.recognizers().count, 1)
    }

    // MARK: - Nothing is logged

    func testTheKeyFilesOfThisIssueNeverLogOrPrint() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: kit.appendingPathComponent("Sources/DexterityCore/Keyboard/HyperSuper.swift"), encoding: .utf8)
        for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
            XCTAssertNil(source.range(of: word), "HyperSuper.swift must not use \(word): keys are never logged")
        }
    }
}
