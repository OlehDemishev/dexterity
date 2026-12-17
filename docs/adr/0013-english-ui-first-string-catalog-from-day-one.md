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
  picker in Dexterity (replaced by the amendment of 2026-12-17 below, #51). Tests run in English whatever the Mac's language, or in a language they set.
- **Not translated:** the config and rule file formats and their values, command names and summaries,
  logs, the text of a problem report (a public GitHub issue, read by everyone who works on Dexterity),
  and names people give their rules. Default rules are named in the language of the first launch; they
  are ordinary user data after that.
- **Checked by tests.** Every key in every language, nothing empty or unfinished, the English
  placeholders and complete plural forms (`LocalizationTests`); the Kit's keys and the app's keys
  extracted by the compiler equal their catalogs (`LocalizationTests`, `scripts/tests/app_catalog_test.py`).
- **Every change ships its translations.** A feature or fix that adds or changes a text adds it in all
  supported languages in the same pull request (CLAUDE.md, Definition of done).

## Amendment, 2026-12-17: a language picker, and Russian (#51)

Requested and approved by the owner, 2026-12-17: people look for the language in Dexterity's own settings
and do not find it. This replaces "No language picker in Dexterity" above; everything else still holds.

- **Russian is the sixth translation** (`ru`), complete in all three catalogs with the four plural
  categories (one, few, many, other) and the terms macOS itself uses in Russian. A Mac in Russian shows
  Dexterity in Russian without any setting.
- **Settings → General → Language**: "Same as macOS", then every language of `Loc.languages` under its own
  name ("Deutsch", "Українська"), never translated, ordered by that name. A new language needs no code there.
- **One setting, two places.** The choice is macOS's own per-app language: the `AppleLanguages` array in
  the app's own defaults domain (app.dexterity), which System Settings → General → Language & Region →
  Applications reads and writes too. A language is written the way System Settings writes it (checked on
  macOS 27): the language with the Mac's region (`de-DE`), followed by the Mac's own list without that
  language. "Same as macOS" removes the key, as System Settings does; the global domain is only read,
  never written. One difference: System Settings also removes the key when the chosen language is the
  Mac's first one; Dexterity keeps it, so the choice just made stays on screen (the texts are the same).
  The settings window reads the value again when it opens and when Dexterity comes to the front, so a
  change made in System Settings meanwhile shows.
- **An app preference, not config.** It is not in the config folder (ADR-0004): it belongs to macOS's
  mechanism and must stay where System Settings and the launch of the app look for it. It is not a
  `Command` either (ADR-0003): only the settings window changes it, no url, http or mcp transport can.
  Debug builds share the bundle id, so they share this setting with a release, as they would in System
  Settings.
- **Restart, offered, never forced.** Texts are loaded at launch. After a change that would alter them
  (`AppLanguage.needsRestart`: the next launch's language differs from the running one, also after a
  change in System Settings or of the Mac's language), the section says so and offers "Restart Dexterity";
  the user may do it later. The restart quits the normal way (`NSApp.terminate`: engine stopped, hidutil
  remaps cleared, files saved); only on `willTerminate` a small `/bin/sh` helper starts, waits up to 30 s
  for the old process to exit, then runs `open` on the same bundle path (`AppRelaunch`; by bundle id if the app was moved meanwhile), which starts one
  copy, from the same place, with the same signature, so TCC grants (Accessibility) stay. Nothing unsaved
  is lost silently: if a rule in the Rules window has unsaved changes (a new, never saved rule included),
  or the Report a Problem window holds typed text, the restart asks first (discard and restart, show the
  rule, or cancel). A touch recording in progress is saved to the recordings folder first, a trigger
  recording ends; a crash report not yet closed is offered again after the restart, as after any quit.
- **Pure logic in DexterityCore** (`Localization/AppLanguage.swift`): choice from the stored value and back,
  regions, the launch language, whether a restart is needed, the helper's arguments. Tests pass values in
  and never touch the real defaults.
