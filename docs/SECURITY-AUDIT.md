# Security audit before the first public beta

Part of #11. Date: 2026-12-17. Base: `origin/main` at `31024a4`, branch `chore/security-audit`.
Method: the shared pre-release checklist (items 1–40, written for web apps, so many are n/a here),
then a review of the risks that matter for a non-sandboxed menu bar app with Accessibility, judged from
the code and from the signed Release build of the same day's dry run (`build/release/export/Dexterity.app`,
inspected read-only, never launched). Found problems were fixed in this branch with tests where possible.

Severity: **High** = exploitable by a remote party or a web page; **Medium** = a local program or a file
can make Dexterity do something the user did not ask for; **Low** = needs access that already gives
the same power, or is latent (the transport that could reach it does not exist yet); **Info** = hardening.

## Findings

| # | Severity | Finding | Where | Status |
|---|---|---|---|---|
| F1 | Medium | Dexterity trusts every rule in its config folder (`~/Library/Application Support/Dexterity`). The folder is watched and outside edits load at once, without asking (ADR-0004). Any program that runs as the same user, sandboxed apps excepted, can add or change a rule there, and the rule's shell commands, AppleScript or key presses then run inside Dexterity, with the permissions the user gave Dexterity (Accessibility, Apple Events), which that program may not have itself. The same holds for a rules file the user copies in from someone else. | `Kit/Sources/DexterityEngine/Core/ConfigFolderStore.swift:149` (watcher), ADR-0004 | **Accepted for betas** by the owner (2026-12-17); the README warns against rule files from untrusted people. **Planned before the first stable release**: rules that run code and were added or changed outside the app stay off until the user confirms them in the app. Needs an ADR amending ADR-0004 |
| F2 | Medium | Log lines were built as `NSLog("… \(text)")`, so text from a rules file (a bundle id, a key name, a link, an AppleScript error) became NSLog's *format*. A `%@`/`%s` in it reads random memory: a crash when the rule fires, or memory contents in the system log. | 26 calls in `Kit/Sources/DexterityEngine`, 1 in `App/Sources/Updater.swift` | **Fixed**: `dexLog(_:)` (`Kit/Sources/DexterityEngine/Core/Log.swift:7`, public, used by the app too) logs with a fixed `"%@"`; a test fails on any `NSLog`/`NSLogv` in Kit or the app outside `Log.swift` (`SecurityAttackEngineTests.testNSLogIsOnlyUsedByDexLog`) |
| F3 | Low | `activeProfile` in config.json became a path unchecked: `"../../x"` or `"/x"` read and wrote `<name>.json` outside `rules/` (defaults are written when the file is missing). | `ConfigFolderStore.swift:56`, `:68`, `:84`, `:98` | **Fixed**: `RuleFile.isValidProfileName` (`Kit/Sources/DexterityCore/Model/Config.swift:200`: not empty, no spaces at the ends, no leading dot, no `/` `\` `:` or control characters, at most 250 UTF-8 bytes so `<name>.json` fits 255). An invalid name reads the default profile's rules with a message that does not repeat the value; the name stays in config.json as written (settings saves keep it); saving rules under an invalid name is refused, never redirected. A canary file at the target is not read (test) |
| F4 | Low (latent) | `openURL` counted as "no code", but `file:` opens `.app`/`.command` files and other schemes (`ssh:`, app schemes) hand text to other programs. Through http (`run` ≤ ceiling) this would have been code execution, against ADR-0016's "http never runs code". | `Kit/Sources/DexterityCore/Model/Actions.swift:53` | **Fixed**: only `http`, `https` and `mailto` links are "no code"; anything else is `executesCode` (execute risk, "runs code" warning in the editor); the action handler opens the link trimmed exactly as it was judged (`ActionExecutor.swift:73`) |
| F5 | Low | `release.sh` built the new appcast on top of the one on gh-pages without checking it, and `generate_appcast` re-signs everything it keeps. Whoever can push to gh-pages could move a beta into the stable channel, and the next release would sign that; a deleted feed, or a folder or link in its place, would have started a new feed without the older items. | `scripts/release.sh:283-293`, `:325` | **Fixed**: the published feed must be a regular file that verifies with our key; a missing feed is accepted only while origin has no release tag (`check_feed_present`, failing closed if the tags cannot be listed). Tests: `appcast_smoke_test.sh` (tampered feed, folder, link), `release_test.sh`. **Residual**: an older feed we signed ourselves, put back on gh-pages, still verifies; the next release would then drop the items published after it. Users cannot be downgraded (Sparkle never installs an older version) and the new release is still the newest; the dropped versions just stop being offered. Needs push access to the repository |
| F6 | Low | Quitting Dexterity never stopped the engine, so `hidutil` remaps (keyboard module option `hidRemaps`) stayed active after Quit until the Mac restarted (they apply to every user and survive logout, Apple TN2450). | `App/Sources/AppModel.swift:60`, `Kit/Sources/DexterityEngine/Input/KeyEventTap.swift:134` | **Fixed** for Quit: the engine stops on `willTerminate` (delivered on the main thread, `queue: nil`), and clearing waits for `hidutil` at most 1 s so the app does not exit first; applying never waits. `Engine.stop()` does not wait on the actions queue, so Quit cannot deadlock on an action that is waiting for the main thread. After a crash or kill: **fixed** by D5 (2026-12-17, #39). hidutil now runs on a serial queue of its own (`HIDRemapController`, `Kit/Sources/DexterityEngine/Input/HIDRemaps.swift`); Quit waits for that queue at most 1 s (`Engine.stop`), applying never blocks the main thread |
| F7 | Low | A key press that matched no rule was kept out of the status only because the keyboard module passes `reportUnmatched: false`; the engine itself would have shown it. | `Kit/Sources/DexterityEngine/Core/Engine.swift:428` | **Fixed**: the engine never reports an unmatched keyboard trigger, whatever the module asks (test) |
| F8 | Info | "Turn display off" ran `pmset` through `zsh -lc`, so the user's shell profile and PATH decided which `pmset` ran. | `Kit/Sources/DexterityEngine/Actions/ActionExecutor.swift:141` | **Fixed**: `/usr/bin/pmset` directly, no shell |
| F9 | Info | gitleaks flags the Sparkle **public** key in `project.yml:23`; `.gitignore` missed `.env.*`, `*.pem`, `*.p8`, `*.keychain-db`. | `.gitleaksignore`, `.gitignore` | **Fixed** (false positive recorded; patterns added) |

Owner's decisions and recommendations that are not fixed here:

| # | What | Why it matters | Recommendation |
|---|---|---|---|
| D1 | F1 | Accepted for betas; fix before the first stable release. | Follow-up issue and an ADR amending ADR-0004: confirm in the app every rule that runs code and was added or changed outside it. |
| D2 | `listRules` (read) returns every rule with its shell commands, AppleScript and HUD text. ADR-0016 lets MCP read freely and HTTP allows reads; ADR-0033 already protects the same kind of text in unreadable rules. | Scripts can hold tokens and paths; over MCP they leave the Mac. Latent: no MCP or HTTP transport exists today. | Before MCP/HTTP ship: confirm on MCP and deny on HTTP for rule bodies that contain code or text, or return rules with script text removed. Needs an ADR. |
| D3 | HTTP may `runActions` of `run` risk and `upsertRule` of `modify` risk. A sequence of `sendShortcut` actions types arbitrary text (into Terminal, for example), which is code execution in effect. | Latent: no HTTP transport yet. | When HTTP is built: deny `runActions` on HTTP (saved rules only), or count `sendShortcut` sequences as `execute`. Needs an ADR amendment to 0016. |
| D4 | `runRule` ignored `enabled`: a switched-off rule still ran from a link (if `allowExternalRun`), MCP or CLI. | The user may switch a rule off to stop it. | **Fixed** (2026-12-23, #39, ADR-0056): on url, mcp, http and cli a switched-off rule is refused before every other check (`Engine.execute`); in the app itself it may still be run. Tests: `ApprovalEngineTests`. For D3, before HTTP ships: HTTP may use `setRuleEnabled` and `upsertRule` without a question, so it could switch a rule on first; decide whether it may. |
| D5 | `hidutil` remaps survive a crash or `kill -9` until the Mac restarts (also across logout); on the next launch they are cleared only if the config still has remaps. | A remap the user removed meanwhile keeps working until restart. | **Fixed** (2026-12-17, #39): `state/hidutil-remaps-applied.json` is written before remaps are applied (not written: not applied) and removed only after clearing succeeded (hidutil exit 0). The marker holds `kern.bootsessionuuid` (made once per boot; `kern.boottime` moves when the clock is adjusted). At start, before any module starts, a marker from this boot (also after a logout and login), or one whose boot cannot be told, clears the remaps; the keyboard module then applies the configured ones, if it is on. A marker from an earlier boot is only removed (the restart ended those remaps). Dexterity clears only if a marker exists or it applied remaps in this run, so remaps set outside Dexterity stay when it applied none (also when the marker could not be written). hidutil and the marker run on their own serial queue, never on main or the input thread; a hidutil that times out (5 s, monotonic clock) is terminated, then killed, before the next run, so a late run cannot set a mapping without a marker; `state/` is not watched. Tests: `HIDRemapTests` (with a script in place of hidutil for timeouts and exit codes), `HIDRemapEngineTests` (the real `KeyboardModule` with a fake key tap). Update (#67): hidutil keeps one mapping per keyboard service and shares it with other apps. Dexterity reads every keyboard's mapping, keeps all entries that are not its own, adds its own and clears only its own, per keyboard; a `--matching` selects exactly the keyboards it sets (read back first, else they are skipped and the menu says so). The marker lists the matching, the entries added and the registry ids (same boot only), never a name, serial number or address; each entry is removed only if still there unchanged. A key another app already maps is never replaced (menu message); unreadable mappings change nothing. A marker without a list (older versions) is only removed, hidutil is not run. A keyboard connected after the apply gets none (#103). Limit: another app may set its mapping between our read and our set (not locked). |
| D6 | Config files are read whole (`Data(contentsOf:)`) with no size limit. Nesting is limited by Foundation (tested with 200 000 levels: the file is treated as broken, no crash). | A multi-gigabyte file in the folder would use that much memory. Same-user only. | **Fixed** (2026-12-17, #39): config.json, `modules/*.json` and `rules/*.json` are read through `ConfigFolderStore.readCapped`, at most 10 MB (`maxFileSize`): the size is checked before reading and the read stops at 10 MB + 1 byte (a link to `/dev/zero` too). A bigger file is broken in the ADR-0004 sense: moved unread to `backups/broken-…` (never pruned), defaults loaded, a translated error in the menu. `hasChangedOnDisk` reads the same way. A file that grew past the cap after it was read is moved to `broken-…` before the next save instead of being copied to a prunable backup. Backups are never read. Also fixed: a broken or too-large file that cannot be moved to `backups/` was overwritten with the defaults; it is now left as it is and not saved over until it can be read. Tests: `ConfigFileSizeTests`. |
| D7 | Sparkle's `Downloader.xpc` and `Installer.xpc` ship although the app is not sandboxed. | Less code is less attack surface; Sparkle documents removing them for non-sandboxed apps. All 7 published Sparkle advisories are fixed in 2.11.0 (see item 22). | Optional: strip the XPC services in the build. |
| D8 | The Sparkle EdDSA private key exists only in the Mac Mini Keychain, without an offline backup or a rotation plan. | Losing it means users must download the next version by hand (ADR-0032). A leak lets anyone sign updates. | Owner: decide on an encrypted offline backup and write the rotation steps (item 37). |
| D9 | External review (item 40). | Self-audit does not replace it. | Before 1.0, or before MCP/HTTP transports ship. |

## Checklist (`~/Projects/SECURITY-CHECKLIST.md`)

| # | Item | Status | Where / evidence | Fixed / left |
|---|---|---|---|---|
| 1 | No secrets in the client bundle | OK | Release binary and Info.plist checked with `strings`/`plutil`: only the Sparkle public key (`project.yml:23`, `Info.plist` `SUPublicEDKey`) and the public team id | — |
| 2 | Passwords hashed | n/a | No accounts, no passwords | — |
| 3 | Sessions | n/a | No server, no sessions | — |
| 4 | Validate every input | partial | Lenient decoding with defaults (ADR-0004), unreadable rules skipped and kept (ADR-0030), crash logs cut at 2 MB (`CrashLog.swift:39`), profile names validated (F3), config files capped at 10 MB (D6) | Fixed F3, D6. Left: rules from outside the app are trusted (F1) |
| 5 | Parameterized queries | n/a | No database. Analogue checked: nothing from files is spliced into a shell; `hidutil` JSON is built from integers (`KeyCombo.swift:73`); `pmset` now without a shell (F8); shell actions run exactly what the user wrote | — |
| 6 | XSS | n/a | No web UI. Analogues: Sparkle release notes without JavaScript (`Info.plist:45`); problem-report Markdown cannot be broken by crash-log text (test) | — |
| 7 | CSRF | n/a | No web server. Analogue: the `dexterity://` scheme is not registered yet (`Info.plist:31`); its policy allows only `runRule` of rules with `allowExternalRun` (test) | — |
| 8 | HTTPS and headers | n/a | No server. The update feed must be HTTPS (`UpdateSettings.swift:102`); GitHub Pages has `https_enforced: true`, plain HTTP redirects (checked) | — |
| 9 | CORS | n/a | No server | — |
| 10 | Rate limits | n/a | No login, no server | — |
| 11 | Roles / guarded routes | OK | Transports are the roles: `Transport.decision(for:)` (`Command.swift:142`), `mayRun` (`:175`). An exhaustive test runs every `Command` case on every transport; a new case does not compile until it is added (`SecurityAuditTests`) | F4 fixed risk honesty for links |
| 12 | IDOR / tenants | n/a | One local user | — |
| 13 | File uploads | n/a | No uploads. Files read: own config folder and own crash logs, both treated as hostile (tests). Importers (ADR-0018) are not built yet | — |
| 14 | Money | n/a | Free app, no payments | — |
| 15 | Production mode | OK | Release build: hardened runtime, no `get-task-allow`, no library-validation exception; Debug-only paths are `#if DEBUG` (updater off, no login item) | — |
| 16 | Mass assignment / field leaks | partial | Commands are typed enums; status carries names and flags only (ADR-0015, 0030) | Left: `listRules` returns script text (D2) |
| 17 | Webhooks / OAuth | n/a | None | — |
| 18 | SSRF / open redirect | OK | The app fetches only the fixed feed (`UpdateSettings.swift:77`) and opens only the fixed new-issue link (`ProblemReport.swift:89`); `openURL` actions are the user's own | — |
| 19 | AI / LLM | n/a | No AI in the app. The MCP transport is not built; its policy (confirm everything but plain reads) is tested | D2, D3 before it ships |
| 20 | Encrypting sensitive fields | n/a | No credentials or tokens stored; rules are plain JSON in `~/Library` (folder `0700`) | — |
| 21 | Logs | OK | No key press, rule body or path of a key event is logged; only status lines. Log format injection fixed (F2). AppleScript errors are logged and may quote the user's own script | F2, F7 fixed |
| 22 | Dependency audit | OK | Only dependency: Sparkle `exactVersion: 2.11.0` (`project.yml:35`), the latest release. GitHub lists 7 advisories (GHSA-rw5q-p75w-q253, -gcjm-h3jh-p2vc, -3x7w-j75x-ppq5, -4v99-qgq9-6pxp, -gmj2-gq3j-vqmj, -hg88-v3cw-3qrh, -g3hp-f6mg-559v): all fixed in ≤ 2.11.0; the package-update one is also off by `SUAllowsPackageUpdates = false` | D7 optional |
| 23 | Docker images | n/a | No containers | — |
| 24 | Secrets in git history | OK | `gitleaks git --log-opts="--all" --redact`, all 20 commits on every ref incl. `gh-pages`: 1 finding, the Sparkle public key (false positive, `.gitleaksignore`); `gitleaks dir .` clean | — |
| 25 | `.gitignore` | OK | `.env`, `.env.*`, `*.p12`, `*.pem`, `*.p8`, `*.cer`, `*.mobileprovision`, `*.keychain-db`; no env-based config, so no `.env.example` | Patterns added |
| 26 | Tokens in Keychain | n/a | The app keeps no tokens; release secrets are in the Mac Mini Keychain (ADR-0028) | — |
| 27 | HTTPS only, deep links | OK | No ATS exceptions in `Info.plist`; feed HTTPS-only; no URL scheme registered yet | — |
| 28 | Permissions, no debug in Release | OK | Accessibility only, requested at runtime; `NSAppleEventsUsageDescription` set (`Info.plist:30`); entitlements: sandbox off (needed for event taps and MultitouchSupport), `automation.apple-events` only | — |
| 29 | No secrets in the binary | OK | See item 1 | — |
| 30 | DB / S3 / Redis closed | n/a | No servers; the appcast is a static file on GitHub Pages | — |
| 31 | TLS | OK | GitHub Pages certificate, `https_enforced: true`, HTTP → HTTPS 301 (checked) | — |
| 32 | Production secrets | partial | Sparkle private key and notary password in the Mac Mini Keychain; the app is signed with Apple's cloud-managed Developer ID key; CI has no secrets (ADR-0028) | Left: backup and rotation plan (D8) |
| 33 | Backups | n/a | No server data. Local config backups: 20 per file in `backups/` | — |
| 34 | Monitoring | n/a | No server; crash reports by consent (ADR-0015) | — |
| 35 | Mail (SPF/DKIM) | n/a | The app sends no mail | — |
| 36 | Server updates | n/a | No servers. CI: GitHub-hosted runner, `permissions: contents: read`, `checkout` pinned by SHA, `persist-credentials: false`, `pull_request` (not `pull_request_target`) | — |
| 37 | Incident response plan | partial | Draft below | Owner to confirm |
| 38 | GDPR / privacy | OK | Nothing is collected or sent automatically; problem reports are read by the user and opened as public GitHub issues by the user (ADR-0015, 0031). The README's Privacy section says what is kept on the Mac, what is read and what leaves it | — |
| 39 | Self-audit attack | OK | Section below; repeated by tests on every `check.sh` | — |
| 40 | External pentest | no | Not done | D9, owner |

## Self-audit attack

Everything marked *test* runs on every `./scripts/check.sh` and in CI.

**Command door** (*test*: `Kit/Tests/DexterityCoreTests/SecurityAuditTests.swift`; a command case without a sample fails the tests). Today only the UI calls
`Engine.execute` (`from: .ui` in `App/Sources/AppModel.swift`); no URL scheme, socket, HTTP or MCP listener
exists in the code or in the built app's Info.plist, so nothing outside the app can send a command or change
its rights. For the transports to come, every `Command` case (an exhaustive switch makes new cases fail to
compile until listed) was run through every transport: links may only ask `runRule`; HTTP never gets
`execute`, trigger recording, problem reports or unreadable rules and never "confirm"s (nobody to ask);
MCP needs a yes for everything but the four plain reads listed in the test (status, rules, modules, system gestures); only running or saving code is `execute`. That found F4.
Updates and the update channel are not commands (ADR-0032), so no transport can reach them. Open: D2, D3 (D4 fixed, ADR-0056).

**Hostile and changed config files** (*test*: `Kit/Tests/DexterityEngineTests/SecurityAttackEngineTests.swift`
plus the existing `ConfigFolderStoreTests`, `UnreadableRule*Tests`).
- Profile names `../../x`, an absolute path, `..`, ` work`: a canary rules file planted at the target is never read,
  nothing is written outside the config folder, the user's value survives a settings save, and saving rules under it is refused (F3).
- 200 000 levels of nesting in config.json and a rules file: no crash; both are moved to `backups/` and the defaults load.
- Files over 10 MB (sparse up to 64 GB, a link to `/dev/zero`): never read into memory, moved whole to
  `backups/broken-…`, defaults load; with `backups/` read-only the file is left as it is and never saved over (D6).
- A rules file with shell and `file:` link rules, also ones open to links (`allowExternalRun`): none runs from HTTP,
  the closed ones not from a link; ad-hoc shell, AppleScript and `file:` actions are refused on HTTP. Reverting F4
  makes this test fail (checked once).
- Unknown actions, zones, malformed app filters: the rule is skipped and never run, kept on save (existing tests, ADR-0030).
- Symlinks: writes are atomic renames, so a symlinked config file is replaced, not followed; reads follow it.
  The folder belongs to the user, so this gives no one more than they had.
- File permissions: `~/Library` is `0700`, so the config, backups and touch recordings are not readable by other users.
- Shell and AppleScript actions: they run as written, with the user's rights and Dexterity's permissions; the
  editor warns "runs code" (now also for non-web links). Nothing from a key event or a file is interpolated into them.
- Changed on disk while running: the folder is watched and reloaded without asking (ADR-0004): F1, accepted for betas.

**Keyboard privacy** (*test*). Searched every `NSLog`, `print`, `os_log`, `Logger`, file write and the status:
no unmatched key press is stored, logged or shown in any build. The key tap passes unmatched keys on and reports
nothing; trigger recording hands the combo only to the editor's callback; `lastEvent` shows only matched rules.
The engine now enforces this itself (F7). Touch recordings hold finger positions only and are written only
when the user starts one; problem reports carry only the recording's file name.

**Problem reports** (*test*: `SecurityAuditTests.testAHostileCrashLogCannotChangeTheIssuesLayout` plus the
33 existing `ProblemReportTests`). A planted `.ips` with headings, HTML, links, mentions, backticks and line
breaks in every allowed field cannot add headings or close the code blocks; links from the file are cut as
paths. Only the fields listed in `ProblemReport` are read; every string passes `ReportScrubber` (user, full
and computer names, paths, UUIDs, e-mail addresses); the link is built only from the shown text, percent-encoded,
to the fixed GitHub URL, and opens only when the user clicks.

**Updates** (*test*: `scripts/tests/appcast_smoke_test.sh`, `release_test.sh`). Feed is HTTPS and hard-coded;
`SURequireSignedFeed`, `SURequireFeedBundleIdentifier`, `SUVerifyUpdateBeforeExtraction` on, packages off,
JavaScript off, no system profile (built app's Info.plist checked). `release.sh`: no secret ever appears in
arguments or output (Keychain account names and a notary profile only); builds only a clean commit that is on
`origin/main`, so a hostile branch name never reaches a command; the tag comes from a validated `x.y.z`;
hostile appcast versions that are not numbers stop the release; the new item's channel, URL, size and
signature are checked before publishing; stable needs a person typing the version. F5 fixed the gaps around the
published feed (tampered, missing, not a file); an older feed we signed remains a residual risk. `KEY_ARGS` is
never empty (`set_key_args` sets it or fails), so `set -u` cannot trip on it.
Temp files: everything goes to `build/release`, wiped at start.

**The built app** (read-only). `codesign -dvvv`: Developer ID of team 365835Q3S6, hardened runtime
(`flags=0x10000(runtime)`), secure timestamp on the app, Sparkle.framework, Autoupdate, Updater.app and both
XPC services; entitlements only `app-sandbox=false` and `automation.apple-events`; no `get-task-allow`, no
`disable-library-validation`, no `allow-dyld-environment-variables`. `codesign --verify --deep --strict`
passes. `spctl` rejects it as "Unnotarized Developer ID", as expected for a dry run (the real release
notarizes, staples and checks `spctl` before publishing). No debug strings or dev URLs found.

**Private framework, synthetic events, event tap.** MultitouchSupport is opened by absolute path under
`/System/Library/PrivateFrameworks` (SIP-protected, passes library validation), symbols checked for nil.
Posted key events carry `syntheticEventMarker`, so the tap ignores them. The tap callback never blocks
(atomic snapshots, actions queued); if the input thread stalls, macOS disables the tap and keys flow normally,
so the keyboard cannot be locked. Note: a rule bound to a plain key swallows that key everywhere it applies
(the editor warns). `hidutil` remaps: F6, D5 (*test*: a "crash" after applying is cleared at the next start,
a marker from another boot is not, no marker and nothing applied means no hidutil run, nothing waits on main).

**Secrets and dependencies.** Item 24 and item 22.

## Incident response (draft for the owner)

- **Sparkle private key leaked or lost**: stop releasing; generate a new key on the Mac Mini; ship the next
  version as a Developer ID-signed, notarized disk image that users install by hand (a key change cannot go
  through Sparkle with `SUVerifyUpdateBeforeExtraction`, ADR-0032); announce it in the README and a pinned issue.
- **GitHub account or gh-pages compromised**: revoke tokens and sessions, check `gh-pages` history; the app
  refuses unsigned or tampered feeds, and `release.sh` now refuses to build on a tampered one.
- **Apple account or Developer ID compromised**: ask Apple to revoke the certificate; publish a notice.
- **Vulnerability report**: handle privately (GitHub security advisories), fix, release a beta, then disclose.

## Fan helper, self-review of 2026-12-30 (ADR-0065, before any use)

Read: the daemon, the XPC contract, the engine, the journal and the actuator, all copied from MacFanOverride. Nothing was installed
or run; no fan was written.

| Point | Result |
|---|---|
| What crosses the XPC border | OK: five calls; requests at most 1024 bytes of JSON; no path, command or key name |
| Who may call | Fixed here: team and identifier were checked, the hardened runtime was not; the daemon now reads the caller's flags. The read is by process id, so it is a second check, not the proof of identity |
| Values | OK: the engine and the actuator both refuse a speed outside the firmware's minimum and maximum |
| Back to macOS | OK in tests with fakes: lease of 8 s, lost connection, sleep, user switch, signals, watchdog, journal before the first write |
| Other fan apps | Fixed here: MacFanOverride was not counted as one |
| Second power | Removed here: Low Power Mode (`pmset`), ADR-0065 point 10 |
| Journal | OK: a root-only folder, ownership and type checked before reading |
| Open | Signing, registration and release checks do not exist yet. Force quit, sleep, update and quit at full speed need a real Mac |

Second reading before the merge (2026-12-30, all five files again): nothing new to fix. One weak spot of the original stays: with a
journal it cannot decode the helper exits at start instead of handing the fans back, and only a restart of the Mac would end a manual
mode. The write is atomic and synced and the folder is root-only, so this needs a damaged disk. Closed with fan control (2026-12-30):
a journal that cannot be read now hands every fan back before anything else, unless another fan app runs.

Fan control in the app (2026-12-30): the app bundle carries the helper and registers it only after the user's switch; the commands are
the app's windows' only; no profile is stored, so after a start macOS has the fans; any answer that is not "still held" ends the control
and it is not taken again. Release checks verify the helper's signature.

## The doors and tools added for 1.0, review of 2027-01-01

Read: the `dex` socket, the HTTP door, the MCP server and its question, the importers, clipboard history, screen capture and
the utility windows, against the same checklist. No server, account, database or payment exists, so those points stay
not applicable.

| Door | Result |
|---|---|
| `dex` socket | OK: 0600, peer's user checked, one request of at most 4 KB, 2 s to send it, four fixed verbs, only rules that allow outside runs |
| HTTP door | OK: off by default, 127.0.0.1 only, a 256-bit token in a 0600 file compared in constant time, any `Origin` and a foreign `Host` refused (DNS rebinding), 8 KB, 8 connections, 5 s, no CORS; rules that run code never run |
| MCP for agents | OK: the same socket; whatever runs or changes is asked of the user, no default button, 60 s without an answer is a no |
| Importers | Fixed: a file whose size could not be told was read whole. 10 MB, 2000 entries, nothing approved by an import, no rule that outside programs may run |
| Clipboard history | OK: off by default, memory only, marked (concealed, transient, generated) data is not read, never logged |
| Screen capture, recording | OK: macOS's permission at first use; only rules start it, and what was captured stays on this Mac |
| New utility actions | Fixed: "cut" and "paste" in Finder press keys and now wait for approval like "Send shortcut" |
| Uninstaller, Cleaner | OK: to the Trash only, after a click; Apple's and Dexterity's entries are never offered |
| Ports, Homebrew | OK: only the user's own processes, SIGTERM after a question, the process' start time checked; package names that could be options are never passed to `brew` |
| Logs | OK: none of the new code logs |

Open, unchanged: an outside penetration test is not planned; release signing checks run only at release time.
