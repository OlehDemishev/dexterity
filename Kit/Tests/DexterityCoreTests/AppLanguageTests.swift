import XCTest
@testable import DexterityCore

// The language choice in the section General (#51). Pure logic: values are passed in, the real defaults of
// app.dexterity are never read or written here.
final class AppLanguageTests: XCTestCase {
    func testChoicesAreSameAsMacOSThenEveryLanguageByItsOwnName() {
        let choices = AppLanguage.choices
        XCTAssertEqual(choices.first, .system)
        XCTAssertEqual(Set(choices.dropFirst()), Set(Loc.languages.map { LanguageChoice.language($0) }),
                       "every supported language, nothing else")
        XCTAssertEqual(choices.count, Loc.languages.count + 1)
        let names = choices.dropFirst().compactMap { choice -> String? in
            guard case .language(let code) = choice else { return nil }
            return AppLanguage.displayName(of: code)
        }
        XCTAssertEqual(names, ["Deutsch", "English", "Español", "Français", "Polski", "Русский", "Українська"])
    }

    func testNamesAreTheLanguagesOwnWhateverTheAppLanguage() {
        let expected = ["en": "English", "de": "Deutsch", "fr": "Français", "uk": "Українська", "pl": "Polski",
                        "es": "Español", "ru": "Русский"]
        XCTAssertEqual(Set(expected.keys), Set(Loc.languages))
        for language in Loc.languages {
            Loc.$override.withValue(language) {
                for (code, name) in expected {
                    XCTAssertEqual(AppLanguage.displayName(of: code), name, "\(code) while the app is in \(language)")
                }
            }
        }
    }

    func testChoiceFromStoredValue() {
        XCTAssertEqual(AppLanguage.choice(stored: nil), .system)
        XCTAssertEqual(AppLanguage.choice(stored: []), .system)
        // What System Settings writes: the language with the Mac's region, then the Mac's list.
        XCTAssertEqual(AppLanguage.choice(stored: ["de-DE", "ru-DE", "en-DE"]), .language("de"))
        XCTAssertEqual(AppLanguage.choice(stored: ["uk-DE", "ru-DE", "en-DE"]), .language("uk"))
        XCTAssertEqual(AppLanguage.choice(stored: ["ru"]), .language("ru"))
        XCTAssertEqual(AppLanguage.choice(stored: ["es-419"]), .language("es"))
        XCTAssertEqual(AppLanguage.choice(stored: ["en-GB"]), .language("en"))
        // A language Dexterity does not have: the first one it has, as macOS would.
        XCTAssertEqual(AppLanguage.choice(stored: ["pt-BR", "fr-FR"]), .language("fr"))
        XCTAssertEqual(AppLanguage.choice(stored: ["pt-BR", "zh-Hans-CN"]), .language("en"),
                       "the app's own list hides the Mac's, so the app is in English and the picker says so")
    }

    func testStoredValueHasTheShapeSystemSettingsWrites() {
        let global = ["ru-DE", "en-DE"]
        XCTAssertNil(AppLanguage.storedValue(for: .system, globalLanguages: global, region: "DE"),
                     "Same as macOS removes the app's value")
        XCTAssertEqual(AppLanguage.storedValue(for: .language("de"), globalLanguages: global, region: "DE"),
                       ["de-DE", "ru-DE", "en-DE"])
        XCTAssertEqual(AppLanguage.storedValue(for: .language("en"), globalLanguages: global, region: "DE"),
                       ["en-DE", "ru-DE"], "the chosen language is not listed twice")
        XCTAssertEqual(AppLanguage.storedValue(for: .language("ru"), globalLanguages: global, region: "DE"),
                       ["ru-DE", "en-DE"])
        XCTAssertEqual(AppLanguage.storedValue(for: .language("uk"), globalLanguages: [], region: nil), ["uk"])
    }

    func testRoundTrip() {
        for choice in AppLanguage.choices {
            let stored = AppLanguage.storedValue(for: choice, globalLanguages: ["ru-DE", "en-DE"], region: "DE")
            XCTAssertEqual(AppLanguage.choice(stored: stored), choice)
        }
    }

