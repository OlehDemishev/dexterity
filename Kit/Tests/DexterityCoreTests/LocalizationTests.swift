import XCTest
@testable import DexterityCore

// Translations (#41, ADR-0013). Three string catalogs: DexterityCore's (texts of the core and the engine),
// the app's (SwiftUI texts) and InfoPlist.xcstrings (permission prompts). These tests read the catalog
// files as they are in the repository, so a missing or broken translation fails here, on the command
// line, before any app build.
//
// What they catch: a key without one of the languages, an empty or unfinished translation, placeholders
// that differ from the English ones (number, position, type), incomplete plural forms, a key used in the
// Kit's code that is not in the catalog (or a catalog key no code uses any more), and the language list
// of Info.plist. The app's SwiftUI keys are compared with what the compiler extracted by
// scripts/tests/app_catalog_test.py in check.sh (it needs the app build).
//
// What they cannot catch: an English text that never goes through `Loc` or SwiftUI's localized APIs at
// all, such as a `String` built by hand and shown with `Text(verbatim:)`. The app script flags the common
// shapes of that (literal ternaries and `+` inside view texts); anything else needs a look at the screen.

/// Catalog files, parsed.
enum Catalogs {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let kit = root.appendingPathComponent("Kit/Sources/DexterityCore/Resources/Localizable.xcstrings")
    static let app = root.appendingPathComponent("App/Resources/Localizable.xcstrings")
    static let infoPlist = root.appendingPathComponent("App/Resources/InfoPlist.xcstrings")
    static let all = [kit, app, infoPlist]

    /// Languages besides English, each with the plural categories macOS uses for it (CLDR).
    static let pluralCategories: [String: Set<String>] = [
        "en": ["one", "other"],
        "de": ["one", "other"],
        "fr": ["one", "many", "other"],
        "es": ["one", "many", "other"],
        "uk": ["one", "few", "many", "other"],
        "pl": ["one", "few", "many", "other"]
    ]

    static func strings(_ url: URL) throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: url)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["sourceLanguage"] as? String, "en", url.lastPathComponent)
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]])
    }
}

/// `%@`, `%lld`, `%1$@`, `%.2f` → (position, kind). `%%` is not a placeholder.
enum Placeholders {
    struct Placeholder: Hashable, CustomStringConvertible {
        var position: Int
        var kind: String
        var description: String { "\(position):\(kind)" }
    }

    static func parse(_ text: String) -> [Placeholder] {
        let pattern = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+ 0#]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfFeEgGcCsSp%])"#)
        var result: [Placeholder] = []
        var next = 1
        let range = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: range) {
            let conversion = String(text[Range(match.range(at: 3), in: text)!])
            if conversion == "%" { continue }
            var position = next
            if let r = Range(match.range(at: 1), in: text) { position = Int(text[r])! }
            next = position + 1
            let kind: String
            switch conversion {
            case "@": kind = "object"
            case "d", "D", "i", "u", "U", "x", "X", "o", "O", "c", "C": kind = "integer"
            case "f", "F", "e", "E", "g", "G": kind = "double"
            default: kind = conversion
            }
            result.append(Placeholder(position: position, kind: kind))
        }
        return result.sorted { $0.position < $1.position }
    }
}

