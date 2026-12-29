import XCTest
@testable import DexterityCore

/// The renamed pane and the access that may cover single apps only (#156).
final class AccessibilityAccessTests: XCTestCase {
    private func pane(_ major: Int, _ minor: Int, _ patch: Int = 0) -> AccessibilityPane {
        AccessibilityPane(version: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch))
    }

    func testThePaneFollowsTheVersionOfMacOS() {
        XCTAssertEqual(pane(14, 0), .accessibility)
        XCTAssertEqual(pane(26, 9, 9), .accessibility)
        XCTAssertEqual(pane(27, 0), .deviceControl)
        XCTAssertEqual(pane(27, 2, 9), .deviceControl)
        XCTAssertEqual(pane(27, 3), .protectionOverride)
        XCTAssertEqual(pane(27, 3, 1), .protectionOverride)
        XCTAssertEqual(pane(28, 0), .protectionOverride)
    }

    func testThePaneHasMacOSsName() {
        let expected: [AccessibilityPane: [String]] = [
            .accessibility: ["Accessibility", "Bedienungshilfen", "Универсальный доступ"],
            .deviceControl: ["Device Control and Data Access", "Gerätesteuerung und Datenzugriff", "Управление устройством и доступ к данным"],
            .protectionOverride: ["System & App Protection Override", "Umgehen von Schutzfunktionen für System und Apps",
                                  "Обход защиты системы и приложений"]
        ]
        for pane in AccessibilityPane.allCases {
            for (language, name) in zip(["en", "de", "ru"], expected[pane]!) {
                Loc.$override.withValue(language) { XCTAssertEqual(pane.name, name) }
            }
        }
    }

    func testTheOverrideStandsInForThisMacsPane() {
        AccessibilityPane.$override.withValue(.deviceControl) { XCTAssertEqual(AccessibilityPane.current, .deviceControl) }
    }

    func testTheStepsUseMacOSsWords() {
        Loc.$override.withValue("de") {
            XCTAssertEqual(AccessibilityPaneControl.overrideProtections.title, "Schutzfunktionen des Systems umgehen")
            XCTAssertEqual(AccessibilityPaneControl.chooseApps.title, "Apps")
        }
        Loc.$override.withValue("en") {
            XCTAssertEqual(AccessibilityPaneControl.allCases.map(\.title), ["Choose App…", "Recently Requested",
                "Override System Protections", "Choose Apps", "Allow System & App Protection Override"])
        }
    }

    func testTheAccessFromTheTwoChecks() {
        XCTAssertEqual(AccessibilityAccess(full: true, plain: { XCTFail("not asked"); return false }), .all)
        XCTAssertEqual(AccessibilityAccess(full: false, plain: { true }), .someApps)
        XCTAssertEqual(AccessibilityAccess(full: false, plain: { false }), .none)
        // macOS without the full check: as before.
        XCTAssertEqual(AccessibilityAccess(full: nil, plain: { true }), .all)
        XCTAssertEqual(AccessibilityAccess(full: nil, plain: { false }), .none)
    }

    func testTheStatusReadsWithAndWithoutTheAccess() throws {
        var status = EngineStatus()
        status.accessibility = .someApps
        let data = try JSONEncoder().encode(status)
        XCTAssertEqual(try JSONDecoder().decode(EngineStatus.self, from: data).accessibility, .someApps)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["accessibility"] = "something newer"
        var changed = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(EngineStatus.self, from: changed).accessibility, AccessibilityAccess.none)
        object["accessibility"] = nil
        changed = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(EngineStatus.self, from: changed).accessibility)
    }
}
