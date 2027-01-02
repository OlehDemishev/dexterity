# Status

<!-- summary:start -->
**Stage:** step 6 (utilities) is built; the agent's part of step 7 (security pass, README) is done
**Updated:** 2027-01-02

**Now:**
- utilities, Finder actions, radial menu and switcher pictures are merged; drawn off screen, not yet tried on screen
- LG brightness: the slider changes it (Oleh, 2027-01-02); DDC does not answer on this connection (ADR-0076). Closed

**Next:**
- fixes from Oleh's hand check
- ADR-0066 point 6 (quit apps with no windows) and ADR-0067 point 7 (per mouse): each needs a trial first
- 1.0: website, Homebrew cask, trademark check, stable release (Oleh)

**Needs Oleh:**
- hand check, new: each window of General → Utilities; Finder ⌘X/⌘V; radial menu; pictures in ⌥Tab; screen corners' delay
- hand check, older: fans (yes to install the helper), windows and the mouse, Scale steps, system-event rules, import,
  `dex` and an AI agent, mute microphone and clean link, F1 to F12 on the Air (PR 162)
<!-- summary:end -->

## 2027-01-02 — AppCheck leaves no preference files (branch `fix/appcheck-defaults`)

Done: AppCheck's defaults are files in the temporary folder; before, each run left files in `~/Library/Preferences`.
Checked: 238 such files before and after a full run and a render; GitHub CI on the head commit.
Left: the 238 files already there; deleting them needs Oleh's yes. The LG: Oleh says the slider does change its
brightness (backlight or software dimming not known) and wants no more time spent on it.

## 2027-01-02 — Keys swallowed right after start (#203, branch `fix/start-swallows-keys`)

Done: the second shaky test of #203 was an engine fault. At start, while it looked for a Command key an earlier run left down,
Dexterity swallowed typed keys even with nothing to clear. It now swallows only when the marker is there.
Checked: a new test in `SwitchAppsEngineTests`; GitHub CI on the head commit.
Left: nothing of #203. #127 needs only the try with a Bluetooth keyboard (the fix and its tests are in main since 2026-12-30).

## 2027-01-02 — DDC on the LG, and the new windows drawn off screen (branch `fix/ddc-lg`)

Done: DDC was probed on the owner's Mac mini with reads only: the LG answers its EDID but nothing on the DDC/CI address, so
brightness over DDC cannot work on this connection (ADR-0076); the slide says brightness cannot be changed, or uses
BetterDisplay while it runs. A request is now written twice, asked up to three times, and the LG reply variant is read.
`AppCheck --render DIR utilities` draws every utility window and the radial menu. Fixed from the pictures: radial menu
buttons overlapped; the Shelf lost the end of a long file name; the utilities in General did not look clickable; Homebrew
shows the newest installed version before the arrow.
Checked: GitHub CI on the head commit; pictures in en, de, ru, light and dark; `DDCPacketTests`.
Left: nothing was seen on the real screen; no set command was ever sent to the monitor.

## 2027-01-02 — Where the checks of PR 248 to 258 ran (branch `docs/step6-landed`)

Done: all eleven merged, each after a green full check of its head commit.
Checked: GitHub CI for every head but one. PR 253 (brightness over DDC, commit 29472f9) ran on the Mac mini with
`./scripts/check.sh`, all passed: GitHub gave its run no macOS runner twice, and the one run that did start failed only in the
app switcher test fixed in PR 258.
Left: the runners' shortage is GitHub's; nothing to do in the repository.

## 2027-01-01 — A shaky app switcher test (#203, branch `fix/open-points`)

Done: the two Secure Input / close tests of `AppSwitcherAbandonTests` wait for the first Tab instead of sleeping 0.2 s; the
assertions are the same. One of them failed on a loaded GitHub runner (DDC branch), where no Tab had been posted yet.
Checked: `swift test --filter AppSwitcherAbandonTests`; GitHub CI on the head commit. Two CI runs got no macOS runner from
GitHub and were started again on the same commits.
Left: #203 stays open for its second test.

## 2027-01-01 — Security pass over the new doors (step 7, branch `fix/open-points`)

Done: `docs/SECURITY-AUDIT.md`, section of 2027-01-01. Fixed: rules that cut or paste in Finder wait for approval; an import
never reads a file whose size it cannot tell.
Checked: `./scripts/check.sh` on the head commit.
Left: nothing of step 7 beyond this and the README; website, Homebrew cask, trademark check and the stable release are Oleh's.

## 2027-01-01 — Open points of ADR-0066 and ADR-0067 (branch `fix/open-points`)

Done: the resting time of screen corners and edges can be 0.2, 0.4, 0.6 or 1 s (section Mouse). The Sendable warning of the
snippets panel is gone.
Checked: `./scripts/check.sh` on the head commit; `ScreenEdgeTests`.
Left, and why: quitting apps on their last window (ADR-0066 point 6) needs a trial on a real Mac first, a window on another
Space must not look closed. Per mouse settings (ADR-0067 point 7) need a trial that tells a device reliably. #203: the second
shaky test has not failed again since it says what the engine saw, so there is nothing to fix yet; it stays open.

## 2027-01-01 — Pictures of windows in the switcher (ADR-0066, branch `feat/switcher-pictures-main`)

Done: Windows → “Pictures of the windows”: the window switcher draws each window. Screen Recording is asked when it is
switched on; pictures live only while the panel is open. Written by an earlier session, brought in here.
Checked: `./scripts/check.sh` on the head commit (no test takes a picture).
Left: never tried on screen: permission, the pictures, speed with many windows.

## 2027-01-01 — Radial menu (step 6, branch `feat/radial-menu-main`)

Done: module “Radial menu” (off by default), System → Radial menu: up to eight rules in a circle at the pointer, opened by a
rule with “Show the radial menu”. A choice runs like any rule (approval included). Written by an earlier session, brought in here.
Checked: `./scripts/check.sh` on the head commit; `RadialMenuEngineTests`.
Left: never tried on screen: the circle's look, Escape, a click outside, focus going back to the app.

## 2027-01-01 — Command Bar (step 6, branch `feat/command-bar`)

Done: a window with one field for saved rules (run by name), utilities and apps; arrows and Return. A rule can open it
(bind it to a shortcut). Written here: Vorssaint's is tied to its own feature catalogue.
Checked: `./scripts/check.sh` on the head commit; `CommandBarSearchTests`.
Left: the window was not seen on screen; that the field takes the keyboard without bringing Dexterity forward needs a try.

## 2027-01-01 — Finder shortcuts (step 6, branch `feat/finder-shortcuts`)