final class CatalogCompletenessTests: XCTestCase {
    /// Every key in every catalog: all five languages, finished and not empty, the English placeholders,
    /// and complete plural forms.
    func testEveryKeyIsTranslatedWithTheSamePlaceholders() throws {
        for url in Catalogs.all {
            let strings = try Catalogs.strings(url)
            XCTAssertFalse(strings.isEmpty, url.lastPathComponent)
            for (key, entry) in strings {
                XCTAssertNotEqual(entry["shouldTranslate"] as? Bool, false, "\(key): every text is translated")
                let localizations = entry["localizations"] as? [String: Any] ?? [:]
                // The English text: the key itself, or its English plural forms. Info.plist keys are names.
                let isInfoPlist = url == Catalogs.infoPlist
                let english = try englishForms(key: key, localizations: localizations, isInfoPlist: isInfoPlist)
                let expected = Placeholders.parse(english.first!)
                for form in english {
                    XCTAssertEqual(Placeholders.parse(form), expected, "\(key): English forms disagree")
                }
                for language in Loc.languages where language != "en" {
                    let where_ = "\(url.lastPathComponent) “\(key)” [\(language)]"
                    guard let localization = localizations[language] as? [String: Any] else {
                        XCTFail("\(where_): missing")
                        continue
                    }
                    for value in try values(localization, language: language, where: where_) {
                        XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "\(where_): empty")
                        XCTAssertEqual(Placeholders.parse(value), expected, "\(where_): placeholders of “\(value)”")
                    }
                }
                let unknown = Set(localizations.keys).subtracting(Loc.languages)
                XCTAssertTrue(unknown.isEmpty, "\(key): languages not in Loc.languages: \(unknown)")
            }
        }
    }

    private func englishForms(key: String, localizations: [String: Any], isInfoPlist: Bool) throws -> [String] {
        guard let english = localizations["en"] as? [String: Any] else {
            XCTAssertFalse(isInfoPlist, "\(key): Info.plist keys need their English text")
            return [key]
        }
        let forms = try values(english, language: "en", where: "“\(key)” [en]")
        if english["stringUnit"] != nil, !isInfoPlist {
            XCTAssertEqual(forms, [key], "\(key): the English text is the key")
        }
        return forms
    }

    /// The finished texts of one localization: one, or one per plural category.
    private func values(_ localization: [String: Any], language: String, where label: String) throws -> [String] {
        if let unit = localization["stringUnit"] as? [String: Any] {
            XCTAssertEqual(unit["state"] as? String, "translated", "\(label): state")
            return [unit["value"] as? String ?? ""]
        }
        let variations = try XCTUnwrap(localization["variations"] as? [String: Any], "\(label): no text")
        XCTAssertEqual(Set(variations.keys), ["plural"], "\(label): only plural variations are used")
        let plural = try XCTUnwrap(variations["plural"] as? [String: [String: Any]], "\(label): plural")
        XCTAssertEqual(Set(plural.keys), Catalogs.pluralCategories[language], "\(label): plural categories")
        return try plural.keys.sorted().map { category in
            let unit = try XCTUnwrap(plural[category]?["stringUnit"] as? [String: Any], "\(label) \(category)")
            XCTAssertEqual(unit["state"] as? String, "translated", "\(label) \(category): state")
            return unit["value"] as? String ?? ""
        }
    }

    /// The built Kit really carries every translation: what `Loc` finds is what the catalog says. Fails when
    /// the .lproj folders were not regenerated (`make strings`) or the toolchain dropped them (#41).
    func testCompiledBundleHasEveryTranslation() throws {
        for (key, entry) in try Catalogs.strings(Catalogs.kit) {
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            for language in Loc.languages where language != "en" {
                guard let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String else { continue } // plural forms: testPluralForms
                XCTAssertEqual(Loc.lookup(key, language: language), value, "“\(key)” [\(language)] in the built bundle")
            }
        }
    }

    /// The placeholder parser itself.
    func testPlaceholderParser() {
        XCTAssertEqual(Placeholders.parse("When %1$@ in %2$@, do %3$@").map(\.description), ["1:object", "2:object", "3:object"])
        XCTAssertEqual(Placeholders.parse("%2$@ und %1$@").map(\.description), ["1:object", "2:object"])
        XCTAssertEqual(Placeholders.parse("%lld of %lld on").map(\.description), ["1:integer", "2:integer"])
        XCTAssertEqual(Placeholders.parse("Max: %.2f s, 100%%").map(\.description), ["1:double"])
        XCTAssertNotEqual(Placeholders.parse("%@ %lld"), Placeholders.parse("%lld %@"))
    }

    /// Every `Loc` key in the Kit's sources is in the Kit's catalog, and every catalog key is used.
    func testKitCatalogHoldsExactlyTheKeysOfTheCode() throws {
        let catalog = Set(try Catalogs.strings(Catalogs.kit).keys)
        let used = try KitSourceKeys.find()
        XCTAssertFalse(used.isEmpty)
        let missing = used.subtracting(catalog).sorted()
        let unused = catalog.subtracting(used).sorted()
        XCTAssertTrue(missing.isEmpty, "used in code, not in Kit/Sources/DexterityCore/Resources/Localizable.xcstrings: \(missing)")
        XCTAssertTrue(unused.isEmpty, "in the Kit catalog, used nowhere: \(unused)")
    }

    /// The languages Info.plist announces, the compiled Kit bundle and `Loc.languages` agree.
    func testLanguageListsAgree() throws {
        let plist = try XCTUnwrap(NSDictionary(contentsOf: Catalogs.root.appendingPathComponent("App/Resources/Info.plist")))
        XCTAssertEqual(plist["CFBundleLocalizations"] as? [String], Loc.languages)
        XCTAssertEqual(plist["CFBundleDevelopmentRegion"] as? String, "en")
        XCTAssertEqual(Set(Loc.bundle.localizations.filter { $0 != "Base" }), Set(Loc.languages),
                       "the compiled catalog has a folder per language")
    }
}