    func testLaunchLanguage() {
        XCTAssertEqual(AppLanguage.launchLanguage(stored: nil, globalLanguages: ["ru-DE", "en-DE"]), "ru")
        XCTAssertEqual(AppLanguage.launchLanguage(stored: [], globalLanguages: ["ru-DE", "en-DE"]), "ru")
        XCTAssertEqual(AppLanguage.launchLanguage(stored: ["de-DE", "ru-DE"], globalLanguages: ["ru-DE"]), "de")
        XCTAssertEqual(AppLanguage.launchLanguage(stored: nil, globalLanguages: ["pt-BR", "fr-FR"]), "fr")
        XCTAssertEqual(AppLanguage.launchLanguage(stored: nil, globalLanguages: ["pt-BR", "ja-JP"]), "en")
        XCTAssertEqual(AppLanguage.launchLanguage(stored: nil, globalLanguages: []), "en")
    }

    func testRestartIsNeededOnlyWhenTheTextsWouldChange() {
        let global = ["ru-DE", "en-DE"]
        XCTAssertFalse(AppLanguage.needsRestart(running: "ru", stored: nil, globalLanguages: global))
        XCTAssertTrue(AppLanguage.needsRestart(running: "ru", stored: ["de-DE", "ru-DE"], globalLanguages: global))
        XCTAssertFalse(AppLanguage.needsRestart(running: "de", stored: ["de-DE", "ru-DE"], globalLanguages: global))
        // Changed back before restarting: nothing to do.
        XCTAssertFalse(AppLanguage.needsRestart(running: "ru", stored: ["ru-DE", "en-DE"], globalLanguages: global))
        // The Mac's language changed while Dexterity follows it.
        XCTAssertTrue(AppLanguage.needsRestart(running: "ru", stored: nil, globalLanguages: ["uk-UA", "ru-UA"]))
    }

    // MARK: - Relaunch helper

    func testRelaunchHelperPassesValuesAsArguments() {
        let helper = AppRelaunch.helper(pid: 42, bundlePath: "/Apps/Dex \"x\"; rm -rf ~.app", bundleID: "app.x")
        XCTAssertEqual(helper.executable, "/bin/sh")
        XCTAssertEqual(helper.arguments.first, "-c")
        XCTAssertEqual(Array(helper.arguments.suffix(4)), ["42", "/Apps/Dex \"x\"; rm -rf ~.app", "/usr/bin/open", "app.x"])
        XCTAssertFalse(helper.arguments[1].contains("Dex"), "the path is never part of the script")
    }

    /// The real helper with a stand-in for `open`: nothing is opened while the old process lives, then the
    /// same bundle path is opened exactly once.
    func testRelaunchHelperOpensOnceAfterTheProcessExits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relaunch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("opened.txt")
        let opener = folder.appendingPathComponent("open.sh")
        try "#!/bin/sh\nprintf '%s\\n' \"$1\" >> \"\(log.path)\"\n".write(to: opener, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)

        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sleep")
        old.arguments = ["30"]
        try old.run()
        defer { if old.isRunning { old.terminate() } }

        let bundle = "/Applications/Some Folder/Dexterity.app"
        let spec = AppRelaunch.helper(pid: old.processIdentifier, bundlePath: bundle, bundleID: "app.x", opener: opener.path)
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: spec.executable)
        helper.arguments = spec.arguments
        try helper.run()

        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(helper.isRunning, "waits while the old process runs")
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path), "opens nothing before it exits")

        old.terminate()
        old.waitUntilExit()
        helper.waitUntilExit()
        XCTAssertEqual(helper.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), bundle + "\n", "opened once, the same path")
    }

    /// `open` fails because the bundle is no longer where it was: the app is opened by its bundle id.
    func testRelaunchHelperFindsAMovedAppByItsBundleID() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relaunch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("opened.txt")
        let opener = folder.appendingPathComponent("open.sh")
        try "#!/bin/sh\necho \"$*\" >> \"\(log.path)\"\n[ \"$1\" = -b ]\n".write(to: opener, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try old.run()
        old.waitUntilExit()

        let moved = folder.appendingPathComponent("Moved.app").path
        let spec = AppRelaunch.helper(pid: old.processIdentifier, bundlePath: moved, bundleID: "app.x", opener: opener.path)
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: spec.executable)
        helper.arguments = spec.arguments
        try helper.run()
        helper.waitUntilExit()
        XCTAssertEqual(helper.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "\(moved)\n-b app.x\n")
    }
}
