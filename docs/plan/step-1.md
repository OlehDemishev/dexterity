# Step 1 — Foundation: issues

Create these as GitHub issues (milestone "Step 1 — Foundation", label `step-1`). "Needs" = blocked by.
Every issue: acceptance criteria below + the Definition of done in `CLAUDE.md`.

## 1. Make it build

The skeleton was written without a compiler.
- [ ] `./scripts/check.sh` green locally on the Mac Mini; CI green on GitHub.
- [ ] No behaviour changes beyond what compiling requires; list every non-trivial fix in the PR.

## 2. First run on real hardware (needs 1)

- [ ] App launches from `make run`, shows the menu bar icon, asks for Accessibility once.
- [ ] Oleh confirms: device count is right; a 4-finger tap quits the front app (not Finder, not Dexterity);
      ⌃⌥← / ⌃⌥→ / ⌃⌥↩ / ⌃⌥C move the front window; Pause stops everything.
- [ ] Y axis checked with a 3-finger swipe up/down rule; `invertY` default fixed if needed.
- [ ] Accessibility survives a rebuild (signing with the team certificate works).

## 3. Engine tests (needs 1)

- [ ] New test target `DexterityEngineTests` in `Kit/Package.swift`.
- [ ] `ConfigFolderStore`: first run writes defaults; broken file moved to backups and replaced; backups pruned;
      lenient decoding; outside edit triggers reload (temp directory).
- [ ] `Engine.execute`: every command's result, transport policy end to end (URL may only run rules with
      `allowExternalRun`), rules saved and index rebuilt. Make modules injectable for tests if needed.

## 4. Touch fixtures from real fingers (needs 2)

- [ ] Oleh records ≥ 20 sessions of each default gesture and of "noise" (scrolling, resting fingers) via
      "Record touches"; set `expected` in each header (null for noise).
- [ ] All fixtures pass; thresholds tuned on them; the synthetic example is removed.
- [ ] A short "How to record a gesture for a bug report" section in README.

## 5. Trigger recording (needs 1) — label `compete` not required

- [ ] New command(s) to put the engine in "record next trigger" mode: the next recognized gesture or key combo
      is returned to the caller instead of firing a rule. Risk `modify`; policy tests.
- [ ] Works for all trigger types that exist today; times out after 10 s.

## 6. Rule editor as a sentence (needs 5)

- [ ] "When [trigger] in [apps] do [actions]" rows; add, edit, duplicate, delete, enable (ADR-0017).
- [ ] Trigger: pick from a searchable list or record (issue 5).
- [ ] Apps: pick installed apps for "only in" / "except" (shows names and icons, stores bundle IDs).
- [ ] Actions: searchable list, parameters inline, reorder, "Show JSON" per rule.
- [ ] Every change goes through `Command`s; nothing writes files directly.

## 7. System gesture conflicts (needs 1)

- [ ] Read the trackpad preferences (`com.apple.AppleMultitouchTrackpad` and the Bluetooth trackpad domain)
      and map system gestures to our triggers.
- [ ] Rule editor shows a warning on conflicting rules with a button to open Trackpad settings.

## 8. Launch at login (needs 1)

- [ ] `SMAppService.mainApp` toggle in Settings; default on after first successful setup.

## 9. Sparkle updates (needs 1)

- [ ] Sparkle 2 as a package dependency in `project.yml`; "Check for Updates…" in the menu.
- [ ] Two channels (stable, beta) and a Settings switch; appcasts on GitHub Pages.
- [ ] EdDSA private key only in the Mac Mini Keychain; `scripts/release.sh` signs updates and updates the
      right appcast; `SUPublicEDKey` in Info.plist (ADR-0014, 0028).

## 10. Crash reports by consent (needs 1)

- [ ] Detect a crash on the previous run, show exactly what would be sent (version, macOS, modules,
      stack), and on "Send" open a prefilled GitHub issue. Nothing is sent automatically (ADR-0015).
- [ ] "Report a problem…" menu item with the same content plus optional touch recording.

## 11. First public beta (needs 2, 4, 6, 9)

- [ ] User README: what it does, install, permissions explained, privacy, how to report a bug.
- [ ] `./scripts/release.sh beta` produces a notarized build that opens without Gatekeeper warnings on a
      clean Mac (Oleh checks on the MacBook Air).