/// The keys of `Loc.string`, `Loc.format` and `Loc.segments` calls in Kit/Sources. The key is always a
/// literal (`StaticString`) on the same line as the call; a call this does not understand fails the test.
enum KitSourceKeys {
    static func find() throws -> Set<String> {
        let sources = Catalogs.root.appendingPathComponent("Kit/Sources")
        let call = try NSRegularExpression(pattern: #"Loc\.(?:string|format|segments)\("#)
        let keyed = try NSRegularExpression(pattern: #"Loc\.(?:string|format|segments)\(\s*"((?:[^"\\]|\\.)*)""#)
        var keys = Set<String>()
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") { continue }
                let range = NSRange(line.startIndex..., in: line)
                let calls = call.numberOfMatches(in: line, range: range)
                let matches = keyed.matches(in: line, range: range)
                XCTAssertEqual(calls, matches.count,
                               "\(file.lastPathComponent):\(number + 1): put the key literal on the same line as the call")
                for match in matches {
                    let raw = String(line[Range(match.range(at: 1), in: line)!])
                    keys.insert(unescape(raw))
                }
            }
        }
        return keys
    }

    static func unescape(_ literal: String) -> String {
        var result = ""
        var escaped = false
        for character in literal {
            if escaped {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                default: result.append(character)
                }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        return result
    }
}

final class LocalizedTextTests: XCTestCase {
    /// Tests run in English whatever the Mac's language: the test runner's main bundle has no languages.
    func testTestsRunInEnglish() {
        XCTAssertEqual(Loc.appLanguage, "en")
        XCTAssertEqual(Loc.language, "en")
        XCTAssertEqual(Loc.$override.withValue("de") { Loc.language }, "de")
        XCTAssertEqual(Loc.language, "en", "the override ends with its closure")
    }

    private func sampleDraft() -> RuleDraft {
        var draft = RuleDraft(trigger: .trackpadTap(fingers: 4), scope: .except, apps: ["com.apple.finder", "x"])
        draft.addAction(.quitFrontApp)
        draft.actions.append(DraftAction(action: .openApp(bundleID: "com.apple.finder")))
        return draft
    }

    private func sentence(_ language: String) -> String {
        let names = ["com.apple.finder": "Finder"]
        return Loc.$override.withValue(language) { RuleSentence(sampleDraft()) { names[$0] ?? $0 }.text }
    }

    /// The rule sentence as each language reads it: one text with three values, not glued words.
    func testRuleSentenceInEveryLanguage() {
        XCTAssertEqual(sentence("en"), "When 4-finger tap in any app except Finder or x, do Quit app, then Open Finder")
        XCTAssertEqual(sentence("de"), "Tippen mit 4 Fingern in jeder App außer Finder oder x: App beenden, dann Finder öffnen")
        XCTAssertEqual(sentence("fr"), "Toucher avec 4 doigts dans toutes les apps sauf Finder ou x\u{a0}: Quitter l’app, puis Ouvrir Finder")
        XCTAssertEqual(sentence("uk"), "Дотик 4 пальцями в будь-якій програмі, крім Finder або x: Завершити програму, потім Відкрити Finder")
        XCTAssertEqual(sentence("pl"), "Stuknięcie 4 palcami w dowolnej aplikacji oprócz Finder lub x: Zakończ aplikację, potem Otwórz Finder")
        XCTAssertEqual(sentence("es"), "Tocar con 4 dedos en cualquier app excepto Finder o x: Salir de la app, luego Abrir Finder")
    }

