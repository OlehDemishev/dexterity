import XCTest
@testable import DexterityCore

/// `AppleSymbolicHotKeys` → macOS's shortcuts (#113). Values are written by hand, never copied from a Mac.
final class SystemShortcutTests: XCTestCase {
    private func entry(_ enabled: Int = 1, code: Int, flags: Int, type: String = "standard") -> PreferenceValue {
        .dictionary(["enabled": .number(enabled),
                     "value": .dictionary(["type": .text(type),
                                           "parameters": .array([.number(65535), .number(code), .number(flags)])])])
    }

    private func parse(_ table: [String: PreferenceValue], major: Int = 0) -> [Int: SystemShortcut] {
        let list = SystemShortcutMap.parse(.dictionary(table), macOSMajor: major)
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    func testReadsKeysAndModifiers() {
        let found = parse(["64": entry(code: 49, flags: 1_048_576), "28": entry(0, code: 20, flags: 131_072 | 262_144 | 524_288)])
        XCTAssertEqual(found[64], SystemShortcut(id: 64, code: 49, modifiers: .cmd))
        XCTAssertEqual(found[28], SystemShortcut(id: 28, enabled: false, code: 20, modifiers: [.shift, .ctrl, .opt]))
    }

    func testFnOnAnArrowIsTheKeyboardsOwnExceptForTheGlobeShortcuts() {
        let found = parse(["79": entry(code: 123, flags: 8_388_608 | 262_144 | 2_097_152),
                           "240": entry(code: 123, flags: 8_388_608 | 262_144),
                           "237": entry(code: 3, flags: 8_388_608 | 262_144),
                           "900": entry(code: 3, flags: 8_388_608)])
        XCTAssertEqual(found[79], SystemShortcut(id: 79, code: 123, modifiers: .ctrl))
        XCTAssertEqual(found[240]?.globe, true)
        XCTAssertEqual(found[237]?.globe, true)
        XCTAssertEqual(found[900]?.globe, true, "on a letter fn is the Globe key, whatever the id")
    }

    /// #129: a Globe shortcut given an arrow or a function key of one's own carries fn because the key does.
    func testAReboundGlobeShortcutIsNotGlobeForAKeyThatCarriesFn() {
        let found = parse(["190": entry(code: 111, flags: 8_388_608 | 1_048_576),
                           "240": entry(code: 123, flags: 8_388_608 | 524_288 | 1_048_576 | 2_097_152)])
        XCTAssertEqual(found[190]?.globe, false)
        XCTAssertEqual(found[240]?.globe, false)
    }

    func testMissingIdsUseDefaultsOnlyWhereKnown() {
        let none = SystemShortcutMap.parse(nil, macOSMajor: 0)
        let byID = Dictionary(uniqueKeysWithValues: none.map { ($0.id, $0) })
        XCTAssertEqual(byID[64], SystemShortcut(id: 64, code: 49, modifiers: .cmd))
        XCTAssertEqual(byID[30], SystemShortcut(id: 30, code: 21, modifiers: [.cmd, .shift]))
        XCTAssertNil(byID[118], "switching to a numbered desktop is off by default: nothing to say")
        XCTAssertNil(byID[237], "tiling is from macOS 15 on")
        XCTAssertNil(byID[15], "zoom is off by default")
        XCTAssertNotNil(SystemShortcutMap.parse(nil, macOSMajor: 15).first { $0.id == 237 })
        XCTAssertNil(parse(["64": .other])[64], "an entry that cannot be read is not replaced by the default")
    }

    /// No preference at all: what each macOS has on. From the window server of a Mac with macOS 27 (159, 260, 261, 263, 190).
    func testAMissingFileOnEachMacOS() {
        let base: Set<Int> = [7, 8, 9, 10, 11, 12, 13, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 52, 53, 54, 57, 59, 60, 61, 64, 65,
                              79, 80, 81, 82, 98, 162, 184, 190]
        let fifteen = base.union([159, 233, 237, 238, 239, 240, 241, 242, 243, 248, 249, 250, 251])
        for (major, expected) in [(14, base), (15, fifteen), (26, fifteen.union([260])), (27, fifteen.union([260, 261, 263]))] {
            XCTAssertEqual(Set(SystemShortcutMap.parse(nil, macOSMajor: major).map(\.id)), expected, "macOS \(major)")
        }
        let now = Dictionary(uniqueKeysWithValues: SystemShortcutMap.parse(nil, macOSMajor: 27).map { ($0.id, $0) })
        XCTAssertEqual(now[159], SystemShortcut(id: 159, code: 36, modifiers: .ctrl))
        XCTAssertEqual(now[260], SystemShortcut(id: 260, code: 53, modifiers: .cmd))
        XCTAssertEqual(now[261], SystemShortcut(id: 261, code: 22, modifiers: [.cmd, .shift]))
        XCTAssertEqual(now[263], SystemShortcut(id: 263, code: 49, modifiers: [.cmd, .shift]))
        XCTAssertEqual(now[190], SystemShortcut(id: 190, code: 12, modifiers: [], globe: true))
    }

    func testTheSlowVariantsStoredWithoutAValue() {
        let found = parse(["80": .dictionary(["enabled": .number(1)]), "82": .dictionary(["enabled": .number(1)])], major: 27)
        XCTAssertEqual(found[80], SystemShortcut(id: 80, code: 123, modifiers: [.ctrl, .shift]))
        XCTAssertEqual(found[82], SystemShortcut(id: 82, code: 124, modifiers: [.ctrl, .shift]))
    }

    /// An entry without a value has the keys of Apple's table, also where the shortcut is off when the file says nothing.
    func testShortcutsThatAreOffByDefaultHaveKeysForAnEntryWithoutAValue() {
        let ids = [15, 17, 19, 21, 25, 26, 118, 133, 156, 181, 182]
        let found = parse(Dictionary(uniqueKeysWithValues: ids.map { ("\($0)", PreferenceValue.dictionary(["enabled": .number(1)])) }), major: 27)
        for id in ids {
            XCTAssertEqual(found[id]?.enabled, true, "\(id)")
            XCTAssertNil(SystemShortcutMap.parse(nil, macOSMajor: 27).first { $0.id == id }, "\(id)")
        }
    }

    func testTheOldDashboardIsSkipped() {
        XCTAssertNil(parse(["62": entry(code: 111, flags: 8_388_608), "63": entry(code: 111, flags: 8_519_680)])[62])
        XCTAssertNil(parse(["63": entry(code: 111, flags: 8_519_680)])[63])
    }

    /// macOS's own words, where they differ from the older texts with the same English.
    func testNamesThatHaveTheirOwnTranslation() {
        for (language, desktop, center) in [("en", "Show the Desktop", "Center the window"), ("de", "Schreibtisch anzeigen", "Mitte"),
                                            ("ru", "Показать Рабочий стол", "Поместить в центре")] {
            Loc.$override.withValue(language) {
                XCTAssertEqual(SystemShortcutMap.name(of: 36), desktop, language)
                XCTAssertEqual(SystemShortcutMap.name(of: 238), center, language)
            }
        }
    }

    func testAnEntryWithoutAValueKeepsItsDefaultKeys() {
        let found = parse(["79": .dictionary(["enabled": .number(0)]), "16": .dictionary(["enabled": .number(1)])])
        XCTAssertEqual(found[79], SystemShortcut(id: 79, enabled: false, code: 123, modifiers: .ctrl))
        XCTAssertNil(found[16], "no keys are known for it")
    }

    func testWrongAndHostileValuesAreLeftOut() {
        XCTAssertEqual(SystemShortcutMap.parse(.text("all"), macOSMajor: 26), [])
        XCTAssertEqual(SystemShortcutMap.parse(.array([]), macOSMajor: 26), [])
        XCTAssertEqual(SystemShortcutMap.parse(.other, macOSMajor: 26), [])
        let bad: [String: PreferenceValue] = [
            "x": entry(code: 0, flags: 0), "-1": entry(code: 0, flags: 0), "064": entry(code: 0, flags: 0),
            "99999999999999999999": entry(code: 0, flags: 0),
            "1001": entry(2, code: 0, flags: 0), "1002": entry(code: 65535, flags: 0), "1003": entry(code: -4, flags: 0),
            "1004": entry(code: 70_000, flags: 0), "1005": entry(code: 0, flags: -1), "1006": entry(code: 0, flags: 0x1_0000),
            "1007": entry(code: 0, flags: 0, type: "button"),
            "1008": .dictionary(["enabled": .number(1), "value": .text("standard")]),
            "1009": .dictionary(["enabled": .number(1), "value": .dictionary(["parameters": .array([.number(1), .number(2)])])]),
            "1010": .dictionary(["enabled": .number(1), "value": .dictionary(["parameters": .array([.number(1), .other, .number(0)])])]),
            "1011": .dictionary(["value": .dictionary(["parameters": .array([.number(1), .number(2), .number(0)])])]),
            "1012": .number(1)
        ]
        XCTAssertEqual(parse(bad).keys.filter { $0 >= 1000 || $0 == 0 }, [])
        XCTAssertFalse(parse(bad).keys.contains(-1))
    }

    func testNames() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(SystemShortcutMap.name(of: 64), "Show Spotlight search")
            XCTAssertEqual(SystemShortcutMap.name(of: 32), "Mission Control")
            XCTAssertEqual(SystemShortcutMap.name(of: 34), "Mission Control")
            XCTAssertEqual(SystemShortcutMap.name(of: 120), "Switch to Desktop 3")
            XCTAssertNil(SystemShortcutMap.name(of: 164))
            XCTAssertEqual(ShortcutSheet.title(of: 70), "Another macOS shortcut")
        }
        Loc.$override.withValue("de") {
            XCTAssertEqual(SystemShortcutMap.name(of: 64), "Spotlight-Suche anzeigen")
            XCTAssertEqual(SystemShortcutMap.name(of: 133), "Zu Schreibtisch 16 wechseln")
        }
    }

    /// Every id with a default has a name: a default is used only where the shortcut is known.
    func testEveryDefaultHasAName() {
        let stored = Dictionary(uniqueKeysWithValues: (0...300).map { ("\($0)", PreferenceValue.dictionary(["enabled": .number(1)])) })
        for shortcut in SystemShortcutMap.parse(nil, macOSMajor: 99) + SystemShortcutMap.parse(.dictionary(stored), macOSMajor: 99) {
            XCTAssertNotNil(SystemShortcutMap.name(of: shortcut.id), "\(shortcut.id)")
        }
    }
}
