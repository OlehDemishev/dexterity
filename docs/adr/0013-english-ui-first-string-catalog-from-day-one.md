# 0013. English UI first, string catalog from day one

Status: Accepted, 2026-12-16

## Context

Translations are cheap only if strings were never hard-coded.

## Decision

English is the source language. Localizable.xcstrings exists from the first commit. 5–6 major languages follow after 1.0, contributed through the catalog.

## Consequences

No code changes are needed to add a language.

## Amendment, 2026-12-17: five languages now, not after 1.0 (#41)

Requested by the owner, 2026-12-17. The app ships in English, German, French, Ukrainian, Polish and
Spanish now, during the beta. English stays the source language; everything else above still holds.

- **Two catalogs plus one.** `Kit/Sources/DexterityCore/Resources/Localizable.xcstrings` holds the texts the
  core and the engine produce (triggers, actions, the rule sentence, warnings, errors), read through `Loc`
  (`DexterityCore/Localization/Loc.swift`), so DexterityCore stays free of AppKit and SwiftUI.
  `App/Resources/Localizable.xcstrings` holds the SwiftUI texts, `App/Resources/InfoPlist.xcstrings` the
  permission prompt. The key is the English text; every key has a comment for translators.
- **The Kit ships compiled files.** `swift build` compiles a string catalog only in some toolchains (Xcode
  16.4 and 26.3 just copy it, so the Kit would have no translations on CI or for some contributors). The
  Kit's target therefore excludes its catalog and uses `Resources/<lang>.lproj` (Localizable.strings and
  .stringsdict), written from the catalog by `make strings` (`scripts/strings.py`, Python standard library
  only, so the result does not depend on Xcode). The catalog stays the only file people edit;
  `check.sh` fails when the .lproj folders do not match it. The app's catalogs are compiled by Xcode's
  build system, which does that in every supported version.
- **Whole sentences.** A sentence is one key with positional placeholders (`%1$@`), never glued words,
  so each language can order it; counts use plural variations (one/few/many/other where the language has
  them).
- **The Mac decides the language.** Both catalogs follow the language macOS picks for the app (System
  Settings → General → Language & Region, also per app); anything else falls back to English. No language
  picker in Dexterity. Tests run in English whatever the Mac's language, or in a language they set.
- **Not translated:** the config and rule file formats and their values, command names and summaries,
  logs, the text of a problem report (a public GitHub issue, read by everyone who works on Dexterity),
  and names people give their rules. Default rules are named in the language of the first launch; they
  are ordinary user data after that.
- **Checked by tests.** Every key in every language, nothing empty or unfinished, the English
  placeholders and complete plural forms (`LocalizationTests`); the Kit's keys and the app's keys
  extracted by the compiler equal their catalogs (`LocalizationTests`, `scripts/tests/app_catalog_test.py`).
- **Every change ships its translations.** A feature or fix that adds or changes a text adds it in all
  supported languages in the same pull request (CLAUDE.md, Definition of done).
