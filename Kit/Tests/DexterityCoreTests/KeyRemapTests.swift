import XCTest
@testable import DexterityCore

/// #103: simple remaps made in the Rules window, per keyboard.
final class KeyRemapTests: XCTestCase {
    private func settings(_ key: String, _ json: String) -> ModuleSettings { ModuleSettings(options: [key: json]) }

    // MARK: - Reading (old files keep working)

    func testTheOlderOptionReadsAsRemapsForEveryKeyboard() {
        let list = KeyRemapList(settings: settings("hidRemaps", #"[{"fromUsage":57,"toUsage":41}]"#))
        XCTAssertEqual(list.remaps.count, 1)
        XCTAssertEqual(list.remaps[0].fromUsage, 0x39)
        XCTAssertEqual(list.remaps[0].toUsage, 0x29)
        XCTAssertEqual(list.remaps[0].keyboards, .all)
        XCTAssertTrue(list.remaps[0].enabled)
        XCTAssertEqual(list.active.map(\.remap), [HIDKeyRemap(fromUsage: 0x39, toUsage: 0x29)])
    }

    func testAnOlderEntryGetsTheSameIDEveryTime() {
        let json = #"[{"fromUsage":57,"toUsage":41},{"fromUsage":41,"toUsage":57}]"#
        let a = KeyRemapList(settings: settings("hidRemaps", json))
        let b = KeyRemapList(settings: settings("hidRemaps", json))
        XCTAssertEqual(a, b)
        XCTAssertEqual(Set(a.remaps.map(\.id)).count, 2)
    }

    func testTheNewOptionWinsOverTheOlderOne() {
        var s = settings("hidRemaps", #"[{"fromUsage":57,"toUsage":41}]"#)
        s.options["keyRemaps"] = "[]"
        XCTAssertEqual(KeyRemapList(settings: s).remaps, [])
    }

    func testNothingOrGarbageIsNoRemaps() {
        XCTAssertEqual(KeyRemapList(settings: ModuleSettings()), KeyRemapList())
        XCTAssertEqual(KeyRemapList(settings: settings("keyRemaps", "not json")), KeyRemapList())
        XCTAssertEqual(KeyRemapList(settings: settings("keyRemaps", #"{"a":1}"#)), KeyRemapList())
    }

    func testAnEntryThatCannotBeReadIsKeptAndWrittenBack() throws {
        let json = #"[{"fromUsage":57,"toUsage":41},{"fromUsage":9999,"toUsage":41},{"fromUsage":4,"toUsage":5,"keyboards":"nope"},7]"#
        let list = KeyRemapList(settings: settings("keyRemaps", json))
        XCTAssertEqual(list.remaps.count, 1)
        XCTAssertEqual(list.unreadable.count, 3)
        var written = ModuleSettings()
        list.write(into: &written)
        let again = KeyRemapList(settings: written)
        XCTAssertEqual(again.remaps, list.remaps)
        XCTAssertEqual(again.unreadable, list.unreadable)
    }

    func testAKeyboardOfOneVendorAndProductNeedsBoth() {
        let json = #"[{"fromUsage":57,"toUsage":41,"keyboards":"device","vendor":1133}]"#
        let list = KeyRemapList(settings: settings("keyRemaps", json))
        XCTAssertEqual(list.remaps, [])
        XCTAssertEqual(list.unreadable.count, 1)
    }

    // MARK: - Writing

    func testWritingRoundTripsAndDropsTheOlderOption() {
        let remaps = [
            KeyRemap(fromUsage: 0x39, toUsage: 0x29),
            KeyRemap(fromUsage: 0xE3, toUsage: 0xE2, keyboards: .builtIn, enabled: false),
            KeyRemap(fromUsage: 0xE2, toUsage: 0xE3, keyboards: .device(vendor: 0x46D, product: 0xC33C)),
        ]
        var s = settings("hidRemaps", #"[{"fromUsage":57,"toUsage":41}]"#)
        KeyRemapList(remaps: remaps).write(into: &s)
        XCTAssertNil(s.options["hidRemaps"], "an older Dexterity would apply everything to every keyboard")
        XCTAssertEqual(KeyRemapList(settings: s).remaps, remaps)
    }

    func testAnEmptyListLeavesNoOption() {
        var s = settings("keyRemaps", "[]")
        KeyRemapList().write(into: &s)
        XCTAssertTrue(s.options.isEmpty)
    }

    func testTheSavedFileNeverHoldsAKeyboardNameOrAnAddress() {
        var s = ModuleSettings()
        KeyRemapList(remaps: [KeyRemap(fromUsage: 4, toUsage: 5, keyboards: .device(vendor: 1, product: 2))]).write(into: &s)
        let text = s.options["keyRemaps"] ?? ""
        for key in ["name", "serial", "address", "location", "product\":\""] {
            XCTAssertFalse(text.lowercased().contains(key), text)
        }
    }

    // MARK: - Checks

    func testAKeyCannotBecomeItself() {
        let remap = KeyRemap(fromUsage: 4, toUsage: 4)
        XCTAssertEqual(KeyRemapList.problems(in: [remap])[remap.id], .sameKey)
        XCTAssertEqual(KeyRemapList.firstProblem(in: [remap]), .sameKey)
    }

    func testTwoRemapsOfOneKeyOnTheSameKeyboardClash() {
        let a = KeyRemap(fromUsage: 0x39, toUsage: 0x29)
        let b = KeyRemap(fromUsage: 0x39, toUsage: 0xE0, keyboards: .builtIn)
        XCTAssertEqual(KeyRemapList.problems(in: [a, b]), [b.id: .sameKeyTwice])
        XCTAssertEqual(KeyRemapList(remaps: [a, b]).active, [a], "the first one is used")
    }

    func testTwoRemapsOfOneKeyOnOtherKeyboardsDoNotClash() {
        let a = KeyRemap(fromUsage: 0x39, toUsage: 0x29, keyboards: .device(vendor: 1, product: 1))
        let b = KeyRemap(fromUsage: 0x39, toUsage: 0xE0, keyboards: .device(vendor: 1, product: 2))
        XCTAssertEqual(KeyRemapList.problems(in: [a, b]), [:])
    }

    func testASwitchedOffRemapClashesWithNothing() {
        let a = KeyRemap(fromUsage: 0x39, toUsage: 0x29, enabled: false)
        let b = KeyRemap(fromUsage: 0x39, toUsage: 0xE0)
        XCTAssertEqual(KeyRemapList.problems(in: [a, b]), [:])
        XCTAssertEqual(KeyRemapList(remaps: [a, b]).active, [b])
    }

    func testTooManyAreRefused() {
        let many = (0..<65).map { KeyRemap(fromUsage: 0x04 + UInt32($0 % 0x20), toUsage: 0xE0, keyboards: .device(vendor: UInt32($0), product: 0)) }
        XCTAssertEqual(KeyRemapList.firstProblem(in: many), .tooMany)
    }

    func testTheSameIDTwiceIsRefused() {
        let a = KeyRemap(fromUsage: 4, toUsage: 5)
        var b = KeyRemap(fromUsage: 6, toUsage: 7)
        b.id = a.id
        XCTAssertNotNil(KeyRemapList.firstProblem(in: [a, b]))
    }

    // MARK: - Ready-made choices

    func testEveryReadyMadeChoiceIsAValidList() {
        for choice in KeyRemapCatalog.ReadyMade.allCases {
            let remaps = choice.remaps(for: .all)
            XCTAssertFalse(remaps.isEmpty)
            XCTAssertNil(KeyRemapList.firstProblem(in: remaps), "\(choice)")
            for remap in remaps {
                XCTAssertTrue(KeyRemapCatalog.isOffered(remap.fromUsage))
                XCTAssertTrue(KeyRemapCatalog.isOffered(remap.toUsage))
            }
        }
    }

    func testSwappingCommandAndOptionSwapsBothSides() {
        let pairs = KeyRemapCatalog.ReadyMade.swapCommandAndOption.remaps(for: .all).map { [$0.fromUsage, $0.toUsage] }
        XCTAssertEqual(Set(pairs), [[0xE3, 0xE2], [0xE2, 0xE3], [0xE7, 0xE6], [0xE6, 0xE7]])
    }

    func testReadyMadeChoicesFollowTheChosenKeyboard() {
        let target = KeyboardTarget.device(vendor: 0x46D, product: 0xC33C)
        XCTAssertTrue(KeyRemapCatalog.ReadyMade.capsLockToEscape.remaps(for: target).allSatisfy { $0.keyboards == target })
    }

    func testEveryOfferedKeyHasAName() {
        for usage in KeyRemapCatalog.keys {
            XCTAssertFalse(KeyRemapCatalog.name(of: usage).hasPrefix("Key 0x"), "0x\(String(usage, radix: 16))")
        }
        XCTAssertEqual(Set(KeyRemapCatalog.keys).count, KeyRemapCatalog.keys.count)
    }

    // MARK: - Keyboards

    func testAKeyboardIsNamedByItsKindAndNumbersOnly() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(KeyboardChoice(kind: .usb, vendor: 0x46D, product: 0xC33C).title, "USB keyboard 046D:C33C")
            XCTAssertEqual(KeyboardChoice(kind: .bluetooth, vendor: 0x5AC, product: 0x1).title, "Bluetooth keyboard 05AC:0001")
            XCTAssertEqual(KeyboardChoice(kind: .builtIn, vendor: 0x5AC, product: 0x1).title, "The built-in keyboard")
            XCTAssertEqual(KeyboardChoice(kind: .usb, vendor: 1, product: 2, count: 2).title, "USB keyboard 0001:0002 (2 connected)")
        }
    }

    func testTheBuiltInKeyboardIsThatTargetWhateverItsNumbers() {
        XCTAssertEqual(KeyboardChoice(kind: .builtIn, vendor: 0x5AC, product: 0x342).target, .builtIn)
        XCTAssertEqual(KeyboardChoice(kind: .usb, vendor: 5, product: 6).target, .device(vendor: 5, product: 6))
    }

    func testTargetsThatCanSelectTheSameKeyboardOverlap() {
        XCTAssertTrue(KeyboardTarget.all.overlaps(.builtIn))
        XCTAssertTrue(KeyboardTarget.device(vendor: 1, product: 2).overlaps(.device(vendor: 1, product: 2)))
        XCTAssertFalse(KeyboardTarget.device(vendor: 1, product: 2).overlaps(.device(vendor: 1, product: 3)))
    }

    func testTheRemapStateAndCommandsRoundTrip() throws {
        let state = KeyRemapState(remaps: [KeyRemap(fromUsage: 4, toUsage: 5, keyboards: .builtIn)], unreadable: 1,
                                  keyboards: [KeyboardChoice(kind: .usb, vendor: 1, product: 2)], moduleRunning: true)
        let data = try JSONEncoder().encode(CommandResult.keyRemaps(state))
        XCTAssertEqual(try JSONDecoder().decode(CommandResult.self, from: data), .keyRemaps(state))
        let command = Command.saveKeyRemaps(remaps: state.remaps)
        XCTAssertEqual(try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(command)), command)
    }
}