    /// The sentence's pieces mark the three values, so the editor can set them in bold in any order.
    func testSentenceSegmentsMarkTheValues() {
        let segments = Loc.$override.withValue("de") { RuleSentence(RuleDraft(trigger: .trackpadTap(fingers: 3))).segments }
        XCTAssertEqual(segments.filter { $0.argument != nil }.map(\.text), ["Tippen mit 3 Fingern", "jeder App", "…"])
        XCTAssertEqual(segments.map(\.text).joined(), "Tippen mit 3 Fingern in jeder App: …")
        XCTAssertEqual(Loc.split(format: "%2$@ vor %1$@, 100%%", arguments: ["a", "b"]).map(\.text), ["b", " vor ", "a", ", 100%"])
    }

    /// A warning with two values, in every language.
    func testSystemGestureWarningInEveryLanguage() {
        let warning = RuleWarning.systemGesture(.missionControl)
        let expected = [
            "en": "macOS uses this gesture for Mission Control. Both will happen: Mission Control opens, and this rule runs.",
            "de": "macOS verwendet diese Geste für „Mission Control“. Beides passiert: Mission Control wird geöffnet, und diese Regel wird ausgeführt.",
            "fr": "macOS utilise ce geste pour «\u{a0}Mission Control\u{a0}». Les deux se produisent\u{a0}: Mission Control s’ouvre, et cette règle s’exécute.",
            "uk": "macOS використовує цей жест для функції «Mission Control». Відбувається і те, і те: відкривається Mission Control, і спрацьовує це правило.",
            "pl": "macOS używa tego gestu do funkcji „Mission Control”. Stanie się jedno i drugie: otworzy się Mission Control, a ta reguła zadziała.",
            "es": "macOS usa este gesto para «Mission Control». Ocurren ambas cosas: se abre Mission Control, y se ejecuta esta regla."
        ]
        for (language, text) in expected {
            XCTAssertEqual(Loc.$override.withValue(language) { warning.message }, text, language)
        }
        XCTAssertEqual(Loc.$override.withValue("de") { RuleWarning.sameTrigger(ruleID: UUID(), ruleName: "Mein").message },
                       "„Mein“ hat denselben Auslöser in denselben Apps. Nur eine der Regeln wird ausgeführt.")
    }

    /// Plural forms pick the right word for 1, 2–4 and 5 in Ukrainian and Polish.
    func testPluralForms() {
        func notice(_ seconds: Int, _ language: String) -> String {
            Loc.$override.withValue(language) { RuleEditorSession.RecordingNotice.timedOut(seconds: seconds).message }
        }
        XCTAssertEqual(notice(1, "en"), "Nothing was recorded in 1 second. Try again.")
        XCTAssertEqual(notice(10, "en"), "Nothing was recorded in 10 seconds. Try again.")
        XCTAssertEqual(notice(1, "uk"), "За 1 секунду нічого не записано. Спробуйте ще раз.")
        XCTAssertEqual(notice(3, "uk"), "За 3 секунди нічого не записано. Спробуйте ще раз.")
        XCTAssertEqual(notice(10, "uk"), "За 10 секунд нічого не записано. Спробуйте ще раз.")
        XCTAssertEqual(notice(21, "uk"), "За 21 секунду нічого не записано. Спробуйте ще раз.")
        XCTAssertEqual(notice(1, "pl"), "Przez 1 sekundę nic nie nagrano. Spróbuj ponownie.")
        XCTAssertEqual(notice(4, "pl"), "Przez 4 sekundy nic nie nagrano. Spróbuj ponownie.")
        XCTAssertEqual(notice(10, "pl"), "Przez 10 sekund nic nie nagrano. Spróbuj ponownie.")
        XCTAssertEqual(notice(10, "de"), "Innerhalb von 10 Sekunden wurde nichts aufgenommen. Erneut versuchen.")

        let pinch = Trigger.trackpadPinch(fingers: 2, direction: .inward)
        XCTAssertEqual(Loc.$override.withValue("uk") { pinch.title }, "Зведення 2 пальців")
        XCTAssertEqual(Loc.$override.withValue("pl") { pinch.title }, "Zsunięcie 2 palców")
        XCTAssertEqual(Loc.$override.withValue("pl") { Trigger.trackpadTap(fingers: 5, zone: .topLeft).title },
                       "Stuknięcie 5 palcami w lewej górnej ćwiartce")
    }

