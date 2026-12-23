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
        "pl": ["one", "few", "many", "other"],
        "ru": ["one", "few", "many", "other"]
    ]

    static func strings(_ url: URL) throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: url)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["sourceLanguage"] as? String, "en", url.lastPathComponent)
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]])
    }
}

/// `%@`, `%lld`, `%1$@`, `%.2f` → (position, kind). `%%` is not a placeholder. The kind keeps the length
/// and the conversion exactly ("lld", "d", "x", "c", "f", "object"): `%d` where English has `%lld` truncates
/// a 64-bit value, `%c` prints a character (#42 review). Precision and flags may differ between languages.
enum Placeholders {
    struct Placeholder: Hashable, CustomStringConvertible {
        var position: Int
        var kind: String
        var description: String { "\(position):\(kind)" }
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"%(?:(\d+)\$)?[-+ 0#]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfFeEgGcCsSp%])"#)

    private static func matches(_ text: String) -> [(position: Int?, kind: String)] {
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { match in
            let conversion = String(text[Range(match.range(at: 3), in: text)!])
            if conversion == "%" { return nil }
            let length = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
            let position = Range(match.range(at: 1), in: text).map { Int(text[$0])! }
            return (position, conversion == "@" ? "object" : length + conversion)
        }
    }

    static func parse(_ text: String) -> [Placeholder] {
        var result: [Placeholder] = []
        var next = 1
        for match in matches(text) {
            let position = match.position ?? next
            next = position + 1
            result.append(Placeholder(position: position, kind: match.kind))
        }
        return result.sorted { $0.position < $1.position }
    }