Done: three system actions for rules: cut files in Finder, paste (moves what was cut), a new text file in the Finder folder.
Bind the first two to ⌘X and ⌘V for the app Finder; in a text field and in other apps the key does what it always does.
Written here: Vorssaint's needs its own key tap, which ADR-0068 leaves out.
Checked: `./scripts/check.sh` on the head commit; `FinderShortcutsTests`. Finder was not touched.
Left: never tried in Finder (the text-field check, macOS's question about Automation).

## 2027-01-01 — Brightness over DDC (step 6, branch `feat/ddc-into-main`)

Done: ADR-0076. The brightness slide now reaches a monitor over DDC when macOS cannot change it and BetterDisplay is not running. Only with one such monitor.
Checked: `./scripts/check.sh` on the head commit; `DDCPacketTests` (bytes and checksums). Nothing was sent to a monitor.
Left: never tried on the LG: quit BetterDisplay, slide on the edge, watch the monitor.

## 2027-01-01 — Homebrew manager (step 6, branch `feat/homebrew`)

Done: a utility window “Homebrew” (ADR-0075): installed formulae and casks with what can be upgraded, check for updates,
upgrade one or all, uninstall after a question. One command at a time; names that could be options are never passed on.
Written here: Vorssaint's manager is a far larger thing of its own.
Checked: `./scripts/check.sh` on the head commit; `BrewPackagesTests`. `brew` was not run.
Left: never tried with the real Homebrew; a cask that asks for an administrator's password fails and says so.

## 2027-01-01 — Cleaner (step 6, branch `feat/cleaner`)

Done: a utility window “Cleaner” (ADR-0075): caches, logs and Xcode build files of the user, largest first, nothing chosen
beforehand; what is chosen goes to the Trash. Apple's entries and Dexterity's are left alone. Written here: Vorssaint's cleaner
is tied to its scheduler and does far more.
Checked: `./scripts/check.sh` on the head commit; `CleanerPlacesTests`. Nothing of this Mac was moved.
Left: never run on a real home folder.

## 2027-01-01 — Uninstaller (step 6, branch `feat/app-uninstaller`)

Done: a utility window “Uninstaller” (ADR-0075): an app of /Applications or ~/Applications with what of `~/Library` is named
after it. Entries named by the app's identifier are chosen, look-alikes are not. Everything goes to the Trash, nothing is
deleted; Apple's apps and Dexterity are never offered. The matching is adapted and narrowed from Vorssaint.
Checked: `./scripts/check.sh` on the head commit; `AppLeftoversTests`, an app check with fakes. Nothing was removed.
Left: never run on a real app; files outside the user's Library (system-wide helpers) are not looked for.

## 2027-01-01 — Listening ports (step 6, branch `feat/port-manager`)

Done: a utility window “Ports” (ADR-0075): the TCP and UDP ports the user's own programs wait on, search, open in the browser,
ask a program to quit (after a question; never by force). The reading of `lsof` is taken from Vorssaint.
Checked: `./scripts/check.sh` on the head commit; `PortListTests`. No real program was stopped.
Left: the window was not seen on screen.

## 2027-01-01 — Shelf and Scratchpad (branch `feat/shelf-scratchpad`)

Done: two more utility panels (ADR-0075). Shelf: files dropped on it are kept as references, dragged out again, shown in
Finder; nothing is moved or deleted. Scratchpad: one sheet of notes saved on this Mac. Both open from General → Utilities or
a rule.
Checked: `./scripts/check.sh`; `ShelfTests`.
Left: neither window was seen on screen; dragging in and out was not tried.

## 2026-12-31 — Utility windows and clipboard history (branch `feat/clipboard-history`)

Done: ADR-0075. General → Utilities opens small panels that leave the app in front where it is; a rule can open them too.
First one: a clipboard history, off by default, text only, in memory only, 20/50/200 entries, search, remove, Clear; what is
marked transient or concealed is not read.
Checked: `./scripts/check.sh`; `ClipboardHistoryTests`.
Left: the window was not seen on screen; not tried with a real password manager.

## 2026-12-31 — Screenshots, text from the screen, colour picker, recording (step 6, branch `feat/screen-tools`)

Done: five system actions for rules: screenshot to clipboard or Desktop, record the screen (macOS’s own panel), copy text from the screen (Vision, on this Mac), pick a colour. The permission is asked at first use only.
Checked: `./scripts/check.sh` on the head commit; `CaptureEngineTests` with a fake. Nothing of this Mac’s screen was captured.
Left: never tried on a real screen (permission question, recording’s stop button, text recognition in each language).

## 2026-12-31 — A sign while the microphone is off, and hold to talk (step 6, branch `feat/mic-tools`)

Done: module “Microphone” (off by default), System → Sound: a sign at the top right while muted; hold right ⌘, right ⌥ or fn to talk. Stopping it gives back the mute as it was.
Checked: `./scripts/check.sh` on the head commit; `MicrophoneModuleTests` with a fake. This Mac's microphone was not touched.
Left: never tried on a real microphone or keyboard.

## 2026-12-31 — A volume and an output for each app (step 6, branch `feat/app-volume`)

Done: ADR-0074. A module (off by default), System → Sound: each app that plays gets a volume (0–100 %) and an output.
Checked: `./scripts/check.sh` (all passed but one missing translation in its last step; that step rerun green on the head); `AppVolumeTests` with a fake system. No app's sound was taken.
Left: never tried with real audio: the permission question, the sound itself, Bluetooth outputs, browsers' helpers.

## 2026-12-31 — Triggers: time, devices, Wi-Fi, clipboard (branch `feat/more-triggers`)

Done: rules can start at a time of day, when a named USB or Bluetooth device connects or leaves, when a named Wi-Fi network is
joined or left, and when the clipboard changes (contents never read). macOS asks for the location (Wi-Fi) or Bluetooth only
once such a rule exists; both entitlements and texts added (ADR-0071).
Checked: `./scripts/check.sh`; `SystemEventTests` with a fake source.
Left: none of the watchers was tried on a real Mac; the permission dialogs and a signed build with the new entitlements
were not seen.

## 2026-12-31 — What part C did not reach (keyboard, bugs, utilities)

Done: PRs 236 (#223), 238 (two points of ADR-0066), 240 (microphone mute), 241 (clean the copied link); #114 closed.
Checked: each branch had a full `./scripts/check.sh` with `main` in before its merge.
Left:
- #127: fixed; only the try with a Bluetooth keyboard. #203: the second shaky test has not failed again, cause unknown.
- #112: the built-in keyboard off needs root or the Karabiner driver, so Oleh's yes. #111 waits for the MacBook Air trial.
- ADR-0066: window pictures in the ⌥Tab switcher; quitting apps whose last window closed (needs a try on a Mac first).
  ADR-0067 point 7 (settings per mouse) waits for a try with a real mouse.
- Step 6: per-app volume and output, more microphone tools, clipboard history, Shelf, Finder shortcuts,
  screenshots/recording/OCR/colour picker, uninstaller, cleaner, Homebrew, ports, display brightness (DDC), Command Bar,
  radial menu, scratchpad are not built.

## 2026-12-31 — AI agents (MCP) and HTTP (branch `feat/mcp-http`)

Done: `Dexterity mcp` (stdio) for AI agents and `POST /dex` on 127.0.0.1:47321 with a token, both off until switched on in
General → Command line and other programs. Both offer what `dex` offers: status, the names of rules open to links, running
such a rule, keeping awake. An agent asks the user before anything runs or changes (no answer in 60 s is a no). HTTP runs
no code. ADR-0073 settles D2 and D3 of #39: the `mcp` and `http` transports are narrowed to those four commands, and the
tests that allowed more were changed to say so.
Checked: `./scripts/check.sh`; on the final head, after main moved again with no shared source file: a Kit build, the security
audit, policy and remote tests, and the app build.
Left: nothing was tried on screen: the question window, the switches, a real agent, a request over the network port.
Not built from step 5: triggers by time, device, Wi-Fi and clipboard. The Karabiner driver is not part of this.

## 2026-12-31 — Clean the copied link (step 6, clean URLs, branch `feat/clean-link`)

Done: an action: “Remove tracking from the copied link” (utm_, fbclid, gclid and the like, and per-site ones for YouTube,
Spotify, Instagram and X). The clipboard is read only when the action runs.
Checked: `./scripts/check.sh` on the head commit; `LinkCleanerTests`, `CleanLinkEngineTests` with a fake clipboard.
Left: not tried on a real Mac. Cleaning every copied link by itself is not built (it would mean watching the clipboard).

## 2026-12-31 — Microphone mute (step 6, microphone tools, branch `feat/microphone-mute`)

Done: an action for any gesture, key or button: “Mute or unmute the microphone”. It says which way it went. A microphone
without a mute switch has its input level put to zero and back.
Checked: `./scripts/check.sh` on the head commit; `MicrophoneEngineTests` with a fake (no microphone touched).
Left: not tried on a real microphone. Other microphone tools (a sign while muted, hold to talk) are not built.

## 2026-12-31 — Windows: layouts open missing apps, own areas for edges (branch `feat/window-leftovers`)

Done: two points of ADR-0066 that were left out. A saved layout can open its apps that are not running (behind the others,
then it is put back again after 2, 5 and 10 s). The left, right and top edge of drag-to-snap can each have their own grid area.
Checked: `./scripts/check.sh` on the head commit; `WindowLayoutTests`, `EdgeSnapTests` with fakes.
Left: not tried on a real Mac. Still not built from ADR-0066: window pictures in the ⌥Tab switcher, and quitting apps whose
last window closed (point 6; it needs a try on a real Mac first: a window on another Space must not look closed).

## 2026-12-31 — Scale of the interface (branch `feat/scale`)

Done: General → Appearance → Scale: 100, 110, 125, 150 %. The main window with every section, sheets, popovers, the menu
under the icon and the other windows grow together, at once, and the choice is kept. ADR-0070 point 7.
Checked: `./scripts/check.sh` and CI; a probe window for clicks, shortcuts, sheet, popover and sharpness at 150 %;
`AppCheck --render DIR scale` in English and German. After bringing in the importers (their sheet now scaled): the
app and AppCheck built, AppCheck and the catalog test run.
Left: by hand on the Mac: try each step, the menu under the icon, a sheet. macOS's own menus and alerts and Dexterity's
floating panels keep their size. At 150 % the smallest main window is 1410 × 810 points.

## 2026-12-31 — Import from other apps (branch `feat/importers`)

Done: ADR-0072. General → Import from Another App: BetterTouchTool presets, karabiner.json and Rectangle's settings
export, with a preview, a list of what was left out and why, and no approval given by the import.
Checked: `./scripts/check.sh`; `AppImportTests` with hand-written files. On the final head, after main moved: a Kit build and
the import, security audit, Hyper and key model tests.
Left: never tried on a real export (none of the three apps is installed on the Mac mini), the sheet was not seen on screen.

## 2026-12-31 — The last two key model seeds, and #127 (#223, branch `fix/key-model-seeds`)

Done: seed 4272212921566968224 was the test model's mistake: its healing tap held Super long enough to become a hold; it now
taps every holder key briefly. Seed 14712953060732556961 is settled in the engine: a tap typed by an up that still showed a
Shift whose release had just been sent is now typed without it (`testATapAfterTheUsersShiftReleaseIsTypedWithoutShift`).
#127 (Hyper held after a lost up) was already fixed on 2026-12-30; only its try with a Bluetooth keyboard is open.
Checked: `./scripts/check.sh` on the head commit; both seeds at 60,000 rounds.
Left: #203: the second shaky test has not failed again since it was made to say what the engine saw, and it does not fail
here; it stays open.

## 2026-12-31 — No outline round a sidebar row (branch `fix/sidebar-outline`)

Done: the sidebar of the main window no longer draws the system focus ring, which showed for a moment at a click before the
selected fill. A row the keyboard is on has the same grey fill as a row under the pointer. Arrows, Return, Space and
VoiceOver work as before.
Checked: `./scripts/check.sh`.
Left: by hand: click a section, then Tab into the sidebar and move with the arrows.

## 2026-12-31 — Glass is the default style (branch `feat/glass-default`)

Done: Glass is the default and first in the row; an unknown stored value means Glass. Every choice is now stored, also the
default one, so a later change of default changes nobody's choice. ADR-0070 updated.
Checked: `./scripts/check.sh`.
Left: the version before this one stored nothing for Graphite, so a Graphite chosen there now shows as Glass; choose it once
more. Glass over a real wallpaper has not been checked by hand.

## 2026-12-31 — Rules started by the Mac (branch `feat/event-triggers`)

Done: ADR-0071. A rule can start when an app opens or quits, the power adapter is connected or disconnected, or the Mac
wakes. The Mac is watched only while such a rule is on.
Checked: `./scripts/check.sh` on the head commit; `SystemEventTests` with a fake source.
Left: never tried with the Mac's real events (needs a build). Time, devices, Wi-Fi and clipboard triggers are not built.

## 2026-12-31 — Five more styles to choose from (branch `feat/styles`)

Done: General → Appearance has a row of six styles: Graphite (today's look, still the default), Glass, System, Air, Instrument,
Colors, each light and dark. Windows and the menu follow at once. New styles use macOS's accent and a translucent sidebar.
ADR-0070. Glass is denser than drawn, so that text reads over any wallpaper.
Checked: `./scripts/check.sh`; contrast of every style with every accent (AppCheck); pictures off screen of Overview, Rules,
Trackpad, General and the menu, all styles, light and dark (`AppCheck --render DIR styles`).
Left: not seen in a real window (translucency and shadows are only approximated off screen). Oleh picks the default.

## 2026-12-31 — The menu goes away when it opens a window (branch `fix/panel-closes`)

Done: Oleh: after "Settings…" the menu stayed on screen beside the main window. Every item of the menu that opens a window
(Settings, Keyboard, Shortcuts, Snippets, Rules, Open Dexterity, Touch Visualizer, Report a Problem, the warnings) now closes
the menu first, with SwiftUI's `dismiss`.
Checked: `./scripts/check.sh` on the head commit; a small probe app on macOS 27.3: after `dismiss` the icon opens the menu at
the next click, after closing or ordering out the panel by hand it does not.
Left: —

## 2026-12-31 — Shortcuts actions (branch `feat/app-intents`)

Done: three App Intents (Run Rule, Keep Mac Awake, Stop Keeping Mac Awake) that ask the engine what `dex` asks (ADR-0069).
Checked: `./scripts/check.sh` on the head commit.
Left: never seen in the Shortcuts app; that needs the built app to be installed.

## 2026-12-31 — The dex command line (branch `feat/dex-cli`)

Done: ADR-0069. `Dexterity dex status|list|run|awake|sleep` asks the running app over a user-only socket; off until switched
on in General, which shows the alias line. It can do no more than a `dexterity://` link, plus Keep Awake.
Checked: `./scripts/check.sh` on the head commit; `DexTests` (a real socket on a temporary path, fake answers).
Left: never run against the installed app.

## 2026-12-31 — Doubled letters of a worn keyboard (#112, branch `feat/key-debounce`)

Done: a setting in Keyboard, beside quit protection (off by default): a key pressed again within 20 to 80 ms of its release
is dropped with its up.
Checked: `./scripts/check.sh` on the head commit; `KeyDebounceTests` with made events (none posted).
Left: never tried on a real keyboard. Built-in keyboard off while an external one is connected (the last part of #112) is
not built: it needs root or the Karabiner driver, so Oleh's yes first.

## 2026-12-31 — Pictures of windows in the Dock (branch `feat/dock-previews`)

Done: ADR-0066 point 7, the rest. A switch in the section Windows (off by default): rest the pointer on an app's Dock icon
and its windows appear; a click brings one forward. Screen Recording is asked of macOS only when the switch is turned on.
Checked: `./scripts/check.sh` on the head commit; `DockPreviewTests` with fakes (no permission asked, no window read).
Left: never run for real: the pictures, the Dock's Accessibility attributes, the panel's place with the Dock at a side or
hidden. Minimized windows and other Spaces are not shown.

## 2026-12-31 — Menu shortcuts brought up to main (branch `feat/menu-shortcuts`, PR 147)

Done: main merged into the branch and the conflicts resolved (both sides had added lines at the same places). Merged
without the try on a real Mac, as the brief allows for this module: it only reads menus and is off by default. The
line below about no merge before the try is replaced by this.
Checked: `./scripts/check.sh` on the head commit.
Left: the real Accessibility reader and the panel on screen have never run; the list for the try is in PR 147.

## 2026-12-31 — Pointer speed (branch `feat/pointer-speed`)

Done: ADR-0067 point 5. In the section Mouse: tracking speed and "no pointer acceleration", for every mouse, never a
trackpad. The values a mouse had are written to `state/pointer-speed-applied.json` before the first change and put back
when switched off, at Quit and at the next start after a crash; a mouse that cannot be read is left alone.
Checked: `./scripts/check.sh` on the head commit; `PointerSpeedTests` with a fake hidutil. No mouse was changed.
Left: not tried on a real mouse (whether macOS keeps the values, and `hidutil list` showing the MX Master 3S with the
mouse usage). The section was not looked at on screen.

## 2026-12-30 — The key model's Shift failure (branch `fix/key-model-shift`)

Done: seed 14568892244071287940 (round 361) was the test model's mistake, not the engine's. The user's Shift was down when
a modifier-holding key took over, the user let Shift go, and that key's up was dropped on purpose by the model. The engine
cannot know about an up that never arrives, so it goes on applying the key's modifiers until the key is pressed again
(ADR-0050 point 7). The model forgot such a key and said nobody held Shift. It now allows exactly the flags the arbiter held
for a holder whose up it dropped, until that key is pressed again or an end. The short sequence is
`HyperSuperTests.testAHoldWhoseUpNeverCameKeepsItsShiftUntilTheKeyIsPressedAgain`, with and without the up.
`MODEL_ONE=<round>` now runs one round and prints the events up to its first failure.
Longer runs (60,000 rounds) then found four more mistakes of the model, none of the engine:
- it went on stamping a Control it had posted on later events after a blind release (seed 265595749793278138);
- it did not expect a leader sequence that takes a layer's target key to let go an older typed press of it first, whose up
  was lost (ADR-0052, seed 9783185005083998699);
- it expected a tap's output to carry a Shift the user had already let go, whose release was only queued behind the tap
  (seed 18135475757359632733; `LayerTests.testATapDecidedAfterShiftWasLetGoDoesNotCarryIt`).
- its last step, pressing every key once more, held a tap-hold key too long to type anything, so a letter that an end had
  forgotten and whose up never came stayed down; it now taps those keys as well (seed 14568892244071287940, round 34513;
  `KeyPressTests.testATapLetsGoAPressThatAnEndForgot`). On a Mac this is: after such a loss, tap the key once.
Still failing after the last ten long runs (8 green, 2 red), recorded in an issue and not chased further:
`MODEL_SEED=4272212921566968224` round 47941 (model: the healing step again, for another holder key) and
`MODEL_SEED=14712953060732556961` round 44224 (a tap's Escape carries a Shift let go just before it, in a nine-key roll
over Hyper; not settled whether macOS would show that Shift, so whether it is the model or the engine).
Releases: in both v0.1.0-beta.542 and build 615 (39780d3) a lost up leaves the modifiers on, as above. beta.542 is worse: it
counts the next press of that key as a second keyboard, so pressing it again does not heal; Pause or sleep does. That was
fixed by #127, which build 615 has.

## 2026-12-30 — Click on the Dock icon minimizes (branch `feat/dock-minimize`)

Done: ADR-0066 point 7, first half: with the switch on (off by default), a click on the Dock icon of the app in front puts
its front window into the Dock. The click itself goes to the Dock unchanged.
Checked: `./scripts/check.sh` on the head commit; `WindowDragTests` with fakes. No window was moved or minimized.
Left: Dock previews (they need Screen Recording). Not tried on a real Mac: the Dock's Accessibility attributes are as
documented, not verified here.

Found on the way, in code this branch does not touch: `KeyModelTests.testRandomStreamsKeepEveryInvariant` fails with
`MODEL_SEED=14568892244071287940` ("a key carried the modifier 56 that nobody held", left Shift). It reproduces every time.
Whether the key engine or the test's model is wrong is not known yet. Look at it first.

- v0.1.0-beta.542 is on the owner's Mac mini and works (2026-12-29); the detailed hand checks below are open
- #180 (ADR-0064): one window with sections is complete; the Settings window is gone. For the next beta: the sections Trackpad, Snippets, Keyboard
  Shortcuts, System, General and Permissions
- #111: F1 to F12 per app is decided (ADR-0059); it is built after a short trial on a Mac with an Apple keyboard (PR 162)
- #113: the front app's menu shortcuts while Command is held: built (ADR-0057, PR 147), checked and read; merged only after a try on a real Mac; the list of all shortcuts is in main

## 2026-12-30 — Menu shortcuts while Command is held (branch `feat/menu-shortcuts`)

Done: #113, ADR-0057. A module of its own, off until switched on (Overview, or Keyboard → Menus): hold ⌘ alone and a panel lists the shortcuts in the
menus of the app in front; the action "Show menu shortcuts" opens the same from any gesture or key. It only looks: no key is held back or posted, no
menu item is pressed, and what was read is forgotten when the panel closes.
Checked: check.sh here (1845 Kit tests, 152 panels, 227 app checks), with the last sections merged in. Read by Gemini: a late closing stopped the
next reading, an app without menus was watched on and made the action do nothing, an old answer could show after switching off and on, a cancelled
reading still asked for titles, a column one line too long, keys seen during a cleaning lock or a macro recording, off items too faint. All fixed; six of
the fixes were taken back one by one and a test failed each time.
Left: the real Accessibility reader and the panel on screen have never run. The list for the try is in PR 147; no merge before it.

## 2026-12-30 — Trackpad page (branch `feat/trackpad-page`)

Done: the three pages of the section Trackpad are cards in two columns (one in a narrow window) that use the window's width,
in place of a narrow form with an empty strip.
Checked: `./scripts/check.sh` on the head commit; pictures of the three pages drawn off screen (`AppCheck --render`), looked
at in English and German.
Left: mouse pointer speed and acceleration (ADR-0067 point 5) is not built: the ADR asks for a trial on a real Mac first
(whether changing it holds and can be put back), and nothing is shown that is not known to work.

## 2026-12-30 — Smooth scrolling (branch `feat/smooth-scroll`)

Done: ADR-0067 points 3 and 4: a wheel can glide (off by default); a glide ends at a button press, when the pointer moves
away, when another app comes to the front, on the wheel turning back, and at the latest 1 s after the last step. A list of
apps where the wheel is left as macOS has it.
Checked: `./scripts/check.sh` on the head commit; `SmoothScrollTests` (pure), `ScrollTests`. No event was tapped or posted.
Left: per app the changes are only on or off, not different values. "Another window" is judged by the pointer moving 40
points. Feel (speed of the glide) needs a trial in a browser and Xcode.

## 2026-12-30 — Screen corners and edges (branch `feat/screen-corners`)

Done: ADR-0067 point 6: a rule can start when the pointer rests in a corner or at an edge (0.2 s), or the wheel turns there.
The pointer is only listened to, and only while such a rule exists. No edge where the next screen goes on.
Checked: `./scripts/check.sh` on the head commit; `ScreenEdgeTests` (pure). No tap was made.
Left: the time cannot be chosen; the wheel's step still reaches the app under the pointer; the editor names macOS's hot
corners in general, not which one is set. Not tried with a real mouse.

## 2026-12-30 — Mouse buttons (branch `feat/mouse-buttons`)

Done: ADR-0067 points 1 and 2 in one change: a rule can start from mouse button 3 and up: click, double click, hold, or hold
and move up, down, left or right, with modifier keys. A button is taken only while such a rule can run; a press that turns
out to be no gesture is given back as a click.
Checked: `./scripts/check.sh` on the head commit; `MouseButtonTests`, `MouseButtonEngineTests` (fake tap). No button was
tapped or clicked.
Left: dragging with a button that has a rule does not drag (the press is kept until it is decided). Not tried with a real
mouse; some special buttons may send nothing without the maker's program.

## 2026-12-30 — Automation: the URL scheme (branch `feat/url-scheme`)

Done: `dexterity://run?rule=Name` runs a rule that allows links (ADR-0016); the rule's menu allows it and copies the link.
Nothing else can be asked by a link.
Checked: `./scripts/check.sh` on the head commit; `DexterityLinkTests`. No link was opened on this Mac.
Left: `dex` CLI, App Intents, other triggers, importers, MCP, HTTP. Not tried with the built app.

## 2026-12-30 — Shaky tests (#203) (branch `fix/shaky-tests`)

Done: the window-switch test raced with itself (the list's block queued the last forget behind the barrier the test waited on);
it now waits for that too. Nothing it checks changed.
Checked: `./scripts/check.sh` on the head commit.
Left: the cause of the other one (`testTheNextKeySeesTheNewValueWhileTheActionQueueIsBlocked`: on CI the plain `j` matched a rule
once) is not known; it did not fail here. The assertion now prints the variables and the last event, so the next failure says
more. #203 stays open.

## 2026-12-30 — Mouse: the wheel (branch `feat/mouse-scroll`)

Done: ADR-0067 accepted and in main. Point 3: a module and section Mouse (off by default): the wheel's direction turned round
without touching the trackpad, how far a step goes, and a key for faster, slower, sideways or zoom.
Checked: `./scripts/check.sh` on the head commit; `ScrollTests` (pure). No event was tapped or posted.
Left: smooth scrolling (points 3 and 4) and per-app settings are not built and not shown. Points 1, 2, 5, 6, 7. Not tried
with a real mouse.

## 2026-12-30 — Windows: the green button fills the screen (branch `feat/window-green`)

Done: ADR-0066 point 6, first half (off by default): a plain click on a green button makes the window fill its screen.
Checked: `./scripts/check.sh` on the head commit; `WindowDragTests` with fakes.
Left, and why:
- Quitting chosen apps when their last window closes (point 6): Accessibility lists only the current Space's windows, so
  "no window left" cannot be told safely yet; it needs a trial on a real Mac. Not shown in the window.
- Dock previews and click to minimize (point 7): previews need Screen Recording and pictures of windows (also open from
  point 4). Not started, not shown.
- Not tried on a real Mac: whether the green button is recognised in common apps.

## 2026-12-30 — Windows: go to the next or previous Space (branch `feat/window-spaces`)

Done: ADR-0066 point 8: two system commands for rules that press macOS's own "move left or right a space" shortcut; if it is off,
a note on screen says where to turn it on.
Checked: `./scripts/check.sh` on the head commit; `SpaceShortcutTests` (no key is pressed).
Left: ADR-0066 points 6 and 7. Not tried on a real Mac.

## 2026-12-30 — Windows: saved layouts (branch `feat/window-layouts`)

Done: ADR-0066 point 5: save the windows as they are under a name, restore from the section Windows, by a rule (action "Restore
window layout") or by choice when the same displays are connected again. Stored: app, order, display frame, area; no titles.
Checked: `./scripts/check.sh` on the head commit; `WindowLayoutTests` (pure).
Left: starting apps that are not open (the ADR's option) is not built and not shown. Not tried on a real Mac. ADR-0066 points 6–8.

## 2026-12-30 — Windows: a switcher on its own shortcut (branch `feat/window-switcher`)

Done: ADR-0066 point 4 (off by default): ⌥Tab, ⌥` or ⌃⌥Tab shows the open windows in the panel of ADR-0044; by choice only the
front app's. ⌘Tab is not touched.
Checked: `./scripts/check.sh` on the head commit; `WindowSwitcherKeysTests` with a fake tap and list.
Left: pictures of the windows (the ADR's separate switch with Screen Recording) are not built and not shown in the window; no
click in the panel to pick. Not tried on a real Mac. ADR-0066 points 5–8.

## 2026-12-30 — Windows: drag to an edge or corner (branch `feat/window-edges`)

Done: ADR-0066 point 3 (off by default): sides give halves, the top the whole screen, corners quarters, with a preview. It stays
off while macOS tiles dragged windows itself, and says so.
Checked: `./scripts/check.sh` on the head commit; `EdgeSnapTests` with fakes.
Left: own grid areas cannot be chosen for an edge yet (the ADR names them); windows moved by the chosen-keys drag do not snap.
Not tried on a real Mac. ADR-0066 points 4–8.

## 2026-12-30 — Windows: move and resize by dragging (branch `feat/window-drag`)

Done: ADR-0066 point 2. Holding exactly the chosen modifier keys (section Windows, none by default = off), a drag with the left
button moves the window under the pointer, with the right one resizes it from the nearest corner. The click is kept from the app
and goes on whenever in doubt.
Checked: `./scripts/check.sh` on the head commit; `WindowDragTests` with a fake tap and fake windows.
Left: ADR-0066 points 3–8. Not tried on a real Mac: how smoothly windows follow (Xcode, a browser, an Electron app).

## 2026-12-30 — Windows: own grid areas, gaps, cycling (branch `feat/window-grid`)

Done: ADR-0066 point 1 is complete. New action "Move window to an area" (a grid up to 12×12, dragged in the rule editor); a new
section Windows with the gap (0–32 pt) and the switch "the same half again changes its width" (half → third → two thirds).
Checked: `./scripts/check.sh` on the head commit; `WindowGridTests` (geometry only, no window is moved).
Left: ADR-0066 points 2–8. Not looked at on a real Mac: the section Windows and the grid picker.

## 2026-12-30 — Own fan profiles with curves (branch `feat/fans-presets`)

Done: ADR-0065 step 6, the fan module is written. Up to 8 profiles of the user's own: a name, CPU or GPU temperature, 2 to 8 points in
percent of the fan's range; an editor with a drawn curve; chosen on the page and in the menu. Kept in modules/fans.json.
Checked: `./scripts/check.sh`, fake fans only. The window was not looked at by eye.
Left: everything on a real Mac (needs a yes to install the helper).

## 2026-12-30 — Fan profiles Silent and Adaptive, Boost, menu and actions (branch `feat/fans-profiles`)

Done: ADR-0065 step 4 and most of step 5. Silent (the original's curve) and Adaptive (a plain formula around 65 °C) follow the CPU's
temperature; Boost is Turbo for 5 minutes; a card in the menu; rules can run Boost and every profile, without approval. Not taken from
MacFanOverride: trends, power readings, scenarios, the battery.
Checked: `./scripts/check.sh`, fake fans only.
Left: own presets with curves (ADR-0065 step 6); trying the curves on a real Mac.

## 2026-12-30 — Fan control: macOS, Turbo and the check (branch `feat/fans-control`)

Done: ADR-0065 step 3. A second switch on the Fans page installs the helper (SMAppService), profiles macOS and Turbo, the check of a Mac
nobody has tried, and every way back to macOS. The app bundle carries the helper; release.sh verifies its signature. A damaged journal
now hands the fans back. Not copied: MacFanOverride's older-helper and per-fan qualification paths.
Checked: `./scripts/check.sh` against fake fans and a fake helper only. Nothing installed, registered or run; no fan written.
Left: Silent, Boost, menu and actions, Adaptive, presets. On a real Mac (needs Oleh's yes): allow the helper, check, Turbo, then quit,
force quit, sleep and update at full speed. `SECURITY-CHECKLIST.md` before the first beta with the helper.

## 2026-12-30 — The app has an icon (branch `feat/app-icon`)

Done: Dexterity had no icon at all, so Finder, the Dock and the update window showed the empty macOS placeholder. Oleh chose the letter D with a
finger on its line out of three drafts. The drawings are in `design/icon`, the asset catalog in `App/Resources/Assets.xcassets`; the 16 and 32 point
sizes have their own heavier drawing.
Checked: `./scripts/check.sh`; looked at from 16 to 512 points on light and dark.
Left: a layered Icon Composer version for the tinted and clear looks of macOS.

## 2026-12-30 — Fan helper, built and not used (branch `feat/fans-helper`)

Done: the root helper's code from MacFanOverride with its tests against fakes; self-review in `docs/SECURITY-AUDIT.md`.
Checked: `./scripts/check.sh`, CI. Nothing installed, registered or run; no fan written.
Merged after a second security reading (PR 201). Control in the app, the bundle target, signing and registration are not written.

## 2026-12-30 — More window places (branch `feat/window-places`)

Done: the Move window action has thirds, two thirds, sixths, next and previous display, and back to the previous place (ADR-0066 point 1,
first part; set to Accepted under CLAUDE.md rule 11). No third-party code: the geometry extends Dexterity's own.
Checked: `./scripts/check.sh`, CI. Not tried by hand on real windows.
Left: own grid area, gaps, cycling a half through thirds; points 2 to 8.

## 2026-12-30 — The main window looks finished (branch `feat/window-look`)

Done: graphite surfaces with the one teal accent (values after MacFanOverride, credited); one type scale and one grid for every section; hover and
short animations on switches and chips, none with Reduce Motion. Overview: every tile has a picture or live content, dimmed in place while its
feature is off, one short line; the trackpad's tile is the largest, shortcuts and windows are strips, the page fits a window. No feature, format or
engine change; no new texts. The English "Keyboard" in the Russian pictures was only the made-up module of the checks.
Decided without asking: started from main, not from `feat/menu-shortcuts` (PR 147 waits for a try on a real Mac). The fans tile and page of PR 198 are
adapted here; PR 147 has to adapt when it merges main: a new tile needs a `size`, an `about`, content with `.tilePicture()` and `TileFoot` (or `StripContent`);
`OverviewModel.Keyboard` now has `changed`, `Trackpad` the two edge levels; section pages use `lookForm()`, `lookNote()` and the measures in `Look/`.
Checked: check.sh; pictures of the sections in ru, de and en (dark; light and the smallest window too) compared with the drawings. Pictures before
and after are in `~/Projects/_orchestrator/briefs/dexterity-look/`.
CI: green on an earlier commit (before PR 200 was merged in). On the head `f38c43d` two attempts each failed one engine timing test that this
change does not touch (issue 203; both classes passed 20 times in a row here), and GitHub gave the third no machine. `./scripts/check.sh` green
on `f38c43d` counts instead (`~/Projects/CLAUDE.md`, CI).
Left: not tried on a real Mac: hover, the animations, Increase Contrast and Reduce Motion (pictures cannot show them).

## 2026-12-30 — Hyper after a lost key-up (branch `feat/hyper-lost-up`)

Done: a new press of Hyper, Super or a tap-hold key closes a hold whose key-up was lost (#127, ADR-0050 point 7).
Checked: `./scripts/check.sh` green, CI. Not tried by hand: a Bluetooth keyboard switched off while Hyper is held.
Left: the same Hyper key held on two keyboards is let go by the first up.

## 2026-12-30 — Fans: speeds and temperatures (branch `feat/fans-reading`)

Done: the module Fans (ADR-0065), reading half: System → Fans shows fan speeds (MacFanOverride's rotor and gauge) and temperatures.
Off by default, no permission, nothing written to a fan. ADR-0065 set to Accepted under CLAUDE.md rule 11.
Checked: `./scripts/check.sh` green, CI on PR 198. Not tried by hand: values against MacFanOverride on the Mac mini.
Left: fan control and the helper (own PR, stays open).

## 2026-12-30 — Timers of the input thread on time (branch `fix/strict-timers`)

Done: #181. Tap-hold, Hyper, keys together, double presses, waiting taps, holds, the ⌘Q protection and the watchdogs of clicks and of typing used timers
that macOS fires late for a program in the background. They are strict now (`InputTimer`).
Checked: check.sh here. Measured in a program under macOS's background policy: a timer of 20 ms came 100 ms late before (median of 60), 0.4 ms now;
in an ordinary one 5 ms before, 0.1 ms now.
Left: which of the two the running app gets was not measured. PR 194 (the last sections) is in main, on green CI.

## 2026-12-30 — Decisions no longer wait for the owner (branch `chore/decide-without-asking`)

Done: rule 11 in `CLAUDE.md` and the same line in `docs/agents/ORCHESTRATOR.md`: an ADR is written, set to Accepted and built without asking Oleh.
Ordered by Oleh by voice in the orchestrator session of `~/Projects`: "Убери это правило из проекта."
CI no longer starts by itself on every push or on main: once per finished module, when its draft PR is marked ready (ADR-0023). Oleh:
"Убери автоматическую проверку и делай, когда ты модуль целый закончишь."
Checked: documents and the CI trigger only, no code; not run through check.sh.
Left: a yes is still needed for releases, money, deleting the user's data and anything with root rights on their Macs.

## 2026-12-29 — The last three sections; the Settings window is gone (branch `feat/last-sections`)

Done: #180 (ADR-0064). System (Keep Awake, Mac load, Quick actions), General and Permissions are sections of the main window. The menu's gear and ⌘,
lead to General; under an open sheet ⌘, leaves the section alone. The question before a restart for another language also names an unsaved snippet and
unsaved actions of a key. Input Monitoring shows no warning any more: nothing uses it yet. What these sections do to the Mac goes through `AppSystem`,
which does nothing in the checks. Contains the branch `feat/show-external-run` (#153). In Rules, Snippets and Keyboard Shortcuts
the down arrow now leads from the search to the list: Tab went to the sidebar.
Checked: check.sh here (1810 Kit tests, 118 panels, 224 app checks); the checks added in the review seen to fail without their code. Read by Gemini: no
fault in the sections, two loose checks (tightened) and an old comment for translators. CI then failed on two checks of PR 191, which had been merged
without CI: in macOS 15 a new window gives the keyboard to the sidebar, in macOS 27 to the list. The checks now bring it to the list as a user does.
Left: not tried in the running app: ⌘, from every window, changing the language with unsaved work, the login item and the permission changed in System
Settings while the section is open.

## 2026-12-29 — A rule that links may run says so (branch `feat/show-external-run`)

Done: #153. A rule that links of other apps may run (`allowExternalRun`) has a card in Rules that says so, with a switch that ends it on Save; the
page Keys says it for a key's own rule. The file format and existing approvals are unchanged. Two decisions are proposed: ADR-0065 (fans) and
ADR-0066/0067 (windows, mouse). PR 191 (Keyboard Shortcuts) was merged on the full local check: CI got no runner for 25 minutes.
Checked: check.sh here (1810 Kit tests, 118 panels, 212 app checks); each new check seen to fail without its code. Read by Gemini: one fault (the
switch went away when the rule was deleted elsewhere) and two loose checks, fixed.
Left: nothing opens dexterity:// links yet (step 5), so this can only be seen with a rule from a file.

## 2026-12-29 — The section Keyboard Shortcuts (branch `feat/shortcuts-section`)

Done: the Keyboard Shortcuts window is a section of the main window: search, four filters as chips (with the number of conflicts), single
combinations drawn as key caps. A rule's row leads to the rule in Rules, past a search or chip there that would hide it; the rule list now
scrolls to a rule chosen from elsewhere. macOS's shortcuts are read again when the window comes to the front. "Off" is written in full in
Russian and Ukrainian.
Checked: check.sh here; pictures in two sizes, light and dark, looked at in German and Russian. Read by Gemini: two points about the keyboard in the
list fixed, one (the list does not follow the keys) shown to be wrong by a new check.
Left: by hand in the running app: a click and Tab bring the keyboard into the list; VoiceOver. With 3,000 rules coming to the section takes about
0.3 s and one letter in the search 0.13 s (debug build), as in the window before.

## 2026-12-29 — The section Snippets (branch `feat/snippets-section`)

Done: the Snippets window is a section of the main window, laid out like Rules: the list with search, waiting snippets, import and export; the
editor in three cards (When, Text, Insert) with Save always in sight. The texts are in memory only while the section is on screen, an unsaved
draft stays. The main window is never restored by the system, so no text gets into window restoration. With 5,000 snippets a key in the
text costs 14 to 16 ms (24 before) and a search 33 to 39 ms (84 before), debug build. Russian texts are spelled with ё, "вы" is lower case.
Checked: check.sh here; pictures in two sizes, light and dark, looked at in German and Russian. Read by Gemini. The owner's Mac mini runs 542
since today: update from 451 went over 495, which had been downloaded before; keys, rules and settings are as before.
Left: a hand check in the running app (the list is in the pull request).

## 2026-12-29 — v0.1.0-beta.542 (branch `chore/release-542`)

Done: released v0.1.0-beta.542 from 8d00b8b with the owner's yes: the main window with Overview, Rules and Keyboard (#180), light and dark,
the Mac's load and quick actions (#172), punctual safety timers in the background. The section Trackpad (PR 186) was merged after it, with
the owner's yes, for the next beta.
Checked: CI green on 8d00b8b before the build. The published zip: signed with the Developer ID, notarized, ticket stapled, keychain group,
build 542, 9,060,459 bytes as the signed appcast says.
Left: the hand checks in the header; not installed on the owner's Mac yet (451 is).

## 2026-12-29 — The section Trackpad (branch `feat/trackpad-section`)

Done: the tab Settings → Gestures is a section of the main window with three pages: Edges and Check (a drawn trackpad that says what each
edge changes, whether it works on this Mac, the devices, the last gesture, the Touch Visualizer, recording touches), Sensitivity (with the
exact values), Palm and Haptics. Show Rules leads to Rules with the trackpad chip. The two sections with pages share their base
(`SectionPages`, `SectionHead`). The engine did not change. PR 185 (Keyboard) was merged on the full local check: its CI got no runner.
Checked: check.sh here; pictures in German, Russian, French and Polish, two sizes, light and dark. Read by Gemini.
Left: a hand check in the running app (the list is in the pull request).

## 2026-12-29 — The section Keyboard (branch `feat/keyboard-section`)

Done: the Keyboard window and the tab Settings → Keyboard are one section of the main window with five pages: Keys, Hyper and Super, Timing
and Layers, Layouts, Protection. The menu, the tiles of Overview and "Show Setting" lead to the right page. Save stays in sight; in a low
window the drawing gets smaller, and a choice brings what it opens into sight. Leaving the page, the section or the window ends a recording;
unsaved actions stay with their key. The engine did not change.
Checked: CI, and check.sh here. Pictures in German and Russian, two sizes, light and dark. Read by Gemini.
Left: a hand check in the running app (the list is in the pull request).

## 2026-12-29 — The section Overview (branch `feat/overview`)

Done: the main window opens on Overview: Pause, the warnings of the menu, and a tile for every feature with its switch; a tile's title
opens the feature's window or settings. Settings → Modules is gone, its switches are the tiles'. What a warning says and where it leads is
one place for the menu and Overview (`AttentionContent`). The Mac's load is read while the menu or Overview shows it, never otherwise.
Gemini's findings are answered in the PR; the Ukrainian word for trackpad is macOS's own everywhere now, and Russian "ваш" is lower case.
Checked: see the PR (check.sh, pictures in en, de and ru, light and dark, four sizes).
Left: never opened on a real Mac. With a rule run by an abbreviation and thousands of snippets, counting the conflicts takes about half a
second as Overview opens and each time Dexterity comes to the front (measured with 3,000 rules and 5,000 snippets, debug build: 0.7 s).

## 2026-12-28 — The main window with the section Rules (branch `feat/main-window`)

Done: ADR-0064 (one window with sections). The Rules window is now the main window: a sidebar whose other entries still open their old
windows (marked with an arrow); the list of rules with search and the chips All, Trackpad, Keyboard, Others; the rule in four cards with a
drawn trackpad for gestures; Save always in sight. The look, light and dark, is in one place (`App/Sources/Look`); Settings → General →
Appearance: automatic, light or dark. Gemini's findings are fixed (PR has the list).
Checked: `./scripts/check.sh`; pictures of the window in en, de and ru, light and dark, at the default and the smallest size.
Left: never opened on a real Mac: moving the window by its top, full screen, Tab and VoiceOver, dragging actions, recording inside the
cards. Overview and the other sections come one by one (#180); what opens the window from elsewhere must then also choose Rules.

## 2026-12-28 — Punctual safety timers (branch `fix/strict-watch-timers`)

Done: the timers that end a cleaning lock, a held pointer, a mouse button held by a key and a macro recording are strict. macOS puts off
other timers of a process in the background: measured here, 10 ms became 100 ms and 250 ms up to 346 ms. Two tests of the cleaning lock
failed for it in almost every run on the Mac mini.
Checked: the measurement with and without the flag; the four test classes five times in a row (96 tests, 0 failures), before that the
cleaning lock's failed in four runs of four; `./scripts/check.sh`.
Left: run loop timers are put off in the same way (20 ms became 116 ms) and have no such flag: whether the running app is affected is a task of its own.

## 2026-12-27 — Quick actions (branch `feat/quick-actions`)

Done: #172 (ADR-0062 point 6), adapted from AI Hub Bar: Dark Mode, lock screen, display off, eject disks, empty Trash, as buttons on a card in the menu's section Now
(a module, off until switched on in Settings → System) and as actions for any gesture or key. Emptying the Trash asks every time and only the app can start it; a rule
with it needs approval. Ejecting never touches the startup disk, network volumes or the disks Dexterity and its settings are on, and names a disk that is in use.
All texts in seven languages.
Checked: `check.sh` on the Mac mini; Gemini's review in three parts and my own, the findings fixed: a question that could open as the Mac falls asleep, a failure
wiped by another action, a protected disk written in another case, a script that ended just at its time limit.
Left: nothing of it ran on a real Mac: macOS's Automation question, a real Trash, USB disks, the question's focus.

## 2026-12-27 — The Mac's load (branch `feat/mac-load`)

Done: #172 (ADR-0062 point 5), adapted from AI Hub Bar: a module, off until switched on in Settings → System. The menu's section Mac shows processor, memory,
graphics, disk, network, battery and the five busiest processes; by choice numbers beside the menu bar icon and notifications (macOS is asked only when they
are switched on). It reads every 2 s while the section is on screen, every 30 s for numbers or notifications, else never. All texts in seven languages.
Checked: `check.sh` on the Mac mini; Gemini's review in three parts and my own, the findings fixed: a processor notification after one moment over 90 %, readings of a
run that was stopped, a second reading put off by a change, a limit for the disk that could not be changed without notifications.
Left: never tried in the real menu: that the section notices the menu closing (it also looks by itself every 2 s), the numbers in the menu bar, a real notification and
macOS's question, a battery.

## 2026-12-27 — v0.1.0-beta.495 (branch `docs/beta-495`)

Done: the beta from main 60742bc, with the owner's yes: the menu in sections (#175), Keep Awake (#172), mouse keys and macros with their recorder
(#114).
Checked: CI green on 60742bc; `release.sh beta`; the downloaded zip: signature, notarization, stapled ticket, keychain group, build 495, both
architectures, size as in the appcast; the appcast on GitHub Pages offers 495.
Left: nothing of it was tried on a real Mac yet. PR 176 was merged on the full local check, because CI got no runner; CI passed on main afterwards.

## 2026-12-27 — The menu in sections (branch `feat/menu-sections`)

Done: #175 (ADR-0063), the layout the owner chose out of three. The window under the menu bar icon has one fixed size: a strip of icons (Now,
Keyboard, Touches, Settings at the foot) and the chosen section. Now holds Pause, every warning, modes that are on, the last thing recognized,
Keep Awake, the cleaning lock, and Rules, Snippets and More. While something needs the user, the icon of Now has a dot. All texts in seven languages.
Checked: `check.sh` on the Mac mini; every line of the old menu compared with the new one; Gemini's review in two parts and my own, the findings fixed (hover and
pressed not seen on filled buttons, ⌘Q only in Now, a refusal of Keep Awake that never put the dot on Now).
Left: never tried on a real Mac: ⌘Q and ⌘, in the window, More, VoiceOver, focus rings, the window's material in light, dark and Increase Contrast.

## 2026-12-27 — Keep Awake (branch `feat/system-tools`)

Done: #172, first of three parts (ADR-0062). A module, off until switched on in the new tab Settings → System: it keeps the Mac from going to
sleep by itself for 15 minutes, 1 hour, 2 hours or until switched off, and by choice on power, with an external display or while chosen apps
run; the display too if wanted. A part of the menu says what holds the Mac and how long; the menu bar icon gets a dot; an action does it from a
rule. The logic is adapted from AI Hub Bar. All texts in seven languages.
Checked: `check.sh` on the Mac mini; Gemini's review in two parts and my own, the findings fixed with tests (ending a hold reported as a
refusal, settings changed while the module is off, a change made before the settings were read).
Left: never tried on a real Mac: the assertions, power, display and app notifications are tested only with fakes. Closing the lid still puts
the Mac to sleep.

## 2026-12-27 — Recording a macro (branch `feat/macro-recorder`)

Done: #114, third part (ADR-0061). Record Macro under the steps of Play macro writes down keys, clicks and pauses while the user works in
another app: at most 60 s or 200 steps, a sign with Stop on every screen, no rule runs meanwhile. A password field, Pause, sleep, the cleaning
lock, a save and a lost permission end it. The steps are shown first, and only Use These Steps and Save keep them. All texts in seven languages.
Checked: `check.sh` on the Mac mini; Gemini's review in three parts and my own, the findings fixed with tests (a late end of an older recording
that stopped the new one's tap, steps handed over after a cancel or Quit, places counted from a drag that was left out, clicks that close
Dexterity's menu, a double click that brings another app forward, a start after its window closed).
Left: never tried on a real Mac, only with fakes: the tap for clicks, media keys, the sign over full screen apps, whether macOS asks for one more
permission. A password typed where macOS does not hide it (Terminal) is recorded; the editor says so. The click that switches from Dexterity to
the app is not a step; one that brings another app's window forward is stored for the app that was in front.

## 2026-12-27 — Playing and editing a macro (branch `feat/macros`)

Done: #114, second part (ADR-0061). A new action, Play macro: 1 to 200 steps of key presses, clicks and pauses, edited in the Rules window; it
always waits for approval, which shows every step. Any key or click of the user, another app than the step's in front, Pause, sleep, Secure
Input, a recording, the cleaning lock, a change of rules and Quit stop it, and a small text says why. All texts in seven languages.
Checked: `check.sh` on the Mac mini, the pictures seen by Oleh; Gemini's review in three parts and my own, the findings fixed with tests (a click a rule keeps back, another
app in front while the window is asked, a key right after the last step, old pauses coming back in the editor, a number still being typed).
Left: never tried on a real Mac. The user's clicks are noticed from macOS's count of clicks, tested only with fakes; scrolling and media keys do
not stop a macro. No recorder yet: it is the third part.

## 2026-12-27 — Mouse keys (branch `feat/mouse-keys`)

Done: #114, first part (ADR-0061). A layer's keys can move the pointer, scroll and hold the three mouse buttons; three ready-made sets (I J K L,
the arrows, the number pad); a layer can also be switched on and off by a tap of its key, with a sign on screen; the pointer's top speed and
the time to reach it are settings. Every end lets the buttons go, and a watchdog does after 30 s. All texts in seven languages.
Checked: `check.sh` on the Mac mini (1363 + 1731 tests, 110 panels, 119 app checks); Gemini's review in three parts and my own, the findings
fixed with tests (modifiers during a drag, the pointer pulled back, the corner between two screens); the pictures seen by Oleh.
Left: never tried on a real Mac. Mouse keys do nothing while a Dexterity window is in front; the up of a mouse key behind a key that waits
comes up to 1 s later. The macro recorder is the second part.

## 2026-12-27 — v0.1.0-beta.451 (branch `docs/beta-451`)

Done: the beta is out, from e6705f0. New since 425: protection from ⌘Q and ⌘W and the cleaning lock (#112), backups that survive a dragged
slider (#159), unreadable options that are kept and named (#160).
Checked: CI green on that commit; the zip downloaded from GitHub: signature, notarization, stapled ticket, keychain group; the update
feed serves 451 with the size of that zip.
Left: the update from 425 through Check for Updates… and the new parts have not been tried on a real Mac.

## 2026-12-27 — Unreadable options are kept and named (branch `fix/unreadable-options`)

Done: #160. An option of a module file whose JSON text cannot be read (a typo made by hand) counted as its defaults in silence, and the next
change in Settings wrote over it. Now the file is copied to backups/broken-… (once per content, never pruned), the menu names the options,
never their text, and if no copy can be made the file is not saved over. For all nine options of the keyboard and layouts modules.
Checked: tests for every option, for a read-only backups folder and for saves after the copy; `check.sh` on the Mac mini; Gemini's review
(nothing found).
Left: a single wrong value inside an option that is valid JSON still counts as that value's default without a word (ADR-0004).

## 2026-12-27 — Backups survive a dragged slider (branch `fix/backup-bursts`)

Done: #159. A slider in Settings saves at every step, and one drag pushed out every older backup of that file. Every write is still preceded
by a backup; over the limit of 20 the middle of a burst (backups less than 10 s apart) goes first, then the oldest. The backup just made is
never the one removed, also after the clock went back.
Checked: new tests for a drag, a long drag, saves far apart and a clock that went back (all but "far apart" fail with the old code);
`check.sh` on the Mac mini; Gemini's review (it found the clock).
Left: nothing known.

## 2026-12-27 — The cleaning lock (branch `feat/cleaning-lock`)

Done: ADR-0060 point 3. From the menu, Settings → Keyboard or a rule (which needs approval) the keyboard, and if wanted the trackpad and
mouse, do nothing for 2 minutes (0.5 to 10). Black screens or a small sign show the time left. It ends by itself, with both ⌘ keys held
for 3 seconds, or with a button when the pointer is free. No rule runs meanwhile.
Checked: tests with fakes for every end, also with the main thread hung; a random model test; `check.sh` on the Mac mini; pictures in en, de,
ru; Gemini's review (fixed: a mouse button held over the end could lose a release in a later lock; an arrow key brushed while holding both ⌘
stopped the 3 seconds; a pointer tap failing before the lock began; a release waited for without end).
Left: never tried on a real Mac: the real pointer tap, several screens, ⌘Tab and Spotlight while locked. Volume, brightness and media keys go
on working: telling them apart needs AppKit on the input thread or an undocumented field.

## 2026-12-27 — v0.1.0-beta.425 (branch `docs/beta-425`)

Done: the beta is out, from 28a158f. New since 409: a keyboard layout per app with a label after a change (#110), the window that leads
through macOS 27.3's permission (#156), the rule editor's warnings about clashes (#144). The protection from ⌘Q and ⌘W came into main after it.
Checked: CI green on that commit; the zip downloaded from GitHub: signature, notarization, stapled ticket, keychain group; the update
feed serves 425 with the size of that zip.
Left: the update from 409 through Check for Updates… and the new parts have not been tried on a real Mac. CI got no runner twice and was
started again each time.

## 2026-12-26 — Protection from an accidental ⌘Q or ⌘W (branch `feat/keyboard-protection`)

Done: ADR-0060, accepted by Oleh, and its point 1: ⌘Q and ⌘W can each need a hold or a second press, with a small hint on screen, times and
a list of apps (Settings → Keyboard, off by default). It works on the key that types Q or W in the layout in use, and also on a key the
key engine held for a while. The user's own rule on the same keys comes first.
Checked: tests with fakes for every end, a random model test, `check.sh` on the Mac mini, pictures in en, de, ru; the ⌘ key of Q and W
in the 264 layouts of macOS; Gemini's review (fixed: a late ⌘Q after ⌘ was let go; the layout unknown when the keyboard module is switched
on later; a second click on Remove).
Left: never tried with real keys. With a tap-hold on Q or W, "hold" cannot be reached. Points 2 to 4 of the ADR.

## 2026-12-26 — Function keys per app: the decision (branch `docs/function-keys-decision`)

Done: ADR-0059, accepted by Oleh: the mode is set in each keyboard's own filter in macOS and put back afterwards; media keys through the
remaps for keyboards that have none. A small program for the trial is on `feat/function-keys` (PR 162); it does not go into main.
Checked: Apple's published source; the program's window and steps on the Mac mini, where it changes nothing (no Apple keyboard there).
Left: the trial itself. Until it has run, nobody has seen macOS 27.3 take the value.

## 2026-12-26 — The rule editor warns about clashes it was silent on (branch `fix/editor-clash-warnings`)

Done: #144. The rule editor now says when another rule has the same abbreviation with other options, when one abbreviation is the end
of another, and when a shortcut's key is held back by a double press or by keys pressed together. The sentences are those of the list of
all shortcuts, so they were already in every language. The first point of the issue (one abbreviation inside another) was done with #129.
Checked: for every pair of 21 triggers the editor and the list say the same; random pairs against the real abbreviation matcher and
every holder against the real key arbiter; `check.sh` on the Mac mini.
Left: the rule editor does not look at snippets (the snippet editor and the list do). A hand-written `keycode:96` for F5 is still
compared with a sequence that begins with F5, although it never runs.

## 2026-12-26 — A keyboard layout per app and a label after a change (branch `feat/layout-per-app`)

Done: #110, second part (ADR-0055 points 5 to 9): the module "Keyboard layouts", off until it is switched on in Settings → Keyboard. An
app gets its layout when it comes to the front, a switch by hand then stays; a choice for all other apps; the last layout of each app
remembered in memory only, if wanted; a short label (DE, UK) at the text cursor, the pointer or in the middle, or none.
Checked: tests with fake layouts and a fake text cursor; pictures in en, de, ru; Gemini's review (fixed: a range from another app that
could crash Dexterity, an incomplete line hiding a complete one, a refused switch forgetting the one under way, Settings not
following a file changed outside); `check.sh` on the Mac mini.
Left: not tried on a real Mac: the label's place in real apps, macOS's own "switch to a document's input source" beside it. A
layouts.json written by hand without `enabled` switches the module on. Found on the way and older than this: #159, #160.

## 2026-12-26 — The renamed Accessibility permission (branch `fix/accessibility-pane-name`)

Done: #156. macOS 27.0 calls the pane "Device Control and Data Access", 27.3 "System & App Protection Override", and there it can allow an app
for single apps only and may show no prompt. Dexterity names the pane as the running macOS does, in all languages; on 27.3 it opens a
window with the steps when access is missing, says why it needs it, and counts "single apps only" as not allowed (Apple's check for all
applications, looked up at run time). New UI-only command `requestAccessibility`. Looks and texts approved by Oleh.
Checked: names compared with macOS's own texts in every language; tests with fakes; pictures in en, de, ru; Gemini's review;
`check.sh` on the Mac mini.
Left: the window was never followed on a real macOS 27.3 screen; macOS before 27.3 not tried; a permission taken back while Dexterity
runs shows only at the next status refresh, as before.

## 2026-12-26 — v0.1.0-beta.409 (branch `chore/status-beta-409`)

Done: `release.sh beta` on the Mac mini from 7de81f4, with Oleh's yes: signed, notarized, stapled, Sparkle-signed.
GitHub release https://github.com/OlehDemishev/dexterity/releases/tag/v0.1.0-beta.409 (pre-release), appcast updated. New since
beta.237: the Keyboard window, a modifier pressed alone and the layout switch, snippets, tap-hold, double presses and keys together,
layers, leader sequences, conditions and variables, the list of all shortcuts, readable warnings, gestures that leave out rules that do
not apply, and the fix of the crash while a key is recorded. Caps Lock is F19 for Dexterity now.
Checked: CI green on main at that commit; the zip downloaded from GitHub has the length the appcast says, is accepted as Notarized
Developer ID and is build 409; the served appcast is the one on gh-pages.
Left: updating an installed beta.237 through Check for Updates… was not tried; most of the new parts were never tried by hand.

## 2026-12-26 — Caps Lock becomes F19, not F18 (branch `fix/caps-lock-f19`)

Done: #151. Wherever Dexterity takes Caps Lock over (Hyper, Super, a layer, a language or an action in the Keyboard window) it now
makes it F19. BetterDisplay turns the brightness and volume keys into F14 to F18 on every keyboard, so Caps Lock and volume up were
one key. ADR-0050 point 2 is changed (approved by Oleh), ADR-0052 and 0058 follow. Nothing to carry over: Hyper is stored as
`capsLock`, the Keyboard window was in no beta yet, and entries an older version left in hidutil are cleared by the marker. A Caps
Lock made F18 by hand, with a rule on F18, stays as the user made it.
Checked: new tests with BetterDisplay's mapping beside Hyper and with a hand-made F18; `check.sh` on the Mac mini.
Left: not tried beside the real BetterDisplay. Whoever has a real F19 key presses Caps Lock's role with it too. F16 and F17, offered as
Hyper keys, are BetterDisplay's mute and volume down.

## 2026-12-25 — Fixes for the late reviews (branch `fix/late-review-findings`)

Done: #129. Gemini read the twelve pull requests merged without it; what was real is fixed, each with a test where one is possible. Keys: the up
of a key a snippet took could be lost after Pause; the first press of a modifier alone after a leader sequence ran out was not seen; a shortcut's
repeats could swallow the next press of its key. The clipboard is never taken for a snippet that was given up. A key's rule that becomes the
language switch may no longer be run from outside; a discarded draft is gone; Caps Lock beside other uses of F18 is shown as set up elsewhere.
Clash warnings follow what the matcher really does. General settings that cannot be saved are reported and not taken over.
Checked: `./scripts/check.sh` green; the random model test of the key engine with 20,000 rounds; one of its checks was wrong about a key
a layer holds for another key and is corrected. CI had failed once on main on a test that depended on the machine's speed: those tests no
longer do. Gemini read these fixes as well: one had made the import take the wrong delimiter for a CSV file with a doubled quotation mark in
its first line; corrected, with a test.
Left: nothing of this was tried by hand. Neither the Rules nor the Keyboard window shows that a saved rule may be run from outside.

## 2026-12-25 — The Keyboard window (branch `feat/keyboard-window`)

Done: #149 (ADR-0058). A drawn keyboard: click a key and choose as usual, switches the language, works as another key, or runs an action.
It reads and writes the same rules and remaps as the Rules window and never writes over a key set up elsewhere. Key names in the pickers
are readable, the keyboard comes first in the trigger list. A module setting that could not be saved is now reported and not taken over.
Oleh's try on the Mac (25 Dec): Caps Lock and F5 work, but Save was below the edge of the window and not found. Save and Discard now stand in
the bottom bar, always in sight, and the window opens larger; a check with the smallest window fails with the old place.
Checked: `./scripts/check.sh` green. Two rounds by an independent Claude Opus 5.6 (not the author; Gemini
reads it with #129): an unfinished action could overwrite a rule, and a failed save repeated itself and pushed out old backups; fixed with tests.
Left: a European keyboard; Caps Lock on F18 beside BetterDisplay, which uses F18 for volume up (#151); VoiceOver and moving with the keys. Needs PR 141
in main first.

## 2026-12-23 — A modifier pressed alone, and "Switch keyboard layout" (branch `feat/keyboard-layouts`)

Done: first part of #110 (ADR-0055). Left or right Command, Option, Control or Shift pressed and let go on its own runs a rule; the key
works as always, nothing is held back. The action switches to a chosen, the next or the previous layout, of those that are switched on.
A click, a scroll, a media key or any other key in between means it does not count. Which layouts are used is never logged or shown in
the status.
Checked: `./scripts/check.sh` green; pictures in English, German and Russian. Two rounds by an independent Claude Opus 5.6 (not the
author; Gemini's quota is out, #129): presses played again after a snippet, a letter swallowed by another tool, a key held long; fixed
with tests.
Tried by Oleh on the Mac mini (a build of this branch): Right Command alone switches the layout.
Open doubt: on 2026-12-23 Oleh said the layout also changed with shortcuts and clicks while Right Command was held; on 2026-12-25, with the
same build, that it does not. No cause was found: in the code any key, click or scroll in between cancels the press. If it comes back,
start with which of ⌘C, ⌘-click, ⌘-scroll and ⌘Tab does it, and with other tools that have an event tap there (Mos, Logi Options+).
Left: the second part (a layout per app, a label at the text cursor). Known limits are in the ADR.

## 2026-12-23 — Readable warnings in all windows (branch `fix/warning-contrast`)

Done: #146. Orange text on light had a contrast of 2.3 to 1, small red text 3.6 to 1. Now only the sign has the colour and the sentence
is in the normal text colour, through one view (`WarningLabel`): menu, Settings, Rules, Key Remaps, visualizer, snippets, shortcuts.
Warnings in the menu that open something look like the menu's other links. `render-snippets.sh` draws all these places.
Checked: `./scripts/check.sh` green; pictures in English, German and Russian, light and dark.
Left: grey notes (`secondary`, 3.95 to 1) are macOS's own choice and stay. VoiceOver not tried. Not opened in a running app.

## 2026-12-23 — Switched-off rules cannot be run from outside (branch `fix/switched-off-rules`)

Done: D4 of the security audit (#39, ADR-0056). A link, a script, the command line or an AI agent cannot run a rule that is switched
off; the app itself can. Of several rules with one name, the first that is on is meant outside the app.
Checked: `./scripts/check.sh` green. Reviewed by an independent Claude Opus 5.6 (not the author; Gemini's quota is out, #129): no
serious finding; a Ukrainian word, a line in the ADR and a test case added.
Left: no link, HTTP or MCP transport exists yet, so this guards what comes. Before HTTP ships: may it switch rules on (noted at D3/D4)?
PR 145 was merged on the full local check after CI got no macOS runner five times (ADR-0023).

## 2026-12-23 — One list of all keyboard shortcuts (branch `feat/shortcut-list`)

Done: second criterion of #113. The window "Keyboard Shortcuts" lists rules with a keyboard trigger and macOS's own shortcuts (its
settings are only read), with search, a filter and what clashes marked: equal keys, macOS's shortcuts with fn, sequences, double
presses, keys pressed together, abbreviations and snippets. `render-snippets.sh` draws the windows light and dark.
Checked: `./scripts/check.sh` green; pictures in English, German and Russian. Reviewed by an independent Claude Opus 5.6 (not the
author; Gemini's quota is out, #129): shortcuts macOS has on by default were missing, a list of thousands of rules was slow, some clashes
were not marked; fixed with tests.
Left: the first criterion (hold Command to see the front app's menu shortcuts). Which macOS shortcuts are on by default was compared with
one Mac only. The rule editor does not warn about two abbreviations that differ only in capitals or in "start of a word" (#144). Not opened
in a running app yet. Oleh approved the window on 2026-12-23. GitHub gave CI no macOS runner four times that morning, so nothing was tested
there; if that goes on, the merge rests on the full local check of the same content (ADR-0023), and CI on main must pass before the next beta.

## 2026-12-23 — Leftovers of complex rules (branch `fix/rule-leftovers`)

Done: #136 and #137. A key recording ends when the rule's actions change in the file, so the key never lands in another action; its
notice also shows for rules made in this session. A rule with a number no type can hold (`1e999`) is kept as its text and written back
(ADR-0030 had it as an exception). A tap beside a resting finger, whose rule begins to apply late, counts fingers that lifted.
Checked: `./scripts/check.sh` green. Reviewed by an independent Claude Opus 5.6 (not the author; Gemini's quota is out, #129): two
actions with one identity and a save that took minutes with thousands of such rules, both brought in by this branch and fixed with tests.
Left: the first schema migration must keep such rules too (`JSONSerialization` refuses the whole file for one; noted in ADR-0030).

## 2026-12-23 — Snippets window, search panel, import and export (branch `feat/snippets-window`)

Done: second part of #109 (ADR-0054). The snippets window (list, editor, preview, warnings, snippets that wait for approval), the
action "Show snippets" with its search panel, import from CSV and JSON, export to JSON. Large imports write their approvals through a
queue; Quit waits for it, revocations first. Tests no longer follow the apps used on the Mac meanwhile.
Checked: `./scripts/check.sh` green. Two rounds and a last look by an independent Claude Opus 5.6 (not the author; Gemini's quota is
out, #129): a crash when the CSV sheet closed, keys held too long, a missed click after a choice; all fixed with tests.
Left: PR 139 was merged on a full local check, because CI got no runner (ADR-0023): CI has to pass on main before the next beta.
Nothing tried on a real Mac (list in the pull request). Known limits: Escape held after a choice reaches the app if the keyboard
module restarts meanwhile; Caps Lock tapped as Escape does not take a choice back; several texts completed by waiting keys each have
their own second.

## 2026-12-23 — Text triggers and snippets, core and engine (branch `feat/snippets`)

Done: first part of #109 (ADR-0054). Typing an abbreviation runs a rule or puts in a snippet, typed or pasted, with date, time,
clipboard and cursor. Only how far an abbreviation matches is remembered, never what was typed; without abbreviations no character is
read. Snippets live in `snippets.json`; one from outside waits for approval, and so does every rule that typing runs. The rule editor
has the text trigger; the snippets window, search panel, import and export come in the second part.
Checked: `./scripts/check.sh` green. Two rounds of review by an independent Claude Opus 5.6 (not the author; Gemini's quota is out,
#129): a lost clipboard, work in the key tap, an approval kept by an equivalent spelling (U+037E for a semicolon), two pastes in one
go; all fixed with tests that fail without the fix.
Left: nothing tried on a real Mac (typing into real apps, pasting and the clipboard coming back, input methods). Known limits: an
inline completion can leave a letter of the abbreviation (begin it with a sign, `;addr`); some terminals run each pasted line; a
program that writes the clipboard in the moment before the paste. An import approves each snippet with its own keychain write: to be
measured before the import window ships.

## 2026-12-23 — Gestures whose rule does not apply (branch `fix/gesture-claims`)

Done: #132. A gesture whose rules are all for another app or mode no longer takes the touch from one whose rule applies: each touch
is read by the gestures of the rules that apply now, and an undecided touch chooses again when the app in front or a variable
changes (a finger resting on a Magic Mouse, a click into another app). The visualizer says why such a gesture did not run.
Checked: `./scripts/check.sh` green. Two rounds of review by an independent Claude Opus 5.6 (not the author; Gemini's quota is out,
#129), the last fixes of round 2 by the orchestrator with tests that fail without them. Compared with a session armed with only the
applying rules over every recording and random changes: no difference; without limited rules the same as before.
Left: nothing tried on a real trackpad or Magic Mouse; by hand: a macOS swipe between Spaces with a rule for the app it leads to. A
hold is not begun by fingers that rested over 0.25 s before the app changed (on purpose).

## 2026-12-22 — Complex rules (branch `feat/complex-rules`)

Done: #108 (ADR-0053, approved by Oleh). Action "Press several keys" (up to 32, in order, needs approval); variables that rules
set or toggle (in memory, all off after a start and after Pause, listed in the menu with "Turn All Off"); conditions on variables
for every kind of rule, written so that older versions skip such a rule instead of running it without its condition.
Checked: `./scripts/check.sh` green. Four rounds of review by an independent Claude Opus 5.6 (not the author; Gemini's quota is out; loop brake after 3,
Oleh approved a 4th): a variable name could imitate other conditions in the approval list, misplaced conditions were ignored, a
recorded key in the wrong row, a crash while recording; all fixed with tests, the editor's in `AppCheck`. Run on both versions: rule
files without conditions read, written, matched and fingerprinted as on main; v0.1.0-beta.237 leaves conditional rules unread and
unchanged.
Left: nothing tried on a real Mac; #132 (gestures) before the next beta; Gemini has not read it (#129).

## 2026-12-22 — A crash while a shortcut is recorded (branch `fix/recording-crash`)

(Merged on the local check of c7da61c, no CI runner for two hours: ADR-0023, exception. The older Xcode of CI then could not start
`AppCheck`; the missing search path is set in `feat/complex-rules`.)

Done: #134, in v0.1.0-beta.195 and .237. Removing an action (or losing its rule) while its key was recorded cancelled the recording
from inside its own cancel, without end, and Dexterity quit. The recording now ends before the command is sent; a command nested
more than 16 deep is refused with an error instead of overflowing the stack. `AppCheck` (in check.sh and CI) drives the app's real
rule editor on an engine of fakes: 18 cases.
Checked: `./scripts/check.sh` green; found and reviewed by an independent Claude Opus 5.6 (Gemini's quota is out, #129).
Left: a hand check on a real Mac.

## 2026-12-22 — Panels that were empty, and the re-read of leader sequences (branch `fix/panels-and-leader`)

Done: #130. The window switcher (in v0.1.0-beta.195 and .237) and the new leader hint were measured after their sizing options were
cleared, so they were 0 x 0; one helper now measures and applies the size for all panels. German messages that were cut off wrap.
`PanelCheck` (in check.sh and CI) measures and draws every kind of panel content in English and German. From the re-read of #128: a
modifier pressed anew in a sequence is a shortcut, a taken key that is still held does not start typing after an end, hand-written
sequences without `modifiers` are read, a shortcut rule saved as `f13` keeps its approval and matches.
Checked: `./scripts/check.sh` green; found and verified by an independent Claude Opus 5.6 that ran the real panel code in seven
languages (Gemini's quota is out, #129); 1.17 million random key events with and without the new guard differ only in repeats.
Left: the panels seen on a real Mac (glass, full screen, VoiceOver); whether macOS keeps Hyper + W for itself.

## 2026-12-22 — Leader sequences with a hint (branch `feat/leader`)

Done: #107, second part (ADR-0052 part 2, approved by Oleh). A leader (for example Hyper + W) starts a short mode: the next keys
choose a rule and are not typed; a panel shows the rule names and the keys that can follow. It ends on a match, Escape, a key of no
sequence, 2 s per key (0.5 to 5 s, a setting) and every end of the key engine. A combination a rule already uses stays that rule's.
Checked: `./scripts/check.sh` green. Core and engine: Gemini, round 1. Its quota is out until 2026-12-24, so the editor, panel,
approvals and translations, and the second round, were read by an independent Claude reviewer. Found and fixed: a key left down
after a lost key-up inside the mode; saved shortcut rules on F13 to F20 that would have stopped matching. `KeyModelTests`: 100+
runs and one of 40000 rounds.
Left: nothing tried on a real Mac; the panel and the editor not looked at (German, VoiceOver, full screen); Gemini has not read the
second half.

## 2026-12-22 — Keyboard layers (branch `feat/layers`)

Done: #107, first part (ADR-0052, approved by Oleh): up to 8 layers in Settings → Keyboard. While a layer's key is held, the keys
it maps become other keys (H J K L = arrows, digits = F-keys), with modifiers if wanted; tapped alone it does nothing, types
itself or gives Escape. A new press of a key whose old press is still open closes the old one first, so a lost key-up heals.
Checked: `./scripts/check.sh` green; Gemini review of source and tests, three passes: a target left down with two keyboards, keys
swallowed after a password field, Caps Lock turned into F18 by a layer with no working remap, all fixed with tests that fail
without the fix; `KeyModelTests` with layers, two keyboards and ups that never arrive.
Left: nothing tried on a real Mac; the new settings not looked at in German; #127 (Hyper has the lost key-up weakness, also in
v0.1.0-beta.237).

## 2026-12-22 — Tap-hold, double press, keys together (branch `feat/tap-hold`)

Done: #106 (ADR-0051, approved by Oleh): tap-hold keys in Settings → Keyboard (a tap types the key, a hold = modifiers; safe
default: decided only when another key is pressed and released while held or the hold time, 0.2 s, ran out); rule triggers
`keyDoublePress` and `keyChord` (picked from lists), armed only while such a rule can run in the front app; a double press of a
modifier is an observer that holds nothing. The front-app check and the fire use one snapshot per event: a rule that cannot run
leaves its keys typed.
Checked: `./scripts/check.sh` green; Gemini review 2 rounds (round 2 in two parts, its diff was truncated): held modifiers on
double press and chords, stacked tap-hold keys, the modifier observer across apps, the one snapshot — fixed with tests that fail
without them; round 2 no blocker or serious, its minors fixed. `KeyModelTests` with posted modifiers fed back and `canFire`
flipping: 25 runs + one of 60000 rounds.
Left: nothing tried on a real Mac yet (tap-hold timing in real typing); the new views not looked at in German.

## 2026-12-21 — v0.1.0-beta.237 (branch `chore/status-beta-237`)

Done: `./scripts/release.sh beta` from main at b855fa1 (Oleh said yes): signed, notarized (Accepted, stapled), Sparkle-signed,
GitHub release https://github.com/OlehDemishev/dexterity/releases/tag/v0.1.0-beta.237 (pre-release), appcast updated. In it:
#67 remaps beside other apps', #103 Key Remaps sheet, #104 key engine, USB keyboard names (ADR-0049), #105 Hyper and Super.
Checked: the release and its zip on GitHub; the served appcast lists beta.237.
Left: hand checks on a real keyboard (Needs Oleh).

## 2026-12-21 — Hyper key and Super key (branch `feat/hyper-super`)

Done: #105 (ADR-0050, approved by Oleh): Settings → Keyboard. Hyper (Caps Lock by default, made F18 through hidutil beside the
user's and other apps' remaps; F13, F16, F17, F20) held = ⌃⌥⇧⌘ on every key, alone = Escape / nothing / the key, held alone
0.5 s = the modifiers. Super: held = the modifiers the user picks, tapped = its own key, a list of apps where it stays ordinary.
`KeyDecision.passAfter` puts held modifiers on typed keys; the arbiter knows what the user holds only from real modifier events.
Checked: `./scripts/check.sh` green; Gemini review 4 rounds (loop brake after 3, Oleh approved a 4th): stuck modifiers through
two keyboards, Dexterity's own posts in the system state, a blind lock screen, out-of-order Shift ups, all fixed with tests that
fail without them; round 4 no blocker or serious, its minor (an end's flags with two holders) fixed by the orchestrator with a
mutation-checked test. `KeyModelTests` (random, two keyboards, left modifiers, blind gaps) 22 runs + one of 20000 rounds.
Left: nothing tried on a real Mac yet; the Keyboard tab not looked at in German.

## 2026-12-21 — Keyboard product names in the Key Remaps sheet (branch `feat/keyboard-names`)

Done: ADR-0049 (PR #120, approved by Oleh) and PR #122: a USB keyboard is listed by its product name ("MX Keys (USB)"), read from
the IORegistry (`kIOHIDProductKey`) only while listing, kept in memory only. Bluetooth, built-in and other keyboards keep their
numbers: over Bluetooth `Product` is the device's Bluetooth name (seen on this Mac read-only: it holds the owner's first name), noted
in the ADR. Also #121: the key watch timing test had no room for a slow CI runner (main was red).
Checked: `./scripts/check.sh` green; Gemini review round 1 (its blocker confirmed with `hidutil list`, fixed); the leak tests run
the sheet's commands and the problem report through the engine and scan every file of the config folder.
Left: the IORegistry read of a real USB keyboard's name not checked by hand (this Mac has none plugged in).

## 2026-12-21 — Key remaps in the Rules window, per keyboard (branch `feat/remap-editor`)

Done: #103 (PR #119): a "Key Remaps…" sheet of the Rules window: one key becomes another, ready-made choices (Caps Lock →
Escape or Control, swaps, Command ⇄ Option for a PC keyboard), each for every keyboard, the built-in one or one external keyboard
(vendor and product numbers only, ADR-0035). Stored as the keyboard module's option `keyRemaps`; the older `hidRemaps` still reads
as every keyboard and is replaced at the first save. Applied through `HIDRemapController` (#67), so other apps' mappings stay.
Checked: `./scripts/check.sh` green; Gemini review rounds 1-2 (the last with no blocker or serious finding), its two minors fixed by
the orchestrator with tests that fail without the fix; `hidutil list` read-only on this Mac for the Built-In column.
Left: the sheet not yet seen on screen (German length check); the built-in target on a real MacBook unverified; remaps need the
keyboard module running (Accessibility), as before; a keyboard connected later gets its remaps at the next save or start.

## 2026-12-21 — The key engine, and remaps beside other apps' (branches `feat/key-engine`, `fix/hidutil-coexist`)

Done: #67 (PR #117): Dexterity's hidutil remaps live beside other apps' (BetterDisplay's): per-keyboard groups in the marker,
only our entries cleared, a key another app maps is not taken and the menu says so. #104 (PR #118, ADR-0048): `KeyArbiter` +
`KeyEngine` on the input thread, armed only by rules (none yet: #105/#106 add recognizers); unarmed, the tap is the old
key-down-only path. Every end (stop, Pause, sleep, reload, Secure Input, tap disabled, keys that may not wait, Quit) lets go of
what it holds, in order through the tap proxy, with the modifiers really down.
Checked: `./scripts/check.sh` green on both; Gemini review rounds 3 (#67) and 4 (#104), the last ones with no blocker or serious
finding (owner approved one pass past the loop brake on each); each fix of #104 has a test that fails without it; the random key
model test 10+ seeds; the real hidutil mapping of this Mac read-only before and after, unchanged.
Left: a failed clear of our remaps is only logged (no menu text until the next start); a recognizer has no clock, so a tap-hold
that must decide "held long enough" with no further key needs `now` (#106); no hand check of either yet (nothing user-visible
in #104).

## 2026-12-21 — Step 3 planned, v0.1.0-beta.195 released (branch `docs/step-3-plan`)

Done: released v0.1.0-beta.195 with the owner's yes: everything of the trackpad section since beta.30. Wrote `docs/plan/step-3.md`
from the specification's "Keyboard" table (every row of it, ADR-0009) and opened #103-#114 in milestone "Step 3 — Keyboard"; #67 moved
there. The roadmap's step 3 lists the rows it had left out. The website (separate session) is postponed by the owner.
Checked: release.sh ran every check (check.sh, signatures, notarization, the appcast verified with our key); the feed serves the new item.
Left: Magic Mouse (#63) still waits for a real mouse; the open points of #93.

## 2026-12-21 — Second round of the trackpad hand test (#93, branch `docs/hand-test-2`)

Done: with a test set of rules (five fingers sideways switch apps with macOS's switcher), the owner tried switching apps, cancelling with a key,
Control held, palm rejection, haptic feedback with another app in front and a shape of his own, and said "everything seems to work". Ticked in #93;
#60 closed (all of ADR-0044 merged and tried). His rules were switched back; `rules/default.json` is unchanged. Palm rejection and haptic feedback stay
switched on as he left them; his own shape and the rule "Open Safari" made in the test set stay in `shapes.json` and `rules/trackpad-test.json`.
Checked: no crash report and nothing unusual in the app's log.
Left: a forced quit in the middle of the gesture was not tried; pause, sleep and German windows (#93).

## 2026-12-20 — Switch apps with macOS's own switcher (#90, branch `feat/switch-apps`)

Done: step 4 of ADR-0044. "Switch windows" has a choice: windows in Dexterity's list (the default, unchanged) or apps with macOS's app
switcher. For the second one Dexterity holds a synthetic Command key during the gesture. One worker alone presses and lets go of it; its own wait
is the watchdog; a marker file lets the next start let go of it after a crash. A key typed during the gesture cancels it and is swallowed.
Checked: measured on this Mac first (the switcher answers; after `kill -9` Command stays down). check.sh; 12 loaded runs of the switching tests,
95 tests each, without a failure; a randomized model test. Four rounds and four reviews by Gemini: the first two designs could leave Command down and were
replaced; the last review found nothing serious, its two minor points are fixed with tests.
Left: not tried by hand, German texts not seen; a Dexterity killed in the middle of the gesture leaves Command down until Dexterity starts again
(probably one press of Command is enough, not tried).

## 2026-12-19 — First round of the trackpad hand test (#93, branch `docs/hand-test-result`)

Done: the owner went through 18 points with a separate set of 34 rules that mostly only show the gesture's name, then said "everything
seems to work", without answers per point. Points asked and covered by that are ticked in #93; points that asked more were split.
His own rules were switched back afterwards; `default.json` and `config.json` are byte for byte as before.
Checked: no crash report and nothing unusual in the app's log during the test.
Left: palm rejection and haptic feedback were never switched on (config.json did not change) and no own shape was saved (no shapes.json),
so these three are still untried; so are sensitivity steps, pause and sleep in the middle of a gesture, and the German windows.

## 2026-12-19 — Sensitivity, palm rejection, haptic feedback (#62, branch `feat/fine-settings`)

Done: ADR-0047. Seven kinds of gesture have five steps each, the middle one is exactly today; the pause of a double tap has a
slider. Palm rejection (off at first) leaves out contacts larger than any recorded finger; one that lands small and grows starts the touch
over, a finger that becomes a palm later ends the gesture. Haptic feedback (off at first) when a trackpad rule ran, and at each step of a
slide. Three-finger drag is shown as macOS has it, with a button to its settings. The raw numbers moved under "Exact Values".
Checked: check.sh; at every step of every kind no recorded touch that fires nothing today fires anything; palm rejection changes none of
the recordings; 40 loaded runs of the engine tests; Gemini's review (three serious points about growing palms, all fixed) and own review.
Left: no real palm is recorded, its limits are guesses; whether macOS plays haptics for an app in the background is not known; nothing tried
by hand, the settings not seen yet (#93). Two-finger pinches and rotations can be made easier only a little, or scrolling would fire them.

## 2026-12-19 — Shapes of one's own (#96, branch `feat/own-shapes`)

Done: step 2 of ADR-0046. "New Shape…" in the rule editor records up to three drawings, live on the sheet, with a name and "Only in
the direction I drew it"; own shapes are chosen, changed and deleted beside the ready-made ones. They live in `shapes.json`, read shape
by shape: one that cannot be read is kept and never used; at most 24 are used. A shape that looks like a known one is warned about before
saving, and so are two rules whose shapes look alike. While the sheet is open no rule runs; every way it ends gives the rules back.
Checked: check.sh; the real touches stay no shape with own shapes armed; 184 loaded runs of the engine tests; Gemini's review and own review
(no blockers; all points fixed: the main one, pointing at Save with one finger was recorded as a drawing).
Left: not tried by hand, the sheet has not been seen in the running app (#93).

## 2026-12-19 — A drawn shape runs a rule (#94, branch `feat/shapes`)

Done: step 1 of ADR-0046. Eight ready-made shapes (circle, triangle, square, check mark, caret, zigzag, L, S) run a rule, drawn with
one finger while modifier keys are held, or with 3, 4 or 5 fingers; each rule chooses. A drawing is compared once, at its end, with every
known shape, and only the best one can fire. With no shape rule nothing is read or decided otherwise. The editor shows the shape
drawn; the Touch Visualizer shows the path and why it was or was not a shape.
The spread (#91, PR #92) was merged without a hand try: Oleh wants one test of the whole section at its end (#93).
Checked: check.sh; none of 254 real touches is a shape, also with the keys held, and every other gesture fires as before; synthetic
drawings; Gemini's review and own review (two serious points, fixed: a drag could be a drawing, keys were read for the visualizer alone).
Left: no shape drawn by a real hand yet; all limits are guesses. Own shapes are the next step.

## 2026-12-19 — CI builds with the newest Xcode of the runner (branch `chore/ci-xcode`)

Done: CI used the runner's default Xcode 16.4 (Swift 6.1). Its compiler gave up on two test expressions that Xcode 27.3 takes at once,
and it left out the code for macOS 26 and later. It now selects the newest released Xcode installed on the runner and prints the list.
Checked: the pull request's own CI run.
Left: the runner's newest Xcode may still be older than the Mac mini's.

## 2026-12-18 — Volume and brightness follow a spread with 2-5 fingers (#91, branch `feat/spread`)

Done: step 5 of ADR-0044. Fingers move apart or together and volume, brightness or the window selection follows; apart is more, a
doubling of the distance is the full range. It begins on the frame its pinch would be recognized, by the same code (`PinchMeasure`);
where the rule does not apply, the pinch fires as before. One condition more than the pinch, found with the real recordings: a touch that
has already turned like a rotation never becomes a spread (three real rotations draw the fingers together at their end). A finger that lands
in the very frame others lift now interrupts a slide, a turn and a spread alike, so it never picks a window.
Checked: check.sh; all nine real pinches begin their spread and fire their pinch when refused; no other real touch begins one;
Gemini's review (no blockers; its points fixed); own review.
Left: not tried by hand yet. The real pinches all have two fingers, none of 3-5 is recorded. Two fingers zoom in apps at the same time, and
four and five start Apps / Show Desktop unless macOS's gesture is off; the editor warns.

## 2026-12-18 — A slide or a turn switches windows (#88, branch `feat/switch-windows`)

Done: step 3 of ADR-0044. While the fingers slide or turn, a panel shows the open windows of this Space and the selection follows, eight
steps per full range; lifting the fingers brings the selected window to the front. A rule can ask for a short rest before the lift instead.
Every other end (another finger, Escape, Pause, sleep, a reload, Quit, the watchdog) closes the panel and changes nothing. The window that
was listed is raised, never another one of the app; titles come from Accessibility, are never kept or logged, and Screen Recording is
not needed. A ready-made rule, off: switch windows with a 5-finger slide left and right. Also two small fixes to the slide of #84: the
visualizer's sentences for one finger, and no warning about slides and turns that are never armed.
Checked: check.sh; two rounds of Gemini's review and own review (14 and 7 points, fixed); finding windows by place and size compared,
read-only, with the real windows on the Mac mini: the right one each time, with a minimized Safari window 1 pt beside the visible one.
Oleh tried the 5-finger slide on the Mac mini: works.
Left: the turn, the edge slide, the rest before the lift and 3 and 4 fingers not tried by hand; German texts in the panel not looked at. Escape works only while the keyboard
module runs. macOS's own app switcher is the next step.

## 2026-12-18 — Volume and brightness follow a turn with 2-5 fingers (#86, branch `feat/turn`)

Done: step 2 of ADR-0044. Fingers turn like on a knob and volume or brightness follows, clockwise is more, 120° is the full range. It
begins on the frame its rotation would be recognized, by the same code (`RotateMeasure`); where the rule does not apply, the rotation
fires as before. A ready-made rule, off: volume with a 3-finger turn; someone who already has rules finds it under Add Ready-Made Rule.
Checked: check.sh; all 19 real rotations begin their turn and fire their rotation when refused; no other real touch begins one;
Gemini's review (no defects); own review.
Oleh tried the 3-finger turn on the Mac mini: works.
Left: 2, 4 and 5 fingers not tried by hand. One natural turn covers 75-118 % of the range with two fingers, 71-79 % with three, 35-45 % with five:
whether the range should depend on the finger count is for the try to show. No 4-finger rotation is recorded.

## 2026-12-18 — Volume and brightness follow a slide with 3-5 fingers (#84, branch `feat/slide`)

Done: step 1 of ADR-0044. A rule with a slide of 3, 4 or 5 fingers, up and down or left and right, changes volume or brightness while
the fingers move; 60 mm is the full range. It begins on the frame its swipe would be recognized; in an app where the rule does not
apply, the swipe fires as before. The pointer is held only by the edge slide; the watchdog guards every slide. The editor warns about
macOS's gesture and about a swipe rule the slide takes over; the Touch Visualizer shows the progress and how it ended.
Merged before this: all the stacked gesture PRs (#74, #75, #76, #77, #81, #83) and ADR-0044 (#78).
Checked: check.sh; every real 3 and 4 finger straight swipe begins its slide and fires its swipe when refused; Gemini's review (no
blockers, two notes, one fixed, one not a defect); own review (a finger replaced between two frames made the level jump; fixed).
Oleh tried the five-finger slide on the Mac mini: works.
Left: 3 and 4 fingers and brightness not tried by hand; no real recording of a slide that goes on, none of five fingers. With no rotation rule on, a turn of 3 or 5
fingers can begin a horizontal slide, as it can be a swipe today.

## 2026-12-18 — ADR-0044 accepted, with every variant as a setting (#60, branch `docs/adr-continuous`)

Done: by Oleh's decision the variants the draft chose between are all offered: the gesture and finger count in the trigger;
volume, brightness or switching in the action; switching by Dexterity's own list of windows (default) or by macOS's Command-Tab;
picking by lifting (default) or only after resting. Command-Tab holds a key, so it has its own watchdog, crash marker and release
on every end, and ships only if measured safe. Five implementation steps; the first is #84.
Checked: a document only; check.sh on the branch it is merged with.
Left: no code yet.

## 2026-12-18 — Gestures tuned to Oleh's first recordings (#82, branch `feat/tune-gestures`)

Done: the first run of the gesture check (53 of 58 steps, Magic Trackpad) set thresholds. Rotations may draw the fingers together by
up to 35 % (two of ten were read as a pinch); with two fingers both must move, so a thumb at rest beside a pointing finger is no
rotation; diagonal swipes count from 20° off straight (25° before). A reason never shows a missed value as its limit. 132 real
touches are new tests. Oleh approved ADR-0040, 0041, 0042, 0043 and 0045 and asked to go on without the remaining hand check.
Checked: check.sh, CI, Gemini's review; in the run no gesture fired in the eight steps where none should.
Left: not reached in the run: Pause while a click is held, the menu bar icon, resting fingers + mouse click, Force Click, hold and
Pause. Not recorded: taps beside resting fingers, double taps, late scrolls and arc scrolls (made another way than asked), the built-in trackpad.

## 2026-12-18 — The gesture check's window looked at and clicked through (branch `feat/gesture-check`)

Done: the note field says "Note (optional)" (it said only "Optional", in six languages too); the results
name the macOS version in numbers (it came in the system's language).
Checked: a separate test copy of the app (fake trackpad, temporary settings, never committed) walked all 58
steps with clicks on the real buttons, in Russian and German: nothing cut off or scrolling; a 4-finger-tap rule
never ran in an automatic step, ran in all seven manual ones, and again after the end, after Stop and after the
window closed; results and recordings written each time. `./scripts/check.sh` green.
Left: real fingers, clicks and the menu bar can only be tried by hand.

## 2026-12-18 — A guided gesture check in the Touch Visualizer (#79, branch `feat/gesture-check`, on top of `feat/hold-tiptap`)

Done: "Check Gestures…" in the Touch Visualizer window: 58 steps (233 automatic touches and 7 tried by hand) that ask for one
gesture at a time, judge each touch from what the visualizer's own check recognized, record each step's touches under its fixture
name and save `results.json` / `results.txt` per run in `recordings/checks/<run>/`. A step arms its triggers only in the
visualizer's check; the user's rules are held back during automatic steps by a flag of its own, never by his Pause, and the menu
says so (ADR-0045, proposed).
Checked: check.sh; tests that the same frames fire the same with and without a step armed, that every way a run ends gives the
rules back, and that only valid run names reach the file system. Own reading of the engine side; Gemini's cross-review.
Left: nothing tried on hardware, the window not looked at in German; double taps and clicks with 3-5 fingers are only watched,
not judged. Cannot merge before PR #74-#77.

## 2026-12-18 — Gemini's reviews of rotations and holds, after its quota reset (#59, #57, branch `feat/hold-tiptap`)

Done: rotations (on `feat/rotate`, merged up): a frame whose fingers are too close to their centre is no reference for the next
turn (fingers jittering together and back added up to a rotation), and the visualizer's check arms exactly the rotations the
rules have. Holds and taps beside resting fingers: the resting fingers must press and be no larger than a finger (a finger
leaving with the tapping one, a hovering finger and a resting palm fired a tap beside), the check arms exactly the sides the
rules have, and fingers that never pressed are no longer explained as "landed apart".
Checked: each fix by a test seen failing first; check.sh on `feat/rotate` and on `feat/hold-tiptap`. Reviews posted on PR #76, #77.
Left: on wide trackpads a careless turn can still fire a pinch where both rules exist (the pinch is normalized; ADR-0042,
known limit). Nothing of the four gesture PRs is tried on hardware.

## 2026-12-18 — ADR-0044 proposed: gestures that follow the fingers (#60, branch `docs/adr-continuous`)

Done: the ADR that #60 asks for before code: three held triggers (slide with 3-5 fingers, turn, spread) that start on the frame
their discrete twin would fire, `adjustLevel` and a new `switchWindows` as the continuous actions, one continuous gesture at a time,
window switching through Dexterity's own list so that no key is ever held down, four implementation steps.
Checked: a document only; the code tree is the one of `feat/hold-tiptap`.
Left: five questions for Oleh at the end of the ADR; no code until they are answered and the stacked PRs are tried.

## 2026-12-18 — Holds and taps beside resting fingers (#57, branch `feat/hold-tiptap`, on top of `feat/rotate`)

Done: a hold trigger for 2-5 fingers that land together and rest still for 0.6 s, fired while they are down by a timer on the input
thread that every stop, reload, pause, sleep and device change drops; a tap beside 1-3 resting fingers, left or right, fired at the
tapping finger's lift. Armed per finger count: without such rules recognition is unchanged, and taps and swipes are not later
(ADR-0043, proposed).
Checked: check.sh; every fixture with the new triggers armed. Finding, kept and named in a test: the two real resting hands of
five fingers fire a 5-finger hold (they land within 0.03 s and stay still for seconds), so the editor warns on every hold rule.
Own reading of the timer and its ways to end. Gemini's review could not run (quota) and is still owed.
Left: nothing tried on hardware; every threshold is a guess; no recordings of holds or taps beside resting fingers. One time for
all hold rules; one tip-tap per touch. Cannot merge before PR #74, #75 and #76.

## 2026-12-18 — Rotations with 2-5 fingers (#59, branch `feat/rotate`, on top of `feat/swipes`)

Done: a rotate trigger, clockwise and counterclockwise, 2-5 fingers, fired once when the fingers turned 25 degrees around their
centre while the centre moved little (arc at least 0.7 of its travel), the spread changed under 25 % and nothing clicked. Armed per
finger count: without a rotate rule recognition is unchanged. The Rules window warns about macOS's Rotate (two fingers); the Touch
Visualizer explains the misses (ADR-0042, proposed).
Checked: check.sh; every fixture replays the same with rotations armed and fires nothing with only rotations armed; the largest
turn in a real scroll is 25.2 degrees and only the arc-to-travel test keeps it out. Own review: one wrong explanation fixed with a
test. Gemini's review could not run (quota) and is still owed.
Left: nothing tried on hardware; every threshold is a guess, no recordings of rotations exist. Known risk (in the ADR): a resting
thumb and a pointing finger look like a pivot rotation. Cannot merge before PR #74 and PR #75.

## 2026-12-18 — Diagonal swipes and swipes in from an edge (#58, branch `feat/swipes`, on top of `feat/clicks`)

Done: four diagonal directions for swipes with 3-5 fingers: only while a diagonal rule exists for a finger count is its circle
split into eight (straight within 20 degrees, diagonal from 25, nothing in between); without one, recognition is the old code path.
Two-finger swipes in from each edge, decided by where the fingers landed (the tap zones' strips). The Rules window warns about
Notification Center and swipe between pages; the Touch Visualizer explains the new misses (ADR-0041, proposed).
Checked: check.sh; an angle grid against a copy of the old decision; every fixture replays the same with the new triggers armed;
Gemini's review (one finding: the visualizer armed diagonals always and could misexplain a straight swipe; fixed with a test).
Left: nothing tried on hardware. All new thresholds are guesses; no recordings of diagonal or edge swipes exist (list in
`Fixtures/touches/README.md`). A swipe in from the top or bottom edge can fire on an ordinary scroll that starts there.
Cannot merge before PR #74.

## 2026-12-18 — Clicks, Force Click and a middle click (#56, branch `feat/clicks`)

Done: physical clicks of the trackpad with 1-5 fingers as triggers, with the zones of taps; Force Click; a Middle click action and
two ready-made rules (off). A rule may run instead of the normal click: the down and its up are kept back together, decided once
at the down, and everything that is unsure lets the click through (ADR-0040, proposed). A click counts as the trackpad's only by
the event's touch subtype (measured on the Mac mini: 3 for the trackpad, 0 for a mouse) with fingers in contact. While macOS's
tap to click, three-finger drag or dragging is on, or System Settings is in front, no click is kept back, and the editor says so.
Checked: check.sh; Gemini's review four times (8, 6, 3 and 1 findings, each fixed with a test that fails without the fix).
Left: nothing tried on hardware yet. Not measured: clicks macOS makes without the button (those settings are off on the Mac mini),
whether a two-finger press reports pressure, the built-in trackpad's subtype, Input Monitoring for the pressure tap. All click
thresholds are guesses until recordings exist. The loop brake stopped the work once (three rounds); Oleh allowed a fourth.

## 2026-12-18 — Models of the agent roles changed (ADR-0025, branch `docs/agent-models`)

Done: by the owner's decision the orchestrator is Claude Opus at high effort and the implementer Claude Sonnet, from the next
task on; ADR-0025 and `docs/agents/ORCHESTRATOR.md` say so. Gemini's cross-review is unchanged.
Checked: documents only; check.sh.
Left: #79 (the guided gesture check) was already given to Opus and is finished by it.

## 2026-12-18 — A test that failed once on CI (branch `fix/flaky-hidutil-timeout-test`)

Done: `testARunThatTimesOutIsEndedBeforeTheNextOne` gave its script 0.5 s to start; a busy CI runner ended it before it wrote its
pid, and the check of PR #72 failed once on reading that file. The timeout is 3 s now; what the test checks is unchanged.
Checked: check.sh, CI.
Left: nothing.

## 2026-12-18 — Taps with 1 and 2 fingers, double taps, corners and edges (#55, branch `feat/taps`)

Done: taps with one and two fingers that a click, pointing, scrolling or a palm do not fire; double taps, where a single tap waits
only where a double-tap rule applies in the app in front; eight corner and edge tap zones. A rule for a corner or an edge does not
change what rules for parts and quarters match. The Rules window warns about tap to click and smart zoom (ADR-0039, accepted).
Checked: check.sh, CI, Gemini's review twice (six defects fixed, each with a test that fails without the fix), every fixture
replayed with the new triggers armed.
Oleh tried the taps on the Mac mini: they work.
Left: all thresholds for one and two fingers are guesses until real recordings exist.

## 2026-12-17 — Brightness keys where macOS has no brightness (#69, branch `feat/brightness-keys`)

Done: on a Mac whose display macOS cannot adjust (a Mac mini with a monitor), the left edge slide presses the brightness keys F14 and
F15 while BetterDisplay runs, 16 presses for the full slide. No percentage of our own is shown, since the level cannot be read there.
Settings name the app. A display macOS can adjust works as before (ADR-0038, accepted).
Checked: check.sh, CI, Gemini's review (five findings, two fixed), tests with fakes only.
The first try did nothing: keys went out without the Fn flag a real F14 carries, and hot keys compare it. Fixed for every key Dexterity
presses, so shortcuts in rules with function keys and arrows now match too.
Oleh tried it on the Mac mini with the LG: works.
Left: the built-in display of a MacBook.

## 2026-12-17 — Touch Visualizer (#54, branch `issue/54-touch-visualizer`)

Done: a window (menu, Settings → Gestures) that draws the trackpad with the fingers live, the zones and the edge strips, and says in
plain words what was recognized and whether a rule ran, or why nothing was recognized. Touches can be recorded there under a name.
It only watches: nothing it does changes which rules run, and nothing is kept (ADR-0037, accepted).
Checked: check.sh, CI, Gemini's review twice and the orchestrator's (11 defects fixed, each with a test where one is possible), renders in German and Russian.
Oleh tried it on the Mac mini: works.
Left: sleep and a switch of user with the window open.

## 2026-12-17 — Edge sliders for brightness and volume (#65, branch `feat/edge-sliders`)

Done: one finger that lands on the very edge of the trackpad and slides changes a system level while it moves: left edge
brightness, right edge volume. The first continuous gesture (ADR-0036, accepted by Oleh). Off by default; existing rules files are
not changed. The pointer stays still during a slide and is freed on every way out, also by itself after a crash.
Checked: check.sh, CI, Gemini's review twice. Oleh on the Mac mini with the Magic Trackpad: volume follows the finger. The first way
to hold the pointer failed with another app in front (it moved 474 and 722 pt); the new one was measured at 1 pt and confirmed by
Oleh. The edge strip was too narrow: 12 mm instead of 8.
Left: brightness on a real MacBook; recordings of edge slides and of touches near the edge that must not start one, to tune the
thresholds; displays and sound outputs macOS cannot control (the LG monitor) are left alone.

## 2026-12-17 — Trackpads that connect and disconnect (#53, branch `feat/touch-devices`)

Done: Dexterity notices a trackpad that connects, disconnects or wakes, without a restart; every device has its own touch session;
frames carry the device, finger size and phase (ADR-0035, accepted by Oleh). Touch recordings no longer keep an absolute time after the
first frame. New issues: #65 edge sliders (requested by Oleh), #67 key remaps against other apps'. #63 Magic Mouse postponed: no mouse.
Checked: check.sh, CI, thread sanitizer; Gemini's review found that a lift during a disconnect could still fire a tap: fixed, with a
test that fails on the old code. Oleh switched the Magic Trackpad off and on: the 4-finger tap works without a restart.
Left: two devices at once and sleep on the MacBook Air.

## 2026-12-17 — Third public beta, v0.1.0-beta.30, and the plan of Step 2 (branch `docs/step-2-plan`)

Done: v0.1.0-beta.30 published from b2afb25 at Oleh's request: language picker and Russian (#51). Step 2 split into issues #53–#63
(`docs/plan/step-2.md`).
Checked: the published zip is the one built here; Developer ID, timestamp, hardened runtime, stapled, accepted by Gatekeeper,
both architectures, seven languages; the feed offers it on the beta channel. Oleh switched the language in the running build on
the Mac mini. Dexterity also started by itself there after the Mac restarted (launch at login).
Left: the first in-app update, on the MacBook Air.

## 2026-12-17 — Language picker and Russian (#51, branch `feat/language-picker-russian`)

Done: Settings → General → Language: "Same as macOS" and seven languages, the same setting as the per-app language in System
Settings; Restart Dexterity asks first when a rule or a problem report has unsaved text. Russian is the sixth translation, with
macOS's own terms. ADR-0013 amended.
Checked: check.sh, CI; Gemini's review: a cancelled restart no longer reopens the app at a later Quit, a moved app is found by its
bundle id, unsaved rule and report text are both named in the question, about 25 Russian texts reworded. Its other macOS terms
were not taken: System Settings itself uses the ones in the catalog.
Left: System Settings showing the choice made in Dexterity (look by hand).

## 2026-12-17 — Second public beta, v0.1.0-beta.28 (branch `docs/status-beta-28`)

Done: v0.1.0-beta.28 published from 79c3584 with Oleh's go-ahead: rules from outside wait for approval (#38), hardening from
#39 (D5, D6), translated errors in the Rules window.
Checked: the published zip is the one built here; Developer ID, timestamp, hardened runtime, stapled, accepted by Gatekeeper,
both architectures, six languages, profile valid until 2044. Before the release, in the running local build on the Mac mini: a rule
added to the file waits and the menu says so, runs after Approve and after a restart, waits again after an outside change, and
can be deleted.
Left: the first in-app update (beta.22 to beta.28) on the MacBook Air.

## 2026-12-17 — Rules from outside wait for approval (branch `feat/confirm-outside-rules`)

Done: #38 (ADR-0034). A rule that runs code or presses keys and was added or changed outside the app does not run until the user
approves it in the Rules window, which shows all of it, hidden characters included. Only the window can approve. Waiting rules are
read-only in the editor. If approvals cannot be kept, they hold until Dexterity quits. Two rules with one id get separate ids.
Errors of the Rules window are translated. All new texts in de, fr, uk, pl, es.
Checked: `./scripts/check.sh`; two rounds of Gemini and orchestrator review (the first version could be bypassed by copying a
waiting rule or with two rules of one id; fixed, with tests that fail without the fix); renders of the window in all languages at
two widths; CI on PR #49.
Left: engine, window and real keychain together were not tested in one signed build yet. No native speaker has read the texts.

## 2026-12-17 — Store for rule approvals (branch `feat/rule-approval-store`)

Done: first step of #38 (ADR-0034): the fingerprint of what a rule does, and a store for approvals in the team's data protection
keychain group. `release.sh` refuses a build without a valid Developer ID profile. Builds without a team leave the group out.
Xcode registered the app id and this Mac and made two profiles in the Apple account. Also: Oleh opened v0.1.0-beta.22 on the
MacBook Air, #11 is closed.
Checked: approvals can be written, read and deleted by a development build and by a notarized one; programs with another signature
get an error; `./scripts/check.sh`; Gemini and orchestrator review (the first version of the release check accepted a development
profile); CI on PR #48.
Left: the engine does not ask yet. A build by another paid team is untested. Accessibility may have to be granted once more after
the next local build.

## 2026-12-17 — Decision on rules from outside the app (branch `docs/adr-0034-confirm-outside-rules`)

Done: ADR-0034, approved by Oleh: rules that run code or press keys and were added or changed outside the app wait for the user's
approval in the Rules window (#38). No code yet.
Checked: text only; CI on the pull request.
Left: the first step is to prove that a notarized build can keep the approvals in the data protection keychain.

## 2026-12-17 — One release at a time (branch `fix/release-lock`)

Done: `release.sh` takes a lock shared by all worktrees and refuses a second run, dry runs included (#44). Two sessions had
released the first beta at the same time and one deleted the other's build; the published beta was not affected. The tag is
checked again right before publishing.
Checked: `./scripts/check.sh`; `release_test.sh` 20 times in a row and 20 times under load; Gemini and orchestrator review
(the first version could steal a live lock from a shell with another language or time zone); CI on PR #46.
Left: a process paused for over a minute in the middle of taking over a dead lock could still remove a newer one; accepted.

## 2026-12-17 — Key remaps after a crash, size limit for config files (branch `fix/audit-hardening`)

Done: two items of #39. D5: key remaps made with `hidutil` that a crash left on are cleared at the next start; a marker file
in `state/` tells them from remaps the user set elsewhere. D6: config and rules files over 10 MB are treated as broken, moved
to `backups/` unread. Also fixed: a broken file that could not be moved to `backups/` was overwritten with the defaults.
Checked: `./scripts/check.sh`, Gemini and orchestrator review (the first version missed leftovers after a clock change), CI on
PR #45. `hidutil` itself was never run by the tests.
Left: the steps with real key remaps in PR #45 are not tried on a Mac. Open in #39: D4, D2 and D3 (before MCP or HTTP), D7.

## 2026-12-17 — First public beta (branch `chore/beta-1-status`)

Done: `./scripts/release.sh beta` published v0.1.0-beta.22 (build 22, commit 5bccf18) as a GitHub pre-release and added
the first item to the update feed, on the beta channel. Oleh gave the go-ahead.
Checked: dry run, then the real run, both with the full `./scripts/check.sh`. The published zip was downloaded again: same
checksum as the local build, notarized and stapled, accepted by `spctl`, arm64 and x86_64. The feed is live and its signature
verifies.
Left: opening it on a clean Mac (MacBook Air). An update from inside the app cannot be tried until there is a second beta.

## 2026-12-17 — Five languages (branch `feat/translations`)

Done: the app is translated into German, French, Ukrainian, Polish and Spanish (#41); macOS picks the language, also per
app. Requested by Oleh now instead of after 1.0, ADR-0013 amended. New rule from Oleh in the Definition of done: every
feature and update ends with its translations. Tests fail when a language misses a text or a placeholder differs.
Checked: `./scripts/check.sh`; every window and settings tab rendered in every language; system terms looked up in macOS
itself; Gemini reviewed each language and the code; orchestrator review; a Release archive contains all languages; CI on PR #42.
Left: no native speaker has read the texts yet (Oleh: Ukrainian). The per-app language in System Settings is not tried.

## 2026-12-17 — Security audit before the first beta (branch `chore/security-audit`)

Done: `docs/SECURITY-AUDIT.md` covers the shared checklist and the risks of this app. Fixed with tests: text from rules used
as a log format (could crash), profile names that led outside the rules folder, `file:` links not counted as running code,
release.sh building on a tampered or missing update feed, key remaps left on after Quit.
Checked: `./scripts/check.sh`; gitleaks over the whole history (only the public update key); the signed Release build read-only;
Gemini cross-review (11 findings, fixed or answered) + orchestrator review; CI on PR #37.
Left: #38 (accepted by Oleh for betas) and #39. No external penetration test. Quit clearing the remaps is not tried on a real Mac.

## 2026-12-17 — Quit rule off for new users (branch `fix/quit-rule-off-by-default`)

Done, decided by Oleh: the default "Quit app" rule (4-finger tap) is off on a new install, so nobody quits an app by
accident. Existing rules files are not changed. Also decided: the beta ships with the README warning about untrusted rule
files; confirming rules with code that were added outside the app comes before the first stable release (#38).
Checked: a test that no rule that closes something or runs code is on by default; `./scripts/check.sh`; CI on the PR.
Left: nothing.

## 2026-12-17 — User README (branch `docs/user-readme`)

Done: the README is written for users: what works today, install, updates, permissions, privacy, reporting a problem, known
limits, uninstall, what is not there yet. The Accessibility text in Settings no longer claims that quitting by gesture needs
it. Oleh stored the notary profile on the Mac mini.
Checked: every feature, label and default in the README against the code; links; `./scripts/check.sh`; Gemini cross-review +
orchestrator review; CI on PR #36. `release.sh beta --dry-run` passed on main: 0.1.0-beta.18, signed with the same cloud-managed certificate.
Left: notarization itself runs for the first time with the real beta. Intel and Magic Mouse are untested.

## 2026-12-17 — Cloud signing for releases (branch `chore/cloud-signing`)

Done: `release.sh` signs with the team's cloud-managed Developer ID certificate through Xcode's Apple account; Apple keeps
the private key. ADR-0028 amended (approved by Oleh). Xcode created the certificate in a trial export; it is valid until
2028-01-16.
Checked: a trial Release archive exported with the same options passed `verify_app_signatures` (app and Sparkle's parts);
nothing was published; `./scripts/check.sh`; Gemini
cross-review; CI on PR #35.
Left: `release.sh` itself has not run yet, not even `--dry-run`: its preflight needs the notary profile.

## 2026-12-17 — Touch fixtures from real fingers (branch `issue/4-touch-fixtures`)

Done: Oleh's Magic Trackpad recording is split into 122 fixtures (4-finger taps on the upper and lower part, 5-finger taps,
4-finger swipes down, noise) and the synthetic example is gone. Each is replayed with only its trigger and with every
3-5 finger trigger armed. Fixed: the first tap after the trackpad was idle was lost, because its first frame carries an
old timestamp; `GestureArbiter` now starts such a session over, once, if the same fingers have not moved. If time goes
backwards during a touch, nothing fires until the lift. `scripts/split-touches.py` splits new recordings.
Checked: `./scripts/check.sh`; 3 test runs in a row; every fixture compared with the original recording; the new tests
fail on the old arbiter; Gemini cross-review (a rest during a Bluetooth dropout could become a tap: fixed) + orchestrator review; CI on PR #34.
Left: thresholds unchanged, the recordings gave no reason to tune them. One swipe in which a fifth finger touched is still
missed (`known-misses/`). Noise is 16 whole sessions plus one long one cut into 4. The first tap after idle is not yet
confirmed on the real trackpad.

## 2026-12-17 — Sparkle setup (branch `chore/sparkle-public-key`)

Done, with Oleh's approval: the update signing key was created in the Mac mini's login Keychain (account `dexterity`) and
its public half is in project.yml; the `gh-pages` branch and GitHub Pages (HTTPS enforced) are on.
Checked: the public key in a Release build's Info.plist matches the Keychain key; `./scripts/check.sh`; Pages answers over
HTTPS (404 for the appcast until the first release).
Left: nothing was signed with the real key yet; macOS may ask to allow Keychain access on the first release.

## 2026-12-17 — Unreadable rules in the Rules window (branch `issue/26-31-rules-window`)

Done: rules that could not be read are listed below the others with the reason and their JSON, and can be deleted after a
confirmation (#26). A delete names the rule by position and content hash and refuses a file that changed on disk.
ADR-0033 (approved by Oleh): http and url may not read or delete them, MCP only after confirmation. Opening and closing
the Rules window is read from the window itself (#31). Also fixed: saving a copied rules file could overwrite another profile.
Checked: `./scripts/check.sh`; 3 test runs in a row; the window in an isolated build with the real engine on a temporary
folder (light, dark, small, a huge rule, delete, outside edit, close and reopen); Gemini cross-review (2 real bugs found
and fixed) + orchestrator review; CI on PR #32.
Left: not tried in the real app yet. The bug described in #31 appeared in one test build and not in another.

## 2026-12-17 — Sparkle updates (branch `issue/9-sparkle`)

Done: Sparkle 2.11.0 with Stable and Beta channels, "Check for Updates…" in the menu and update settings.
`scripts/release.sh` builds, signs, notarizes, publishes and only then adds the version to one signed appcast (ADR-0032,
approved by Oleh). Without a public key in project.yml the updater does not start and release.sh refuses to run.
Checked: `./scripts/check.sh`, which now also runs the release script tests and an appcast smoke test with Sparkle's real
tools and a throwaway key (beta, stable, beta; changed feeds are rejected); Gemini cross-review + orchestrator review; CI
on PR #30.
Left: release.sh has never run for real: the Keychain key, Developer ID export, notarization, the GitHub release and the
push to gh-pages are unproven. No installed app has updated itself yet.

## 2026-12-17 — Crash reports by consent (branch `issue/10-crash-reports`)

Done: after a crash Dexterity shows once what a report would contain and can open a prefilled public GitHub issue;
"Report a Problem…" in the menu does the same without a crash. Nothing is sent automatically. The report holds a closed
list of fields, every string is scrubbed. ADR-0031 (approved by Oleh): http and url never get a report, MCP only after
confirmation. Oleh also confirmed the rule editor (#6) on the Mac.
Checked: `./scripts/check.sh`; 3 test runs in a row (354 tests); the window opened, closed and reopened in an isolated
build with a real local crash log; GitHub's link limit measured with made-up text (links are kept under 3900 bytes);
Gemini cross-review (13 findings, 12 fixed) + orchestrator review; CI on PR #29.
Left: not tried yet in the real app after a real crash; no issue was opened on GitHub from it.

## 2026-12-17 — Warnings about macOS trackpad gestures (branch `issue/7-system-gestures`)

Done: the rule editor warns when macOS uses a rule's gesture too, marks such rules in the list and offers a button to
the right System Settings pane. The trackpad and Dock preferences are only read, when the Rules window opens or
becomes active. New read command `listSystemGestures`.
Checked: `./scripts/check.sh` (305 tests); the warning looked at in an isolated copy of the editor; Gemini cross-review
(five findings, four fixed) + orchestrator review; CI on PR #28.
Left: what most preference values mean comes from general knowledge, not from toggling each setting. If macOS updates
only one of the two trackpad domains, a warning may stay after the gesture is turned off. The settings buttons were
not pressed yet.

## 2026-12-17 — Window snapping off the main thread (branch `issue/23-snap-off-main`)

Done: snapping reads the displays on main and makes its Accessibility calls on the actions queue with a 1 s timeout,
so a hung app can no longer freeze Dexterity. Its own windows move with AppKit. The geometry is now pure functions.
Checked: `./scripts/check.sh`, 3 test runs in a row, 12 new geometry tests (second display left, right and above);
Gemini cross-review + orchestrator review; CI on PR #27.
Left: not tried with real windows yet, nor on a second display.

## 2026-12-17 — Unreadable rules are skipped and kept (branch `issue/21-unknown-rules`)

Done: rules are read one by one. A rule with an unknown trigger, action or zone is never run, stays in the file as it
was, and is listed in the status and the menu. Only a file that is broken as a whole still falls back to the defaults.
ADR-0030, accepted by Oleh. Oleh also confirmed the tap zones and the translucent HUD on the Mac; #2 is closed.
Checked: `./scripts/check.sh` after merging main, 3 test runs in a row on the branch; Gemini cross-review +
orchestrator review; CI on PR #25.
Left: the menu line has not been seen in the running app; the rule editor does not list skipped rules yet.

## 2026-12-17 — Rule editor (branch `issue/6-rule-editor`)

Done: a Rules window. Rules read as sentences; trigger picked from a list or recorded, tap zones, apps with icons,
actions with parameters, JSON view, conflict warnings. Edits are drafts until saved, and an outside change to the file
never overwrites them. Every change goes through existing commands.
Checked: `./scripts/check.sh`, 228 tests, 3 runs in a row; window rendered in an isolated harness in light and dark
mode; Gemini cross-review + orchestrator review; CI on PR #24.
Left: not used by hand yet: recording on the trackpad, popovers, keyboard navigation, VoiceOver.

## 2026-12-17 — Tap zones and Minimize window (branch `issue/19-tap-zones`)

Done: a tap rule can have a zone: upper (top 40%), lower, or one of four quarters. The most specific rule that applies
wins: quarter, then part, then the whole trackpad. Old rules are unchanged. New action "Minimize window", which
makes its Accessibility calls off the main thread with a 1 s timeout.
Checked: `./scripts/check.sh`, 170 tests, 3 runs in a row; Gemini cross-review + orchestrator review; CI on PR #20.
Left: not tried on a real trackpad or with real windows yet; Oleh checks it with his two rules.

## 2026-12-17 — Translucent HUD (branch `fix/hud-translucent`)

Done: the HUD capsule is Liquid Glass on macOS 26+, a blur of the background on macOS 14 and 15. Oleh confirmed on
the Mac that the HUD shows and the app no longer crashes, but the capsule looked opaque.
Checked: variants compared on screenshots over a striped background; crash stress test repeated; `./scripts/check.sh`.
Left: the macOS 14 and 15 look was only seen on macOS 27, through the same fallback code.

## 2026-12-17 — Trigger recording (branch `issue/5-trigger-recording`)

Done: `startTriggerRecording` / `cancelTriggerRecording`. The next gesture or key combo goes to the caller through
`onTriggerRecordingFinished` instead of firing a rule; plain Esc cancels, 10 s timeout. Recorded keys never reach
status or logs, and http and url may not record (ADR-0015). Reconfiguring the arbiter mid-gesture now stays silent
until all fingers lift.
Checked: `./scripts/check.sh`, 135 tests, 5 runs in a row; Gemini cross-review + orchestrator review found two races,
both fixed with tests; CI on PR #16.
Left: not tried on real hardware, there is no UI for it until the rule editor (#6).

## 2026-12-17 — HUD crash (branch `issue/17-hud-crash`)

Done: the HUD no longer crashes the app. `NSHostingView` was the panel's `contentView`, so SwiftUI resized the
window during layout and AppKit threw; it now sits in a plain container view and adds no size constraints.
From the Gemini review: an old fade-out can no longer hide a newer text, sizes are whole points, one line of text.
Checked: `./scripts/check.sh` (101 tests); a standalone stress app with the same `HUD.swift` crashed in every run
before the fix and survived 321, 81 and 12 shows at 0.05, 0.2 and 1.4 s intervals after it.
Left: no automated test (the app target has no tests); Oleh's check on the Mac (issue #2).

## 2026-12-17 — Launch at login (branch `issue/8-launch-at-login`)

Done: "Open Dexterity at login" in a new General settings tab, through `Command.setLaunchAtLogin`. Turned on once
after Accessibility is first granted (not in Debug builds) and never again after the user chooses. `getStatus` is now
a pure read. Hardware check #2 by Oleh on the Mac mini with a Magic Trackpad: gestures, window shortcuts, Pause,
Accessibility after a rebuild and swipe direction all work; it also exposed the HUD crash #17.
Checked: `./scripts/check.sh`, 101 tests, 3 runs in a row; Gemini cross-review + orchestrator review; CI on PR #14.
Left: nothing has run against the real SMAppService yet; needs a Release or beta build.

## 2026-12-17 — Engine tests (branch `issue/3-engine-tests`)

Done: new `DexterityEngineTests` target (53 tests) with fake modules, handlers and permissions; the engine takes
them through `EngineDependencies`. Bugs fixed: http could run code through a saved rule (ADR-0016, now
`Transport.mayRun`); pruning backups of one profile could delete those of another (`work` / `work-old`);
touch recording reported success with no touch module. `DEXTERITY_TEAM_ID` added to the owner's shell, signed
Debug build verified.
Checked: `./scripts/check.sh`, 78 tests, 5 runs in a row; Gemini cross-review + orchestrator review; CI on PR #15.
Left: real modules, permission polling and wake from sleep are only covered by hand (issue #2); two writes of one
file within a millisecond keep only one backup.

## 2026-12-16 — Make it build (branch `fix/make-it-build`)

Done: initialized the local git repository (`main` with the skeleton commit, `.gitignore`); added
`.github/workflows/ci.yml` (macos-15 runner, `./scripts/check.sh`, read-only token, no secrets).
The skeleton needed no compile fixes.
Checked: clean `./scripts/check.sh` (Kit `.build` and generated project removed first): Kit build, 24 XCTest
tests green, `xcodegen generate`, unsigned app build — all green locally (Xcode 27.2, Swift 6.4.2). No compiler
warnings. CI not run yet: no GitHub repository.
Also: created the public repo OlehDemishev/dexterity (Oleh's OK), labels, 7 milestones, step-1 issues #1–#11,
pinned "Status" issue #12, PR #13. Oleh decided: the agent merges after review + green CI (ADR-0023).
CI on GitHub (`macos-15`): green in 1m58s.
Cross-review: the old `gemini` CLI is refused for this account; Gemini (Antigravity CLI `agy -p`) reviewed the PR:
no blockers; applied its fixes (PR-only `cancel-in-progress`, no Homebrew auto-update, `actions/checkout` pinned
to a SHA). ORCHESTRATOR.md now runs Gemini via `agy` and puts worktrees in `.claude/worktrees`.
Left: app not launched yet (issue #2).