    /// Numbers follow the language: a decimal comma in German.
    func testNumbersFollowTheLanguage() {
        XCTAssertEqual(Action.delay(seconds: 0.5).title, "Wait 0.5 s")
        XCTAssertEqual(Loc.$override.withValue("de") { Action.delay(seconds: 0.5).title }, "0,5 s warten")
        XCTAssertEqual(Loc.$override.withValue("fr") { ActionCatalog.problem(in: .delay(seconds: 99)) },
                       "Attendre entre 0,1 et 30\u{a0}secondes")
    }

    /// The pickers find entries by the translated words and still by the English ones.
    func testSearchFindsTranslatedAndEnglishWords() {
        Loc.$override.withValue("de") {
            XCTAssertTrue(ActionCatalog.search("beenden").contains(.quitFrontApp))
            XCTAssertTrue(ActionCatalog.search("quit").contains(.quitFrontApp), "English still works")
            XCTAssertTrue(ActionCatalog.search("Fenster").contains(.closeFrontWindow))
            XCTAssertTrue(TriggerCatalog.search("streichen 4 oben").map(\.trigger).contains(.trackpadSwipe(fingers: 4, direction: .up)))
            XCTAssertTrue(TriggerCatalog.search("4 swipe up").map(\.trigger).contains(.trackpadSwipe(fingers: 4, direction: .up)))
        }
        Loc.$override.withValue("uk") {
            XCTAssertTrue(ActionCatalog.search("вікно").contains(.closeFrontWindow))
            XCTAssertEqual(TriggerCatalog.search("дотик 3").map(\.trigger), [.trackpadTap(fingers: 3)])
        }
        Loc.$override.withValue("pl") {
            XCTAssertTrue(TriggerCatalog.search("gładzik").count == TriggerCatalog.entries.count)
        }
    }

    /// The order of lists does not depend on the language.
    func testOrdersAreTheSameInEveryLanguage() {
        let english = TriggerCatalog.entries.map(\.trigger)
        for language in Loc.languages {
            XCTAssertEqual(Loc.$override.withValue(language) { TriggerCatalog.entries.map(\.trigger) }, english, language)
        }
        let uses = SystemGestureMap.uses(TrackpadPreferences())
        XCTAssertEqual(Loc.$override.withValue("uk") { SystemGestureMap.uses(TrackpadPreferences()) }, uses)
    }

    /// Not translated: command summaries (logs, confirmations of links and scripts).
    func testCommandSummariesStayEnglish() {
        let rule = Rule(name: "Mine", trigger: .trackpadTap(fingers: 3), actions: [.quitFrontApp])
        XCTAssertEqual(Loc.$override.withValue("de") { Command.upsertRule(rule: rule).summary },
                       "Save rule: When 3-finger tap in any app, do Quit app")
    }

    /// Default rules are named in the language of the first launch; their content is the same.
    func testDefaultRuleNamesFollowTheLanguage() {
        let english = RuleFile.defaultRules.rules
        let german = Loc.$override.withValue("de") { RuleFile.defaultRules.rules }
        XCTAssertEqual(german.map(\.name), ["App beenden", "Fenster schließen", "Fenster in die linke Hälfte",
                                            "Fenster in die rechte Hälfte", "Fenster maximieren", "Fenster zentrieren"])
        XCTAssertEqual(german.map(\.trigger), english.map(\.trigger))
        XCTAssertEqual(german.map(\.actions), english.map(\.actions))
        XCTAssertEqual(german.map(\.enabled), english.map(\.enabled))
    }

    /// Every text the core shows exists in every language: no key falls back to English by accident.
    func testEveryCoreTextIsTranslatedAtRunTime() {
        for language in Loc.languages where language != "en" {
            Loc.$override.withValue(language) {
                for kind in ActionKind.allCases {
                    let english = Loc.inEnglish { kind.title }
                    XCTAssertNotEqual(kind.title, english, "\(language): \(kind)")
                }
                for entry in TriggerCatalog.entries {
                    XCTAssertNotEqual(entry.title, Loc.inEnglish { entry.trigger.title }, "\(language): \(entry.trigger)")
                }
            }
        }
    }
}