    /// `%1$@ %@`: positional and plain placeholders in one text, undefined for `String(format:)`.
    static func mixesPositions(_ text: String) -> Bool {
        let found = matches(text)
        return found.contains { $0.position != nil } && found.contains { $0.position == nil }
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
                    XCTAssertFalse(Placeholders.mixesPositions(form), "\(key): mixes %1$@ and %@")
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
                        XCTAssertFalse(Placeholders.mixesPositions(value), "\(where_): mixes %1$@ and %@ in “\(value)”")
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

    /// Every plural text, in every language, at run time: for counts that fall in each of the language's
    /// categories, `Loc` gives exactly the catalog's form for that category (#42 review). Catches a
    /// stringsdict the system does not read (wrong value type, a missing category) for every key, not just
    /// the few that `testPluralForms` spells out.
    func testEveryPluralKeyInEveryLanguageAtRunTime() throws {
        // CLDR categories of whole numbers: fr/es 1000000 is "many"; uk/ru/pl 21 is "one"/"many".
        let counts: [String: [Int: String]] = [
            "en": [1: "one", 2: "other", 5: "other", 21: "other"],
            "de": [1: "one", 2: "other", 5: "other", 21: "other"],
            "fr": [0: "one", 1: "one", 2: "other", 21: "other", 1_000_000: "many"],
            "es": [1: "one", 2: "other", 21: "other", 1_000_000: "many"],
            "uk": [1: "one", 21: "one", 2: "few", 22: "few", 5: "many", 11: "many", 12: "many"],
            "pl": [1: "one", 2: "few", 22: "few", 5: "many", 12: "many", 21: "many"],
            "ru": [1: "one", 21: "one", 2: "few", 22: "few", 5: "many", 11: "many", 12: "many"]
        ]
        XCTAssertEqual(Set(counts.keys), Set(Loc.languages))
        var checked = 0
        for (key, entry) in try Catalogs.strings(Catalogs.kit) {
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            for language in Loc.languages {
                guard let plural = ((localizations[language] as? [String: Any])?["variations"] as? [String: Any])?["plural"]
                        as? [String: [String: Any]] else { continue }
                for (count, category) in counts[language]! {
                    let form = try XCTUnwrap((plural[category]?["stringUnit"] as? [String: Any])?["value"] as? String,
                                             "“\(key)” [\(language)] has no \(category)")
                    let locale = Locale(identifier: language)
                    let expected = String(format: form, locale: locale, count)
                    let actual = String(format: Loc.lookup(key, language: language), locale: locale, count)
                    XCTAssertEqual(actual, expected, "“\(key)” [\(language)] with \(count) (\(category))")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 14 * 6 * 4, "every plural key in every language was checked")
    }

    /// The placeholder parser itself.
    func testPlaceholderParser() {
        XCTAssertEqual(Placeholders.parse("When %1$@ in %2$@, do %3$@").map(\.description), ["1:object", "2:object", "3:object"])
        XCTAssertEqual(Placeholders.parse("%2$@ und %1$@").map(\.description), ["1:object", "2:object"])
        XCTAssertEqual(Placeholders.parse("%lld of %lld on").map(\.description), ["1:lld", "2:lld"])
        XCTAssertEqual(Placeholders.parse("Max: %.2f s, 100%%").map(\.description), ["1:f"])
        XCTAssertEqual(Placeholders.parse("%.3f"), Placeholders.parse("%.2f"), "precision may differ")
        XCTAssertNotEqual(Placeholders.parse("%@ %lld"), Placeholders.parse("%lld %@"))
        XCTAssertNotEqual(Placeholders.parse("%d"), Placeholders.parse("%lld"))
        XCTAssertNotEqual(Placeholders.parse("%c"), Placeholders.parse("%lld"))
        XCTAssertNotEqual(Placeholders.parse("%llx"), Placeholders.parse("%lld"))
        XCTAssertTrue(Placeholders.mixesPositions("%1$@ %@"))
        XCTAssertFalse(Placeholders.mixesPositions("%2$@ %1$@, 100%%"))
        XCTAssertFalse(Placeholders.mixesPositions("%@ and %lld"))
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
        XCTAssertEqual(sentence("ru"), "Касание 4 пальцами в любом приложении, кроме Finder или x: Завершить приложение, затем Открыть Finder")
    }

    /// The sentence's pieces mark the three values, so the editor can set them in bold in any order.
    /// A rule without actions (only reachable through a hand-edited file) must not crash the sentence.
    func testThenOfNoActions() {
        XCTAssertEqual(RuleSentence.then([]), "")
        XCTAssertEqual(RuleSentence.then(["Quit app"]), "Quit app")
        XCTAssertEqual(RuleSentence.then(["Quit app", "Open Mail"]), "Quit app, then Open Mail")
    }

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
            "es": "macOS usa este gesto para «Mission Control». Ocurren ambas cosas: se abre Mission Control, y se ejecuta esta regla.",
            "ru": "Этот жест уже использует macOS: «Mission Control». Произойдет и то, и другое: откроется Mission Control, и сработает это правило."
        ]
        for (language, text) in expected {
            XCTAssertEqual(Loc.$override.withValue(language) { warning.message }, text, language)
        }
        XCTAssertEqual(Loc.$override.withValue("de") { RuleWarning.sameTrigger(ruleID: UUID(), ruleName: "Mein").message },
                       "„Mein“ hat denselben Auslöser in denselben Apps. Nur eine der Regeln wird ausgeführt.")
    }

    /// Plural forms pick the right word for 1, 2–4 and 5 in Ukrainian, Russian and Polish.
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
        XCTAssertEqual(notice(1, "ru"), "За 1 секунду ничего не записано. Попробуйте еще раз.")
        XCTAssertEqual(notice(3, "ru"), "За 3 секунды ничего не записано. Попробуйте еще раз.")
        XCTAssertEqual(notice(10, "ru"), "За 10 секунд ничего не записано. Попробуйте еще раз.")
        XCTAssertEqual(notice(21, "ru"), "За 21 секунду ничего не записано. Попробуйте еще раз.")
        XCTAssertEqual(notice(1, "pl"), "Przez 1 sekundę nic nie nagrano. Spróbuj ponownie.")
        XCTAssertEqual(notice(4, "pl"), "Przez 4 sekundy nic nie nagrano. Spróbuj ponownie.")
        XCTAssertEqual(notice(10, "pl"), "Przez 10 sekund nic nie nagrano. Spróbuj ponownie.")
        XCTAssertEqual(notice(10, "de"), "Innerhalb von 10 Sekunden wurde nichts aufgenommen. Erneut versuchen.")

        let pinch = Trigger.trackpadPinch(fingers: 2, direction: .inward)
        XCTAssertEqual(Loc.$override.withValue("uk") { pinch.title }, "Зведення 2 пальців")
        XCTAssertEqual(Loc.$override.withValue("pl") { pinch.title }, "Zsunięcie 2 palców")
        XCTAssertEqual(Loc.$override.withValue("ru") { pinch.title }, "Сведение 2 пальцев")
        XCTAssertEqual(Loc.$override.withValue("ru") { Trigger.trackpadTap(fingers: 1).title }, "Касание 1 пальцем")
        XCTAssertEqual(Loc.$override.withValue("ru") { Trigger.trackpadSwipe(fingers: 3, direction: .up).title },
                       "Смахивание вверх 3 пальцами")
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

    /// Lists and numbers follow the app's language, never the Mac's: a Russian Mac runs Dexterity in English
    /// and must not get "A и B" (#42 review).
    func testListsAndNumbersFollowTheAppLanguage() {
        let items = ["Mission Control", "App Exposé"]
        XCTAssertEqual(Loc.list(items), "Mission Control and App Exposé")
        XCTAssertEqual(Loc.list(["A", "B", "C"]), "A, B, and C")
        let expected = ["de": "Mission Control und App Exposé", "fr": "Mission Control et App Exposé",
                        "uk": "Mission Control і App Exposé", "pl": "Mission Control i App Exposé",
                        "es": "Mission Control y App Exposé", "ru": "Mission Control и App Exposé"]
        for (language, text) in expected {
            XCTAssertEqual(Loc.$override.withValue(language) { Loc.list(items) }, text, language)
        }
        XCTAssertEqual(Loc.list([]), "")
        XCTAssertEqual(Loc.list(["Accessibility"]), "Accessibility")
        XCTAssertEqual(Loc.integer(12345), "12,345")
        XCTAssertEqual(Loc.$override.withValue("de") { Loc.integer(12345) }, "12.345")
        XCTAssertEqual(Loc.locale.identifier, "en")
        XCTAssertEqual(Loc.$override.withValue("uk") { Loc.locale.identifier }, "uk")
    }

    /// The pickers find entries by the translated words and still by the English ones.
    func testSearchFindsTranslatedAndEnglishWords() {
        let tapsBeside3: [Trigger] = [.trackpadTipTap(resting: 3, side: .left), .trackpadTipTap(resting: 3, side: .right)]
        Loc.$override.withValue("de") {
            XCTAssertTrue(ActionCatalog.search("beenden").contains(.quitFrontApp))
            XCTAssertTrue(ActionCatalog.search("quit").contains(.quitFrontApp), "English still works")
            XCTAssertTrue(ActionCatalog.search("Fenster").contains(.closeFrontWindow))
            XCTAssertTrue(TriggerCatalog.search("streichen 4 oben").map(\.trigger).contains(.trackpadSwipe(fingers: 4, direction: .up)))
            XCTAssertTrue(TriggerCatalog.search("4 swipe up").map(\.trigger).contains(.trackpadSwipe(fingers: 4, direction: .up)))
        }
        // The English titles are searchable too, in every language: "pinch in", "3-finger" (#42 review).
        for language in Loc.languages {
            Loc.$override.withValue(language) {
                let pinchIn = TriggerCatalog.search("pinch in").map(\.trigger)
                XCTAssertTrue(pinchIn.contains(.trackpadPinch(fingers: 2, direction: .inward)), "\(language): pinch in")
                let pinchOut = TriggerCatalog.search("pinch out").map(\.trigger)
                XCTAssertTrue(pinchOut.contains(.trackpadPinch(fingers: 2, direction: .outward)), "\(language): pinch out")
                // And the taps beside 3 resting fingers (#57): their titles hold "tap", "3" and "fingers" too.
                XCTAssertEqual(TriggerCatalog.search("3-finger tap").map(\.trigger), [.trackpadTap(fingers: 3)] + tapsBeside3, "\(language): 3-finger tap")
                XCTAssertEqual(Loc.inEnglish { TriggerCatalog.search("pinch in") }.map(\.trigger), pinchIn,
                               "\(language): the same English query finds the same triggers")
            }
        }
        Loc.$override.withValue("uk") {
            XCTAssertTrue(ActionCatalog.search("вікно").contains(.closeFrontWindow))
            XCTAssertEqual(TriggerCatalog.search("дотик 3").map(\.trigger), [.trackpadTap(fingers: 3)] + tapsBeside3)
        }
        Loc.$override.withValue("ru") {
            XCTAssertTrue(ActionCatalog.search("окно").contains(.closeFrontWindow))
            XCTAssertEqual(TriggerCatalog.search("касание 3").map(\.trigger), [.trackpadTap(fingers: 3)] + tapsBeside3)
        }
        Loc.$override.withValue("pl") {
            // Every trackpad trigger; the keyboard ones (#106, #109) are about keys, not the trackpad.
            XCTAssertEqual(TriggerCatalog.search("gładzik").count,
                           TriggerCatalog.entries.filter { $0.trigger.sourceModuleID == "trackpad" }.count)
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
        XCTAssertEqual(german.map(\.name), ["App beenden", "Fenster schließen", "Helligkeit ändern",
                                            "Lautstärke ändern", "Lautstärke mit 3 Fingern drehen",
                                            "Fenster wechseln durch Schieben mit 5 Fingern nach links und rechts",
                                            "Mittelklick durch Tippen mit 3 Fingern",
                                            "Mittelklick durch Klick mit 3 Fingern", "Fenster in die linke Hälfte",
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
