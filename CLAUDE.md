# Dexterity — instructions for agents

Dexterity is a free, GPL-3.0 macOS menu bar app: everything BetterTouchTool does (trackpad gestures,
keyboard, mouse, windows, automation) plus Vorssaint-style utilities, as switchable modules.
Spec: the "Dexterity — спецификация" Claude Doc (Russian). Decisions: `docs/adr/` (read the index first).
Plan: `docs/plan/ROADMAP.md`. Orchestration: `docs/agents/ORCHESTRATOR.md`.

Language: code, comments, commits, issues and PR descriptions in **English**. UI strings are written in
English (the source language); their translations (de, fr, uk, pl, es, ru) live in string catalogs (ADR-0013).
Reports and questions to the owner (Oleh) in **Russian**, short and concrete.

## Commands

- `cd Kit && swift test` — fast tests of the core (no Xcode needed).
- `make strings` — after editing the Kit's string catalog: writes its .lproj folders (check.sh fails without).
- `./scripts/check.sh` — everything CI checks: Kit build + tests, `xcodegen generate`, unsigned app build,
  `Tools/PanelCheck` (builds the real HUD, leader hint and window switcher views, measures every kind of content in English and
  German, fails on an empty or implausible size, #130; `--render DIR` draws them into PNGs off screen), `Tools/AppCheck` (the app's real `RuleEditorModel` on an `AppModel` with `EngineForChecks`: fakes, a temp folder, no window or key; a recursion shows as a failure; add a case in a file of that folder and its list to `allChecks`, #134), the app's string catalog
  against the texts the compiler extracted (`scripts/tests/app_catalog_test.py`).
  Run it once, when the module is complete, before its PR is marked ready; not after every step.
- `./scripts/render-snippets.sh DIR [en de ru]` — after check.sh: draws the section Snippets of the main window, the import
  sheet and the other views into PNGs off screen (AppCheck `--render`, made-up data), to look for cut-off text.
- `make run` — build and launch the app locally (signed with the team's Apple Development certificate,
  so Accessibility grants survive rebuilds). Needs `export DEXTERITY_TEAM_ID=…`. Xcode makes the development
  provisioning profile the keychain group needs (ADR-0034). Without a team id, project.yml leaves the group
  out (any build: Xcode, xcodebuild, make), and make passes no -allowProvisioning… flags.
- Keychain probe (ADR-0034 proof, never shipped): build with
  `'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEXTERITY_KEYCHAIN_PROBE'`, then run
  `Dexterity.app/Contents/MacOS/Dexterity --keychain-probe roundtrip|store <test-account>`. It exits in
  `DexterityApp.init`, before the engine: no event taps, no config folder. Only service `app.dexterity.keychain-probe`.
- `scripts/split-touches.py list|split RECORDING …` — cut a "Record touches" file into one fixture per touch
  session (see `Kit/Tests/DexterityCoreTests/Fixtures/touches/README.md`).
- `./scripts/release.sh beta` — signed + notarized beta, Sparkle-signed and added to the appcast. Mac Mini only.
  `stable` is for the owner only. `--dry-run` stops before notarization and publishing. One run at a time per
  repository, worktrees included: a second one stops and names the holder of `.git/dexterity-release.lock` (#44). Its helpers are
  tested by `scripts/tests/release_test.sh`, its appcast step with Sparkle's real tools and a throwaway key
  by `scripts/tests/appcast_smoke_test.sh` (both part of check.sh).
- `Dexterity.xcodeproj` is generated from `project.yml`; never edit or commit it.

## Architecture

```
project.yml                 XcodeGen spec of the app (ADR-0020)
App/Sources/                SwiftUI app: menu bar, settings, HUD. Talks to the engine ONLY via commands.
  Menu/                     the window under the menu bar icon (#175, ADR-0063): one fixed size (MenuLook, MenuStyle.swift), a
                            strip of sections (MenuStrip) and the chosen one (NowSection + NowAttention + KeepAwakeCard,
                            KeyboardSection, TouchesSection). MenuModel.swift holds the pure parts AppCheck tests: the section
                            enum and its order, the remembered choice, `MenuWarning.list` (the ONE list behind the warning rows
                            and the dot on Now: a new warning goes there), what the Keep Awake card offers. A module that is
                            off has no section
  SceneWindow.swift         follows a Window scene's NSWindow (open/close), not onAppear/onDisappear (#31)
  Look/                     the one place of the look (#180, ADR-0064, ADR-0070): LookStyle (the six styles as pure values; the
                            contrast test is AppCheck's LookStyleChecks), Palette (`Look` reads the chosen one from the
                            `@Observable` LookStore; a new colour goes into `LookColors` of every style, no `switch` over styles
                            in views; `--render DIR styles` draws them), LookStylePicker. Glass is the default; Graphite is graphite and
                            teal; MenuLook uses it too; the type scale and the measures: nothing under 12, `pageMargin`,
                            `contentWidth`, `formWidth`) and LookParts (card, buttons, chip, switch, key cap, sidebar row,
                            `lookForm()`, `lookNote()`; Increase Contrast outlines, no motion with Reduce Motion). InterfaceScale and
                            InterfaceZoom: General → Appearance → Scale (ADR-0070 point 7). A new window scene takes
                            `interfaceScaled()`, a new sheet or popover is `scaledSheet` / `scaledPopover` (AppCheck fails
                            otherwise). `--render DIR scale` draws every section and the menu at 100 % and 150 %.
                            A new section or tile uses these: no local colours or sizes
  MainWindow/               the main window (#180, ADR-0064; scene id `rules`): MainSection (the one enum of the sidebar, pure),
                            MainWindowModel (chosen section, list width), SidebarView, RuleListColumn (search, chips; pure parts
                            RuleSearch and RuleFilter in DexterityCore/Editor), ListColumnParts (the split with its divider, the search field
                            and the arrow steps, shared with Snippets), TrackpadPictureView (draws TriggerPicture).
                            Overview (the section shown first after launch): OverviewModel (reads when on screen and on a change,
                            drops when it goes; `OverviewTile.list` is the pure list, one tile per module, an unknown one too),
                            OverviewView (head, notices, grid), OverviewTileView, Overview*Tiles and OverviewPictures (the drawn
                            pictures, `tilePicture()` dims them while off, `StripContent` for the flat tiles; `OverviewTile.size`
                            says which is large and which a strip; a new tile needs a picture and one line). The tiles are where
                            modules are switched (there is no list of modules elsewhere). What a warning says and where it leads is `Menu/AttentionContent.swift`,
                            shared with the menu. Whoever opens the window to show rules calls `MainWindowModel.showRules()`.
                            Keyboard (the section, all of the keyboard): KeyboardPage (pure: five pages, which one holds a
                            setting, where the remap warning shows), KeyboardSectionModel (remembers the page; keeps
                            `KeyboardWindowModel` open exactly while the page Keys is on screen and reads a settings page only
                            when it comes there), KeyboardSectionView. The settings pages are the views of HyperSuperViews,
                            KeyPressViews, LayerViews, LayoutSettingsViews, QuitProtectionViews and Cleaning/, grouped forms
                            with `lookForm()`.
                            Trackpad (the section): TrackpadPage (pure: three pages),
                            TrackpadSectionModel (reads which levels work only while the page with the edges is on screen, on
                            coming there, to the front, and when an app starts or quits), TrackpadSectionView,
                            EdgeSlidersSection; the pages' forms are GestureFineSettings. `SectionPages` is the shared part of
                            the section models (page, open with the window; `MainWindowModel` says when), `SectionHead` of
                            their heads.
                            System (SystemPage: Keep Awake, Mac load, Quick actions), General (login item, appearance,
                            language, updates, files) and Permissions: SettingsSectionModels/Views. They read on coming on
                            screen and as the window comes to the front, and each shows `AppModel.message` (`SectionMessage`).
                            There is no Settings window: ⌘, ("Settings…" of the app's menu) and the menu's gear open General
  AppSystem.swift           what the sections do to the Mac past the engine (permissions, panes, the language value, the
                            restart): does nothing by default, `.live` only in DexterityApp, so AppCheck touches nothing
  AppearanceSettings.swift  Auto / Light / Dark: a key in the app's own defaults, applied through NSApp.appearance. UI-only
  RuleEditor/               the rule's cards and everything in them (#6): thin views + RuleEditorModel; installed-apps scan;
                            unreadable rules listed read-only, deletable (#26, ADR-0033); rules that wait
                            for approval, one list, full text, Approve / Delete (WaitingRuleViews, ADR-0034);
                            Key Remaps sheet (#103): KeyRemapModel + KeyRemapSheet, every change saved at once
  ProblemReport/            Report a Problem window (#10): shows the exact issue text, opens a prefilled link
  TouchVisualizer/          Touch Visualizer window (#54, ADR-0037): fingers on a drawn trackpad, zones, edge
                            strips, what was recognized or why not; named touch recordings. Turns the feed on
                            and off from the NSWindow (SceneWindowTracker); keeps nothing after closing.
                            GestureCheckModel/Panel: the guided gesture check (#79, ADR-0045) in its side
                            column; ends (saves, gives rules back) on Stop, the last step, close, Quit, restart
  RuleEditor/ConditionViews.swift  "While" (#108): conditions of a rule; the menu (NowSection) lists the variables that are on with Turn All Off
  Keyboard/                 the page Keys (#149, ADR-0058): a drawn keyboard (KeyboardBoardView), one role per key; the
                            thin views (KeyboardKeysPage) + KeyboardWindowModel, which reads `KeyRoles` and writes only with existing commands. Its
                            action drafts are a second `RuleEditorModel` (`AppModel.recorder` = the one that records)
  Access/                   the permission window of macOS 27.3 (#156): AccessModel + AccessWindow; "Allow Access…" sends
                            `requestAccessibility`; the state comes with the status (the engine's permission poll, no timer)
  Shortcuts/                the section Keyboard Shortcuts (#113, #180): ShortcutsModel + view; reads `listShortcuts` on coming to the
                            section, when the window comes to the front and when rules, waiting rules or snippets change (no
                            polling). Open exactly while it is chosen and the window is open (`MainWindowModel`); closed it holds no
                            rows, search or filter. A rule leads to Rules (`select(rule:)` clears a search or chip that would hide it)
  Tools/AppCheck            command-line check of the app's models (see Commands); `AppModel.run` stops a command nested over 16 deep
  PanelSizing.swift         the ONE way the HUD, the leader hint and the window switcher measure themselves (#130): measure
                            `fittingSize` FIRST, then clear `sizingOptions` (the other order gives 0 x 0: a panel nobody sees);
                            `WrapLayout` wraps a long text at a width and is as tall as its lines. Tools/PanelCheck builds the real
                            panel views in every kind of content and fails on an empty size: part of check.sh, English and German
  WarningLabel.swift        warnings and failures in a window (#146): only the sign has the colour, the text never (contrast); banners with a
                            look of their own keep to the same
  Updater.swift             Sparkle (ADR-0014, 0032): the only file that imports it. UI-only, not a Command
  LanguageSettings.swift    language picker (#51): AppleLanguages in the app's own defaults domain, the same
                            setting as System Settings' per-app language; restart. UI-only, not a Command
  KeychainProbe.swift       ADR-0034 proof, compiled only with DEXTERITY_KEYCHAIN_PROBE (never in a release)
App/Resources/*.entitlements  Dexterity: + keychain group $(AppIdentifierPrefix)app.dexterity (needs a profile);
                            DexterityNoTeam: without it, chosen when DEVELOPMENT_TEAM is empty (or by hand
                            with DEXTERITY_ENTITLEMENTS)
App/Resources/              Info.plist, Localizable.xcstrings (SwiftUI texts), InfoPlist.xcstrings (#41)
Kit/                        Swift package
  Sources/CMultitouch/      MTFinger struct of the private MultitouchSupport.framework
  Sources/DexterityCore/    pure logic, no AppKit, fully unit-tested
    Model/                  Trigger (+ TapZone: parts, quarters, edges, corners, internal half-edge landing
                            zones and the match chain by where a tap landed, ADR-0039),
                            Action, Rule, RuleIndex, config file types + migrations;
                            Variables (#108, ADR-0053): RuleCondition, VariableValues, VariableStore, RuleContext,
                            ConditionCompatibility, VariableNames; Rule's `conditions` and its `ConditionalTrigger` envelope
                            RuleFileText: the text of a rule no value can hold (1e999), kept and written back by `RuleFile.fileData` (#137)
    Approvals/              which rules need an approval, RuleFingerprint (pinned canonical encoding v1),
                            RuleApprovals (loaded vs unreadable), ApprovalGate (the one check: store +
                            this session + Dexterity's own default rules), WaitingRule (place + fingerprint),
                            ApprovalDisplay and VisibleText (nothing hides in what a waiting rule shows)
                            (ADR-0034); Model/RuleIDs: rules that share an id get their own when read
    Commands/               Command, RiskLevel, Transport policy, CommandResult (ADR-0003, 0016)
    Editor/                 rule editor logic (ADR-0017): RuleDraft, validation, warnings, search,
                            trigger/action/app catalogues, RuleEditorSession (outside edits, recording),
                            UnreadableRuleDisplay (JSON cap, selection that never jumps)
    Gestures/               TouchRules (#132: which armed gestures the rules can run for a touch, ContextChanges, arbiter rule 16);
                            Sensitivity (#62, ADR-0047): GestureSensitivity (five steps per kind, lenient keys),
                            SensitivityFactors, GestureSettings.effective (the one place steps are applied: GestureArbiter
                            init/configure); PalmRejection/PalmFilter (per device in TouchSessions, before the arbiter),
                            PalmReadout, HapticFeedbackMode;
                            TouchFrame (+ TouchDevice, finger size and phase), recognizers, GestureArbiter,
                            TouchSessions (one arbiter per device), TouchRecording (ADR-0005, 0007, 0035);
                            EdgeSlide: settings in mm + the one continuous recognizer (began/changed/ended,
                            asked once at the start, ADR-0036); Slide: the 3-5 finger slide (ADR-0044),
                            SlideRecognizer priority 19 on SwipeRecognizer's own measurement (`SwipeMeasure`),
                            ContinuousSettings (60 mm, 120°, a doubling = the full ranges), Turn: the 2-5 finger turn
                            (ADR-0044, #86), TurnRecognizer priority 11 on `RotateMeasure`, the one measurement
                            RotateRecognizer uses too (Rotate.swift); Spread: the 2-5 finger spread (#91),
                            SpreadRecognizer priority 9 on `PinchMeasure`, the one measurement PinchRecognizer
                            uses too (Recognizers.swift); arbiter rule 14; `GestureEvent.ended` says
                            `.lifted` or `.interrupted`; arbiter rule 13; Taps: thresholds of 1-2 finger taps, double
                            taps and border zones; arbiter rule 9: a tap waits for a second one only while a
                            double-tap rule needs it (`.waiting` / `.resolved`, ADR-0039); every recognizer keeps a GestureMiss
                            when it fails (its own words and threshold, ADR-0037); Clicks: ClickTouchTracker
                            (fingers pressing in the newest frame), ClickOrigin (is it the trackpad's click:
                            subtype 3 + a trackpad's fingers pressing), ClickPresses (down/up pairs, forgotten after
                            a gap, Force Click once per press), ClickSuppression (one finger only in a corner),
                            OwnUISnapshot, ADR-0040; Swipes: SwipeSettings (eight sectors with dead bands, only
                            while a diagonal of that finger count is armed) and the two-finger EdgeSwipeRecognizer
                            (fingers landing on the tap zones' strips; arbiter rule 10), ADR-0041; Rotate:
                            RotateSettings + RotateRecognizer (least-squares turn per frame, summed, in mm;
                            fires at 25° only while the arc beats the centre's travel; arbiter rule 11), ADR-0042;
                            Rests: HoldSettings + HoldRecognizer (2-5 fingers land within 0.15 s, rest 0.6 s, fired
                            while down: `.holding` + `holdTimeUp`, `interruptRests`; arbiter rule 12) and
                            TipTapRecognizer (a tap left or right of 1-3 resting fingers), ADR-0043
    Visualizer/             touch visualizer logic (#54, ADR-0037): TouchDiagnostics (a second, armed-with-
                            everything TouchSessions that only explains), TouchVerdict + UnarmedReason (plain
                            words), TouchSurface/TouchTrail (drawing geometry), LatestValueMailbox (newest
                            only), TouchRecordingLabel (slug + suggestions), notices, device titles by kind
    GestureCheck/           guided gesture check (#79, ADR-0045): GestureCheckStep + Plan.standard (ids =
                            fixture names; expect / expectNone / observe / manual), GestureCheckJudge (one
                            finished session → attempt or stray), GestureCheckRun (progress, no timers),
                            GestureCheckResults (versioned, lenient, English text; run folder names)
    Levels/                 SystemLevels: LevelStep (clamped relative steps), LevelReading, LevelIndicator,
                            why a level is unavailable (ADR-0036); BrightnessWay: macOS, the brightness
                            keys for a known app (BetterDisplay) or nothing; KeyStepper: 16 presses (ADR-0038)
    Keyboard/               KeyboardBoard (ANSI/ISO, full size), KeyNames (readable key names for the pickers), KeyRoles
                            (#149: the role of a key read from rules + remaps + Hyper/Super/tap-hold/layers, "elsewhere"
                            and why, the ordered writes and their undo);
                            KeyCombo, KeyCodes, HIDKeyRemap, ModifierKeys (the four modifier keys, canonical);
                            KeyRemaps (#103): KeyRemap (+ KeyboardTarget: all / built-in / vendor+product), KeyRemapList
                            (the keyboard module's option `keyRemaps`, the older `hidRemaps` still reads, unreadable
                            entries kept, problems), KeyboardChoice (kind + numbers + a USB keyboard's product name, ADR-0049), KeyboardName.clean, KeyRemapCatalog (keys,
                            ready-made choices)
                            the key engine (#104, ADR-0048): KeyEvent/KeyFlags/KeyDecision, KeyArbiter (pure: one
                            decision per key event, a wait with a limit capped at 1 s, ups that follow their downs,
                            `timeUp`, `deadline`, `endAll`; modifiers held for the user go on every key typed meanwhile,
                            `KeyDecision.passAfter`) and the `KeyRecognizer` protocol that #105/#106 implement;
                            HyperSuper (#105, ADR-0050): HyperKeyChoice (Caps Lock → F19, F13/F16/F17/F20),
                            HyperSettings/SuperSettings/HyperSuperSettings (the keyboard module's options `hyper` and
                            `super`, lenient, no schema change), problems (shown, never fixed silently), and
                            `HeldModifiersRecognizer` (one recognizer for both: waits for the next key or the up);
                            #106 (ADR-0051): KeyPressTriggers (`Trigger.keyDoublePress`/`keyChord`, canonical
                            keys, `PressedKey`), KeyPresses (`ChordRecognizer`, `DoublePressRecognizer`, and
                            `ModifierDoublePressWatcher`: an observer, holds nothing back), TapHold (`TapHoldRecognizer` on
                            `HeldModifiersRecognizer`), KeyPressSettings (option `keyPresses`: tap-hold keys, hold time,
                            decision, the two windows; problems; `recognizers(triggers:)`, `watchers(triggers:)`);
                            #113: SystemShortcuts (SystemShortcutMap: `AppleSymbolicHotKeys` → macOS's shortcuts, names and defaults
                            by id, sources in its header; SystemShortcutNames: macOS's own names), ShortcutSheet (the rows of the
                            section Keyboard Shortcuts: keys, search, filter), ShortcutConflicts (what is marked:
                            rules grouped once, so thousands stay fast; compared with `AppScope.overlaps`, `RuleWarnings.leaderClaims` /
                            `properStarts`, `SnippetAbbreviationClash.find`; five sentences per row, then "and N more")
                            #107 (ADR-0052): Layers (option `layers`: `LayerSettings`/`Layer`/`LayerRemap`/`LayerKey`, problems, `LayerRecognizer`
                            = the layer key, decided like tap-hold; a mapped key is turned by the arbiter itself, `KeyMatch.layer`)
    Shapes/                 drawn shapes (#61, ADR-0046): ShapeSettings (every number), ShapeGeometry (the path buffer,
                            resample + normalize), ShapeLibrary (eight ready-made shapes as generated polylines, templates
                            with both directions and every start of a closed one), ShapeMatcher (score 0...1, margin to
                            the next armed shape), ShapeRecognizer (priority 40, arbiter rule 15, decided at the end of the
                            drawing), ShapeTrigger (`Trigger.shape(_:way:)`, canonical keys, which ways are well formed);
                            step 2 (#96): OwnShapes (OwnShape: uppercase UUID id, name, 1-3 samples of 64 points in the unit
                            box; ShapeFile = shapes.json with unreadable ones kept, ADR-0030 style), `ShapeLibrary` is now a
                            VALUE (ready-made + own, at most 24 own used, `.readyMade` is the one without own), ShapeCapture
                            (records a drawing for a new shape: 1 finger with or without keys, or 3-5 fingers)
    Reports/                crash log (.ips) parsing, ReportScrubber, ProblemReport text + issue link (ADR-0015)
    Updates/                update channel, feed URL, "may the updater run?" (ADR-0032)
    Access/                 the permission's pane by macOS version and its controls' texts, none / some apps / all (#156)
    Localization/Loc.swift  translated texts of the core and engine, the app's language (ADR-0013, #41)
    Localization/AppLanguage.swift  language choice ↔ stored AppleLanguages, restart needed?, relaunch helper (#51)
  Sources/DexterityCore/Resources/Localizable.xcstrings   the Kit's string catalog (edit this one)
  Sources/DexterityCore/Resources/*.lproj   generated from it by `make strings`; commit them (ADR-0013)
  Sources/DexterityEngine/  the engine
    Core/Engine.swift       command door, config, modules, firing (ADR-0001)
    Core/Concurrency.swift  InputThread, Atomic (ADR-0006)
    Core/ConfigFolderStore  config folder, backups (20 per file; over it the middle of a burst goes first, then the
                            oldest, never the one just made, #159), migrations, file watching (ADR-0004); files over
                            10 MB are broken, unread (D6); state/ is not config and not watched
    Modules/                DexterityModule protocol; trackpad, keyboard, windows modules (ADR-0002)
    Input/                  MultitouchSource (hot-plug: settled refresh, FrameRouter) over a MultitouchBackend;
                            MultitouchFramework = dlopen + IOKit notifications (ADR-0035); KeyEventTap,
                            HIDRemapController (ADR-0008):
                            hidutil off the main thread, a marker so a crash cannot leave remaps on (D5);
                            TrackpadModule: button state into frames while 1-2 finger taps, holds or taps beside
                            resting fingers are armed, one InputTimer per device for a waiting tap (ADR-0039)
                            and one for the resting fingers of a hold (ADR-0043);
                            PointerHold: keeps the pointer still by repeated warps (ADR-0036);
                            TouchVisualizerFeed: input thread → main, newest only, 60/s (ADR-0037);
                            KeyEngine (#104, ADR-0048): the KeyArbiter, its one-shot timer on the input thread and every end;
                            KeyPosting (default posts nothing, `SystemKeyPosting` is real, via KeySender.post(KeyEvent));
                            KeyEventTap listens to key-ups and modifier changes only while armed (`onKeyEvent` set);
                            MouseEventTap: left/right clicks on the input thread, only while a click rule is
                            armed, CGEvent fields only; PressureEventTap: listen-only on main, Force Click
                            only; OwnUIMonitor: own windows/menus → Atomic snapshot; TrackpadModule pairs
                            downs and ups, watchdog, drains on stop (ADR-0040); SystemMiddleClick
    Actions/                ActionExecutor + handlers, WindowManager; Slider (was LevelSlider): one slide at a
                            time, the pointer held from start to end only for an edge slide, watchdog for both, coalesced level writes (ADR-0036),
                            brightness key presses counted per frame, pressed only while it slides (ADR-0038);
                            the same Slider also runs "Switch windows" (#88, ADR-0044): steps counted on the input
                            thread (WindowSwitchSelection), the list built on its own queue, the panel state
                            published newest-only, a lift commits on main, every other end cancels.
                            `style: apps` (#90) drives macOS's own switcher instead: `AppSwitcherKeys`
                            (Input/AppSwitcherKeys.swift) holds a synthetic Command key, see Pitfalls.
                            WindowList: WindowListing protocol (fake in tests, NoWindowList by default),
                            WindowListBuilder (CGWindowList order + AX titles matched by frame, per-app timeout),
                            LiveWindowList (AXRaise + activate, off main)
    System/                 login item, permissions, other apps' preferences (read-only; lists and dictionaries within
                            limits since #113), crash logs (read-only),
                            RuleApprovalStore: keychain (team group, data protection keychain) + in-memory
                            default for tests; read on main only, at start and on every reload (ADR-0034); ApprovalWriter:
                            more than 20 writes at once go to one serial queue (#109), so a store is safe from any thread;
                            SystemLevelAccess: CoreAudio volume; SystemBrightness: DisplayServices (dlsym,
                            optional) or F14/F15 for BetterDisplay (ADR-0038)
  Tests/DexterityCoreTests/ unit tests + Fixtures/touches/*.jsonl, real fingers, replayed on every run
                            with the expected trigger and with every 3-5 finger trigger armed (ADR-0007)
  Tests/DexterityEngineTests/ engine + config store with fakes (EngineDependencies), temp folders only
```

Key engine (ADR-0048): KeyEventTap (armed only while some recognizer is armed, else today's key-down-only path) →
`KeyEngine.handle` on the input thread → `KeyArbiter` → pass / swallow / replace (a replacement is posted through the tap's
proxy, in order with the typed keys). A key waits only while a recognizer can still match it; the engine's timer decides it
(posted through `KeyPosting`, input thread). `KeyboardModule.rulesDidChange` arms Hyper and Super (from the module's own
settings, read at start, `HyperSuperSettings.effective`) and `recognizers(index)` (none yet).
Hyper and Super (#105, ADR-0050): Caps Lock is remapped to F19 (not F14 to F18: BetterDisplay's keys, #151) through `HIDRemapController` together with the
user's remaps (a user remap of the same key switches Hyper off and is shown, `HyperSuperSettings.problems`; another app's
mapping is never replaced); the held key waits for the next key (modifiers go down, `KeyMatch.carries`), its up
(the tap: Escape, nothing, itself; for Super a key) or its `holdTime` (`KeyRecognizer.timedOut`, from the arbiter's timer);
every key that goes on while they are down gets their flags (`KeyDecision.passAfter`: the tap posts what goes first, ORs the
flags into the event and goes on, so shortcut rules see ⌃⌥⇧⌘W); Super's apps are decided at the key-down
(`KeyEngine.Environment.staysOrdinary`, `ModuleContext.frontBundleID`). Commands `getHyperSuper` / `saveHyperSuper` (app only).
Tap-hold, double press, keys together (#106, ADR-0051): `KeyboardModule.rulesDidChange` arms Hyper, Super, then
`keyPresses.recognizers(triggers: index.activeTriggers)` and the watchers. `KeyEngine` takes ONE `KeyTriggerSession` (`Environment.triggerSession`,
built by `Engine.keyTriggerSession`: pause, sleep, recording, index, front app, approvals) per event and per timer tick: its `canFire`
is `KeyArbiter.canFire`, and a match's `triggers` are run from the same session (`runTriggers`, through `runIfApproved`). Commands `getKeyPresses` /
`saveKeyPresses` (app only).
A modifier pressed alone and keyboard layouts (#110, ADR-0055): `Trigger.modifierTap` (`Keyboard/ModifierTap.swift`: the eight keys
and `ModifierTapWatcher`, a list of observers beside the double-press watchers, `KeyPressSettings.modifierTaps`, option
`keyPresses.modifierTapLimit`). At the up, when all else matched, the arbiter asks `modifierTapMayFire` = `KeyEngine.Environment.mayTapModifier`
(Secure Input, then `PointerActivityReading` in Input/PointerActivity.swift; the default knows nothing, so nothing fires). The action
`switchLayout` → `LayoutActionHandler` → `Engine.switchLayout` (not while paused, asleep, Secure Input, own window) → `LayoutSwitcher`
over `KeyboardLayoutSwitching` (System/KeyboardLayouts.swift, TIS, main only; the default does nothing). `updateLayoutWatch` observes the
input source only while a "previous" rule is on or the layouts module follows it. Command `listKeyboardLayouts` (app only).
A layout per app and the label (#110, ADR-0055 points 5 to 9): `Modules/LayoutsModule.swift` (off by default:
`DexterityModule.enabledByDefault`; what it uses from the engine is `LayoutsHost` in `ModuleContext.layouts`), pure parts
`Keyboard/LayoutSettings.swift` (option `layouts` of modules/layouts.json, which layout, problems) and `LayoutLabelPlacement.swift`
(where the label goes), `Input/CaretReader.swift` (AX on its own queue, one question at a time, newest only; positions only; the
default asks nothing), `App/Sources/LayoutLabel.swift` (the panel) and `LayoutSettingsViews.swift` (Keyboard → Layouts).
`frontApp.onChange` → `appCameToFront`; `engine.onLayoutLabel` → the panel. Commands `getLayoutSettings` / `saveLayoutSettings`
(app only).
Menu shortcuts (#113, ADR-0057): the module `menushortcuts` (off by default, `Modules/MenuShortcutsModule.swift`). Pure parts in
`DexterityCore/MenuShortcuts`: settings (option `menuShortcuts` of modules/menushortcuts.json), `MenuHoldMachine` (events and times
in, never a clock), `MenuKeyFacts` (keys as text or left out), `MenuWalker` over a `MenuSource` (titles asked only for items with a
shortcut and the menus that lead to them), `MenuColumns` (whole menus per screen). `Input/MenuShortcuts.swift`:
`MenuShortcutsController` (the machine under a lock, one one-shot timer, the reading, what is on screen) is a `KeyObserving` of the
keyboard module's key tap (`KeyTapping.observer`: sees events, returns no decision), and `AXMenuReader` (own queue, 0.25 s a
question, 1 s in all; the default reads nothing, only `.live` is real). Clicks are noticed from `PointerActivityReading`, asked at
the deadline and every 0.1 s while open; there is no mouse tap. Engine: `onMenuShortcuts`, `closeMenuShortcuts()`, the action
`showMenuShortcuts`, commands `getMenuShortcutsSettings` / `saveMenuShortcutsSettings` (app only). App: `MenuShortcutsPanel.swift`
(PanelCheck builds it), `MenuShortcutsSettingsViews.swift` (Keyboard → Menus).
Quit and close protection (#112, ADR-0060 point 1): `Keyboard/QuitProtection.swift` (option `quitProtection`, `ProtectedKeys` = which
key types q and w with ⌘, the pure `QuitProtection` machine: given events and times, `deadline`, never a clock), `Input/KeyProtection`
(its one timer and hint, `ProtectedKeyPosting` for the key engine's late keys), armed by `KeyboardModule.start` while one kind is on
(`tap.protection`; off, the tap is as without it). The tap asks it LAST: after `swallowsKey`, the key engine and the rules, before the
abbreviations' matcher. The engine gives `protectedApp` (nil: keep nothing back) and the keys of the layout (`updateInputWatch`).
`Engine.onQuitHint` → `App/Sources/QuitHint.swift`. Commands `getQuitProtection` / `saveQuitProtection` (app only).
The cleaning lock (#112, ADR-0060 point 3): `Keyboard/CleaningLock.swift` (option `cleaningLock` and the pure machine: given events and
times, what is swallowed, both ⌘ keys, the deadline, which releases are still owed), `Input/CleaningLock.swift`
(`CleaningLockController`: the machine under its own lock, its timer on a queue of its own, `KeyCleaning`), `Input/CleaningPointerTap`
(clicks and scrolling; exists only while such a lock runs), `KeyEventTap.cleaning` (asked FIRST, before everything else; nil: the
tap is as without it). The engine owns it: `startCleaningLock` (refusals, the windows through `onCleaningScreen`, then
`applyPause` with `cleaningHoldsRules`, then `KeyTapModule.beginCleaning` in one turn of the input thread), `endCleaning` for every
end from main. Action `lockForCleaning` (needs approval; `Transport.mayRun` lets only the app run such a rule by name). App:
`App/Sources/Cleaning/` (views that PanelCheck builds, the windows with their clock, the settings section). Commands
`getCleaningLock` / `saveCleaningLock` / `startCleaningLock` / `endCleaningLock` (app only).
Layers (#107, ADR-0052): `KeyboardModule.rulesDidChange` arms `layers.recognizers()` after the tap-hold keys. A `LayerRecognizer` match carries
`KeyMatch.layer`; `KeyArbiter` keeps it in its `holds` and, in `drain`, turns every key down the layer maps (before any recognizer
sees it, no waiting), with `Fate.mapped` for its repeats and its up. Commands `getLayers` / `saveLayers` (app only).
Leader sequences (#107, ADR-0052 part 2): `Trigger.keySequence(leader:keys:)` (Keyboard/KeySequences.swift: `SequenceSet`, the step and
the hint content; the timeout is `keyPresses.sequenceTimeout`, no new command). `KeyboardModule.rulesDidChange` builds `SequenceSet` (dropping
a plain leader that is the key of Hyper, Super, tap-hold or a layer) and passes it to `engine.configure(_, watchers:, sequences:)`. The mode is
`KeyArbiter.mode`, pure: not a recognizer's wait (`maxWaitCap` unchanged). Hint: `KeyArbiter.sequenceStep` → `KeyEngine.publishSequence` →
`Environment.sequenceHint` → `SequenceHintFeed` (generation, newest only, main) → `Engine.onSequenceHint` → `App/Sources/SequenceHint.swift`
(non-activating, mouse-transparent panel; rule names only).

Complex rules (#108, ADR-0053): every lookup of a rule takes ONE `RuleContext` (app in front + a `VariableValues` snapshot from
`Engine.variables`, a `VariableStore`): `RuleIndex.match(_:in:)` and `unmatched(_:in:)` exist only with it, so the compiler finds a
caller that forgets the variables. Callers: `Engine.fire` (every module's trigger, also `fireExplained` for the visualizer),
`beginContinuous` (slides, turns, spreads: once, at the start), `clickDown`, `mayWaitForDoubleTap`, `keyTriggerSession` (one context per
key event or timer tick: `canFire`, `fire`, the leader's shortcut-wins check and the hint's rule names all read it). Variable actions are
applied by `Engine.runActions` on the thread that decided the rule (`VariableStore.apply`, one lock hold for all of a rule's variable
actions), then the rest go to the action queue; the executor skips them. "Press several keys" is run by `ActionExecutor` itself through
`KeySequence` and `EngineDependencies.keySender` (default posts nothing).

Windows (ADR-0066): the action `snapToArea` (`Windows/WindowSettings.swift`: `GridArea`, and `WindowSettings` = option `windows`
of modules/windows.json, gap and cycling); the geometry stays pure in `Actions/SnapGeometry.swift`. Commands `getWindowSettings` /
`saveWindowSettings` (app only). App: `App/Sources/Windows` (the section Windows, `GridAreaPicker` of the rule editor).
Dragging by chosen keys (point 2): `Input/WindowDrag.swift` (`WindowDragController`: its own click tap on its own thread, the only
thread that waits for Accessibility, at most 0.1 s; a taken press has its release taken) over `DragWindows`; geometry in
`Windows/WindowDragGeometry.swift`. `Engine.updateWindowDrag` follows the module and the settings. Defaults tap and find nothing.
Drag to an edge (point 3): `Input/EdgeSnap.swift` (only watches; a drag counts once the window moved at the same size), zones in
`Windows/SnapZones.swift`, `Engine.onSnapPreview` → `App/Sources/Windows/SnapPreview.swift`; off while macOS tiles by itself.
Switcher (point 4): `Windows/SwitcherMachine.swift` (pure: what each key does), `Input/WindowSwitcherKeys.swift`
(`WindowSwitcherController`: own key tap and thread, own `WindowListing`), the panel of ADR-0044 through `Engine.onWindowSwitch`.
Layouts (point 5): `Windows/WindowLayout.swift` (pure; option `windowLayouts`, never titles), read and restored on the engine's layout
queue through `DragWindows.all()`; action `restoreLayout`; automatic on a change of displays.
Spaces (point 8): system commands `previousSpace` / `nextSpace` press the user's own macOS shortcut (`Engine.goToSpace`); no
private calls, and windows are never moved between Spaces.
Green button (point 6): the drag controller also takes a plain click on it (`DragWindows.greenButton`, asked only near a window's
top left corner) and fills the screen. Quitting apps on their last window and the Dock (point 7) are not built (STATUS).

Mouse (ADR-0067): module `mouse` (off by default). Wheel (point 3): `Mouse/ScrollSettings.swift` (pure, option `scroll` of
modules/mouse.json), `Input/ScrollTap.swift` (scroll events of a wheel only), kept by `Engine.updateScrollTap` while something
is to change. Commands `getScrollSettings` / `saveScrollSettings` (app only). App: `App/Sources/Mouse`.

Mouse keys (#114, ADR-0061 part 1): a layer's remap whose `to` is a `MouseKeyTarget` (`Keyboard/MouseKeys.swift`, with the pure
movement, button state, screen clamp and the sign's state). The arbiter turns it at the layer keys' place (`layerEntry`, `Fate.mouse`)
and gives out what began and ended (`takeMouseChanges`); a layer with `toggles` is also a `Switched` record with no key down.
`KeyEngine.Environment.mouse/mouseEnd/layerSign` → `Input/MouseKeys.swift`: `MouseKeyDriver` (own serial queue, one movement timer
while something moves, its own watchdog) over `MouseKeysBackend` (default does nothing; `SystemMouseKeys` only in `.live`). The driver
exists only while a layer has a mouse target. `Engine.onLayerSign` → `App/Sources/LayerSign.swift`.

Macros (#114, ADR-0061 part 2): `Action.playMacro` (`DexterityCore/Macro`: `Macro`, its steps, strict reading, `MacroPauses`; the pure
`MacroPlayer` state machine, `MacroClickWatch`, `MacroStop` with what the user is told). `Engine.runActions` takes a `MacroTicket` at the
decision; `ActionExecutor` hands the macro and the rule's later actions to `Engine.startMacro` (main) and returns, so nothing waits.
`Actions/MacroRunner.swift` is the ONE owner: its own queue, waits on a condition, each key or click posted whole under the lock `stop`
takes. `System/MacroSystem.swift` (default posts and reads nothing; `SystemMacroSystem` only in `.live`; the front window's frame, never
its title). `KeyboardModule.beginMacro` ends what the key engine holds and widens the tap to modifier changes (`KeyTapping.onUserPress`).
Clicks of the user are noticed from the system's click count and time (no mouse tap). The editor: `App/Sources/RuleEditor/MacroViews.swift`
and `MacroEditing.swift`.

Other programs (ADR-0069, ADR-0073): `dex` (socket), `Dexterity mcp` (stdio, `MCPServer`, the same socket with a first argument
`mcp`) and HTTP (`DexHTTPServer`, 127.0.0.1, token file), app side in `App/Sources/DexTool.swift` and `App/Sources/Remote`,
each off by default. `mcp` and `http` may send only getStatus, runRule, holdAwake, releaseAwake (`Transport.decision`); an
agent's request that runs or changes something is asked of the user first. A new verb is a decision of an ADR.

Utilities (ADR-0074): small panels of the app (`App/Sources/Utilities`, `UtilityWindows`), opened from General → Utilities or by
a system command (`SystemCommand.utility` → `Engine.onUtility`). Pure parts in `DexterityCore/Utilities`; what they touch on the
Mac is a value in `AppSystem` that does nothing by default. Clipboard history: off by default, memory only, never logged.

Rules started by the Mac (ADR-0071): `Trigger.systemEvent` (`Model/SystemEvents.swift`), `System/SystemEventSource.swift` (default
sees nothing; `LiveSystemEvents` only in `.live`), watched by the engine only for the kinds armed rules use (also times, USB,
Bluetooth, Wi-Fi, clipboard: never the contents); fired through `fire`. Device and network names are private: never logged.

Import from other apps (ADR-0072): pure readers in `DexterityCore/Import` (an entry is taken whole or not at all), command
`importRules` (app only, approves nothing), `App/Sources/Import` (General).

Keep awake (#172, ADR-0062 point 4): `DexterityCore/KeepAwake` (the pure rules, the hold by hand and its clock checks, settings =
option `keepAwake` of modules/keepawake.json, state and status; adapted from AI Hub Bar), `Modules/KeepAwakeModule.swift` (off by
default; the ONE holder of the assertions; observes only what a rule needs, one timer; the hold is kept in state/keep-awake-hold.json)
behind `System/KeepAwakeSystem.swift` (default asserts and reads nothing; `MacKeepAwakeSystem` only in `.live`). Action
`keepAwake` (no approval: no code, no key, no input taken away). Commands `getKeepAwake` / `saveKeepAwake` (app only), `holdAwake` /
`releaseAwake`. App: `App/Sources/System` (model, menu part, the section System, the menu bar mark).

Quick actions (#172, ADR-0062 points 2, 3, 6): `DexterityCore/QuickActions` (the five buttons, settings = option `quickActions` of
modules/quickactions.json, `EjectChoice` = which volumes, pure, `QuickScript` = the two fixed scripts and the reading of their
failure, `QuickNotice`), `Actions/QuickActionsRunner.swift` (Dark Mode, ejecting on its own queue, the Trash question; one run of
each) behind `System/QuickActionSystem.swift` (default does nothing; `LiveQuickActionSystem` only in `.live`),
`System/CommandOutput.swift` (shared with Mac load). The module `quickactions` (off by default) only decides whether the menu has
the card. In rules they are `SystemCommand`s (`QuickActionHandler`); lock screen and display off go the old way. Commands
`getQuickActions` / `saveQuickActions` / `performQuickAction` / `dismissQuickNotice` / `confirmEmptyTrash` / `cancelEmptyTrash`
(app only). `Engine.onTrashQuestion`, `onQuickNotice`. App: `App/Sources/QuickActions` (model, card, the section System, the
question window).

Recording a macro (#114, ADR-0061 part 2): `Macro/MacroRecorder.swift` (pure, events and times in, never a clock: what is a step, what
is left out and counted, `MacroRecordingEnd`). `Input/MacroRecording.swift`: `MacroRecordingController` (the recorder under a lock, its own
short timer for the time limit, Secure Input and the permission) behind `KeyTapping.recording` (the key tap) and `MacroPointerTapping` (a
listen-only tap that exists only while recording; default makes none). Engine: `startMacroRecording` and the other three commands (app
only), its own flag in the pause formula, `endMacroRecording(reason)`, `onMacroSign` (no sign, no recording) and `onMacroRecording`. App:
`MacroSign.swift` (the panels; PanelCheck builds them), `RuleEditor/MacroRecordingModel.swift` (state and review; in memory only) and
`MacroReviewView.swift`.

Abbreviations (#109, ADR-0054): `DexterityCore/Snippets` (Abbreviation, `AbbreviationMatcher` = the automaton whose whole state
is a position, `TypedTextReader` = what forgets, Snippet/SnippetFile = snippets.json like shapes.json, SnippetRendering = variables,
SnippetTransfer = CSV/JSON, SnippetDisplay = approval), `Trigger.typedText`, `RuleFingerprint(snippet:)`. Engine:
`Input/TypingController` behind `TypedKeySink` in the key tap (+ `TypingKeyPosting` for the key engine's late keys),
`Actions/SnippetClipboard`, `System/InputMethods` (+ layout translation for keys Dexterity posts itself). Commands `listSnippets`,
`saveSnippet`, `deleteSnippet`, `setSnippetEnabled`, `approveSnippets`, `importSnippets` (app only). Defaults type and read nothing.
App: `App/Sources/Snippets` (SnippetsModel + the section Snippets of the main window, open exactly while it is chosen and
the window is open (`MainWindowModel`): a draft is never saved over an outside change; SnippetImportModel: size checked,
parsed off main, preview before save; SnippetMenuPanel: the "Show snippets" panel, compiled by PanelCheck). The panel: action
`Action.showSnippets` → `SnippetMenuActionHandler` → `Engine.showSnippetMenu` → `onSnippetMenu`; the choice comes back as
`insertSnippetFromMenu(id:session:afterClicks:)` (app only) → `KeyTapModule.insertSnippet` → `TypingController.insert`, the same way as
after an abbreviation with nothing to delete. It begins at the choice (the user's keys are held from then), `snippetPanelClosed` starts
the click check, `releaseSnippet` lets the text go `snippetMenuDelay` later; after a mouse choice the panel stays for a double click
(at most 2 s; a key typed meanwhile ends that stay, and with a stay over 0.6 s also a key let go). Held keys wait at most 1 s, counted from the first one (with none, from the
panel closing) and never started again; with none held the insertion ends by itself 1 s after the panel should be gone. Escape between
the choice and the text takes it back and is swallowed with its up. A composing input method selected at the choice: pasted, never typed. With no abbreviation armed a controller with no patterns exists for that one insertion only.

Fan control (ADR-0065): `DexterityCore/Fans/FanController.swift` (pure: what to ask the helper next; control that ended is never
taken again without the user), `System/FanControlSystem.swift` (XPC client and `SMAppService`; default does nothing, `LiveFanControl`
only in `.live`), `FanCurves` / `FanPreset` (the profiles; the user's own in the option `presets`, speeds in percent), `FansModule` (second switch = option `control`; commands `setFanControl` / `setFanProfile` / `checkFans` /
`allowFanHelper`, app only), the helper `DexterityFanHelper` in Contents/MacOS with `App/LaunchDaemons`. No test or probe may
register the helper or write a fan.
Fans (ADR-0065), reading: `CSMC` (C, copied from MacFanOverride, never writes), `DexterityCore/Fans` (the reading types),
`System/FanSystem.swift` (default reads nothing; `LiveFanReading` only in `.live`), `Modules/FansModule.swift` (off by default; a 2 s timer
on its own queue only while the page is on screen and the Mac awake). App: `App/Sources/Fans`, the rotor in `Look/FanRotor.swift`.
The root helper (not used yet: nothing installs, registers or runs it, the app does not link it): `FanContract` (XPC),
`DexterityFanHelper` (engine, hardware, daemon), `CFanActuator` (the only code that writes), all copied from MacFanOverride. Checked
against fakes: `FanHelperCoreTests` and `scripts/tests/fan_actuator_test.sh`. Never run it, and never call `MFControl*` outside them.

Mac load (#172, ADR-0062 point 5): `MacLoad/` (pure: `MacSampler` turns two raw readings into numbers, `MacAlerts` decides the
notifications, `MacLoadRhythm` says how often to read: 2 s with the menu's section on screen, 30 s for menu bar numbers or
notifications, else never; `MacProcessList` reads `ps`; settings are the module option `macLoad`). `Modules/MacLoadModule.swift`
does all reading on a serial queue of its own (`MacLoadWorker`, one one-shot timer) over `MacLoadSystem` (default reads nothing;
`LiveMacLoadSystem` only in `.live`; the free-space question costs 20 ms, so it is asked at most every 30 s). Commands `getMacLoad`,
`saveMacLoad`, `setMacSectionOnScreen` (app only); readings go to main newest only through `Engine.onMacLoad`, alerts through
`onMacAlert`. App: `System/MacLoad*.swift`, `System/MacNotifications.swift` (default sends nothing; `UserNotificationSender` is made
only by `DexterityApp`), `Menu/MacSection.swift`; `WindowVisibility` (SceneWindow.swift) says when the section is on screen.

Data flow: device → MultitouchSource (FrameRouter) / KeyEventTap → (input thread) module → TouchSessions →
the device's GestureArbiter (keeps to the rules that apply, #132) → Trigger →
`Engine.fire` → RuleIndex snapshot → `runIfApproved` (ApprovalGate snapshot) → ActionExecutor (actions
queue) → handlers (AppKit on main). `runRule` from every transport goes through `runIfApproved` too: it is
the one place a saved rule is run. Waiting rules are also left out of the index, so their keys pass through.
Edge slides (ADR-0036): the arbiter asks `beginContinuous` once at the start → `runIfApproved(slideOn:)` →
`Slider.begin`; later frames go straight to `Slider.changed` (levels queue), the end to `end`.
Slides with 3-5 fingers (ADR-0044) take the same way: `SlideRecognizer` begins on the frame its swipe would have
fired and asks once; refused (another app, paused, unapproved), the swipe fires on that same frame. They hold
no pointer (`Trigger.holdsPointer` is true only for the edge slide). Turns with 2-5 fingers (#86) the same, begun by
`TurnRecognizer` on the frame the rotation would fire, with the rotation as the fallback when refused. Spreads with 2-5
fingers (#91) the same, begun by `SpreadRecognizer` on the frame the pinch would fire (`switchWindows` on a spread lies
along the width, `Trigger.followAxis`).
Drawn shapes (#61, ADR-0046): `TrackpadModule` reads the four modifier keys through `ModifierFlagsReading` into
`TouchFrame.keys`, only while a shape rule that begins with keys (or the visualizer) is armed; `ShapeRecognizer` buffers the
path and decides once at the lift (or when the keys are let go), then the usual `Engine.fire`. Pause, sleep, a reload, the
module stopping and a device leaving drop a drawing under way (`interruptRests` / `reset`), never decide it.
Switch windows (#88): `Slider.begin(target: .windows)` → list built on `listQueue` (never main, never the input
thread) → `WindowSwitchPanelState` published (newest only) → `Engine.onWindowSwitch` → `App/Sources/WindowSwitcher.swift`
(non-activating panel, draws only). A lift decides under the lock, main commits if it is still the newest slide and
nothing ended it, the AX raise runs on `raiseQueue`. Escape while the panel is open is swallowed in `Engine.fire`
(the existing key tap; nothing stored or logged).
Switch apps (#90, ADR-0044): `Slider.begin(target: .apps)` → `AppSwitcherKeys.begin` writes a request under one `NSCondition`
and signals; ONE worker (a block on its own serial queue that runs while there is work) alone posts, sleeps and touches the
marker. Each frame `keys.frame(position)` (desired position), the end `keys.finish(pick:)` (first writer wins). The worker's
own wait is the watchdog: no frame, too long, Secure Input or closed ends it as a cancel and `onStopped` tells the slider.
Cancel after a Tab: Escape, Command up; a pick: catch up (at most 16 steps), Command up. A key typed while Command is held is
stopped in the key tap itself (`KeyEventTap.swallowsKey`, before the auto-repeat branch, wired by `KeyboardModule` from
`ModuleContext.swallowsTypedKey`), but never for more than 1.5 s after the end was asked for; `Engine.fire` asks
`slider.swallowTypedKey()` too. The keyboard module is stopped through `Engine.stopModule`: no new switch, `endAll`, a bounded
wait for idle, then the tap stops.
Clicks (ADR-0040): MouseEventTap (input thread) → TrackpadModule: ClickTouchTracker reading → `clickDown`
(`Engine.clickDown`, decided once: swallowed and run via `runIfApproved` at the down, or let through and
fired via `Engine.fire` at the up unless it was a drag) → ClickPresses keeps the down/up pair.
Touch Visualizer (ADR-0037), only while its window is open: the trackpad module asks the engine what came of
each trigger (`fireExplained`, same decision), feeds the frame to `TouchDiagnostics` too, and posts the
update to `TouchVisualizerFeed` → main → `Engine.onTouchVisualizer`. Closed, it reads one optional per frame.
Gesture check (ADR-0045): `setGestureCheck` → `TouchSourceModule.setCheckTriggers` → the diagnostics only
(`configure(realTriggers:checkTriggers:)`); `holdRules` sets the engine's second no-rules flag beside Pause.

## Rules

1. **Threads (ADR-0006).** The input thread never blocks, never touches AppKit, only reads `Atomic`
   snapshots. AppKit only on main (`onMain`). Actions run on the actions queue.
2. **Commands (ADR-0003, 0016).** New capability = new `Command` case with an honest `risk`, handled in
   `Engine.execute`, plus a policy test in `CommandPolicyTests`. The UI never calls engine internals.
3. **Modules (ADR-0002).** New feature = new module conforming to `DexterityModule`. A stopped module
   holds no hooks, timers or threads. Declare `requiredPermissions`.
4. **Formats (ADR-0004).** Every config type decodes leniently (missing keys → defaults) and stays
   backward compatible. Changing a format = bump `ConfigSchema.currentVersion` + a migration + a test.
   A rule that cannot be read is skipped, never run, and saved back unchanged (`UnreadableRule`, ADR-0030).
5. **Gestures (ADR-0005, 0007).** Any change to recognizers or thresholds must keep every fixture in
   `Fixtures/touches` passing. New gesture = recognizer + arbiter wiring + fixtures.
6. **Privacy (ADR-0015).** Key presses that match no rule are never stored, logged or shown.
   Problem reports go into a public issue: only the fields listed in `ProblemReport`, every string
   through `ReportScrubber`, and the privacy tests in `ProblemReportTests` must keep passing.
7. **Secrets (ADR-0028).** No keys, certificates, tokens or passwords in the repo or in CI. Ever.
8. **Synthetic events** carry `syntheticEventMarker`, or the tap will catch them. Press keys only through
   `KeySender`: it adds the flags a key has on a real keyboard (Fn for F14), or other apps' hot keys stay silent.
9. **Tests are not negotiable.** Never delete, skip or weaken a test to make CI green.
10. **Translations (ADR-0013).** Every user-visible text goes through a catalog: `Loc.string`/`Loc.format`
   in the Kit, `Text("…")`/`String(localized:)` in the app, with a comment for translators. Whole
   sentences with positional placeholders, counts as plural variations; never glue translated words.
   Not translated: file formats, command summaries, logs (`dexLog`), the problem report text, rule names.
   Tests run in English or in a language they set with `Loc.$override`; never on the Mac's language.
11. **Decisions.** Do not silently contradict an ADR: write a new or changed ADR in the PR, set it to Accepted and go on.
   No yes from the owner is needed for an ADR (Oleh, 2026-12-30). It is still needed for releases, money, deleting
   the user's data, and installing or running anything with root rights on their Macs.

## Pitfalls

- MultitouchSupport is private: `MTFinger` layout is undocumented. Odd coordinates → check `CMultitouch.h`.
  Y axis: 0 at the bottom; `invertY` exists in case it is wrong on some device.
- Multitouch devices come and go (ADR-0035): only `MultitouchSource` starts, stops and releases them, on main.
  A frame callback may run during a stop: a device leaves the `FrameRouter` before it is stopped and released,
  and `TouchSessions` drops frames of devices it was told are gone. Never log or record a serial number,
  Bluetooth address or device name; `TouchDevice` has only a number, the kind and the size.
- After the trackpad has been idle, the first frame of a touch can carry a stale timestamp (minutes old).
  `GestureArbiter` rule 5 starts such a session over, once, and only if the same fingers have not moved:
  a dropout while fingers rest must never become a tap. Keep `tap4-upper-01` (that real case) passing.
- **The main window holds more than one thing (#180, ADR-0064).** What is allowed only on screen (a trigger, macro or shape
  recording) ends through `RuleEditorModel.endRecordings()`, on closing the window and on leaving the section Rules: a new kind
  of recording goes into that function, and a section that moves into the window goes into `MainWindowModel.ready` (its
  `choose` is the one way to change sections). The list never hides the waiting row or an unreadable rule behind its search or
  chips, and a new rule clears both. A new trigger kind must be given a chip (`RuleFilter.kind`) and a picture or none
  (`TriggerPicture`): both switches are exhaustive on purpose. The window may be open on Overview: what Rules does "when the
  window opens" asks whether Rules is on screen (`RuleEditorModel`), and approving or recording stays possible only there.
  The window holds TWO rule editors, the Rules section's and the Keys page's (`RuleEditorModel.home`): each asks
  `isOnScreen` for itself and neither acts for the other. What the section Keyboard reads or ends on coming and going is
  in `KeyboardSectionModel` (`setOpen`, `choose`), never in `onAppear`/`onDisappear`.
- System gestures cannot be intercepted; ours and the system's both fire. Warn the user instead:
  `SystemGestureMap` (Gestures/SystemGestures.swift) maps the trackpad preferences, read-only, to triggers.
  Never write the user's system settings.
- Secure Input hides keys from event taps; simple remaps use hidutil, which still works. hidutil remaps
  outlive the app: apply and clear them only through `context.hidRemaps` (`HIDRemapController`), never
  with `Process` directly, or a crash leaves them on until the Mac restarts. hidutil keeps one mapping PER keyboard service and `--set` replaces it, shared with other apps (#67,
  BetterDisplay): apply reads every keyboard (`--matching keyboard --get`, a table), keeps every entry that is not ours
  (other pages too), and sets each group of keyboards with the same mapping through a `--matching` built from `hidutil list`
  and read back to select exactly them (else they get nothing and the menu says so); never a set without `--matching`, never a
  non-keyboard. The marker lists per group the matching, the entries added and the registry ids (same boot only); clear removes
  only those entries, only from those services, only if unchanged; a key another app maps on a keyboard is never replaced
  (status `keyRemapProblem`); unreadable mappings change nothing; a marker without a list (older versions) is only removed.
  A LocationID is named only for a service whose Transport is exactly `USB`: a Bluetooth one comes from the address and never
  reaches a matching, the marker or a log. An apply first clears what the marker (or this run) lists; if that fails nothing
  new is applied and the marker stays. Remaps made in the Rules window (#103) are `KeyRemap`s in the keyboard
  module's option `keyRemaps`, each for a `KeyboardTarget` (every keyboard, the built-in one by the Built-In column of
  `hidutil list`, or a vendor + product pair); `apply(targeted:)` picks the services of each target and reads `hidutil list`
  only if one names keyboards. The Rules window sends only `saveKeyRemaps` / `refreshKeyboards` / `listKeyRemaps`
  (UI-only commands); saving restarts the keyboard module, which clears the old remaps and applies the new. Keyboards are
  shown by kind and numbers, and (ADR-0049) for USB keyboards ONLY the HID `Product` string (over Bluetooth it is the device's
  Bluetooth name, user-set, often with the owner's first name: never read, the reader is not even asked; `kIOHIDProductKey` only, via `KeyboardProductReading` in
  Input/KeyboardProductNames.swift, read on the hidutil queue by `listKeyboards`, cleaned by `KeyboardName.clean`: no control or
  bidi characters, 40 characters, else the numbers). That name lives only in `KeyboardChoice.name` in memory for the sheet: never in
  a file, `dexLog`, a summary, a report or the marker, and never the Bluetooth name a user gave, a serial, address or location.
  Tests use a fake reader; the default `EngineDependencies.keyboardProductNames` reads nothing. A keyboard connected after the apply gets no remaps
  until the next save or start. Tests use `FakeHIDUtil` (it holds the mapping); the default
  `EngineDependencies.hidutil` never runs it.
- **The page Keys (#149, ADR-0058) stores nothing.** A key's role is read by `KeyRoles.reading` from what exists, and
  anything it cannot show exactly is "set up elsewhere" and never written. A new feature that uses a key (a setting or a
  trigger) must be added to that reading, or the page will write over it. Before a write the model reloads the config and
  writes only if the key still reads as shown. Two writes are one change: the second failing takes the first back. A rule
  with an action (or a name, or run from outside) is removed only after a yes. One dialog at a time: a button of the confirmation
  never sets another one (the closing dialog cancels it), so one question covers everything it removes. Actions are written only with Save (in the footer,
  never inside the part that scrolls: there it was below the edge and not found); an unsaved
  draft stays with its key and is never saved over a change from elsewhere. **Nothing writes or reloads without a click** (an
  autosave once retried a failing write for ever and pruned every backup). Caps Lock on F19 without a working rule does nothing:
  `KeyRoles.capsLockDoesNothing`.
- **Typing (#109, ADR-0054).** Nothing but the matcher's position is remembered of what is typed: no character, no key, in any
  property, log, status, recording or report (a test walks the state with `Mirror`; files are scanned for `dexLog`/`print`).
  No controller exists and no character is read while no abbreviation is armed. Every key that goes on must pass the matcher
  exactly once, in the order the app gets it: a new way to post a key must go through `TypingController.goingOn`. While an
  insertion runs every user key is taken and given back after it (wake event, through the tap proxy); every way it can stop
  gives the keys back and needs a test in `SnippetEngineTests`; `SnippetModelTests` (random, `MODEL_SEED`) must stay green.
  Typed text never holds Return or U+F700...U+F8FE and is at most 2,000 characters (else pasted); a text with more than five
  dates, or with `{clipboard}`, is rendered on main, not in the tap. **The clipboard restore has one owner**: the token of
  the newest `SnippetClipboard.put`; every plan that pastes ends its own token exactly once, and a token that no longer
  stands is not pasted. Snippet fingerprints come from `Engine.snippetPrints` (once per changed snippet), never
  `snippet.fingerprint` in a loop on main. Dexterity's own events carry explicit flags. Tests use `FakeTypingSystem`/`FakeClipboard`;
  no test posts a key or touches the clipboard. Every rule with a `typedText` trigger needs approval,
  whatever its actions.
- **The snippets panel (#109) types into another app.** It inserts only into the app it was opened over, and only what it listed
  then, unchanged, on and approved; all of it is asked again after the panel closed and once more as the text goes. **Every end
  from outside goes through `Engine.closeSnippetMenu()`** (app switch, Pause, sleep, a reload or save, the module stopping, a
  trigger or shape recording, Quit, the panel dismissed): it also drops a choice already made and gives the held keys back. A new way the engine can stop needs a call there and a
  case in `SnippetMenuEngineTests`. While it is open no abbreviation, typed rule or shortcut rule runs (only "Show snippets",
  which closes it) and the key engine holds nothing back.
- **A rule that does not apply takes no touch (#132, GestureArbiter rule 16).** As a touch begins (and at a rule 5 restart)
  `TouchSessions` asks `rules`: `Engine.touchRules` → `TouchRules` (index + one `RuleContext` + `ContextChanges`), nil while
  no gesture rule has conditions or an app filter. The arbiter then uses the recognizers of exactly the triggers
  `RuleIndex.applies(exactly:)` says, keeping up to `maxKeptSets` built sets (least recently used goes first). Never leave
  a trigger armed because a rule of a less specific zone applies. The context changes under resting fingers: whatever
  changes the front app or a variable writes first and then `ContextChanges.note()`s (`FrontAppTracker.activated`,
  `VariableStore`; tests use `activated`, not `bundleID.set`, when a touch is under way). An undecided touch compares that
  number per frame and asks again. A recognizer about where or when the fingers landed is an `AnchoredRecognizer` (keeps the
  real beginning: replayed while the touch is younger than a tap may last, else `takeOver` or out); one that measures
  movement is a `MovementRecognizer` and starts over, but takes no part once the touch had more fingers than it reads. A new
  recognizer must be one or the other, and a new anchored one needs `takeOver`. Never let a
  change make a tap or a hold out of resting fingers. Anything new in the arbiter that depends on what is armed belongs in
  `Armed` (`build`/`use`); `TouchRulesTests` (every recording, random rules, changes at random frames) must stay true.
  A click fails recognizers other than taps only if a click rule applies. Trigger recording arms everything; the
  visualizer takes the reason from `TouchDiagnostics.ruled` (armed with exactly the rules' gestures) and
  `TouchRules.whyNot`. The engine still asks again when a gesture fires.
- Timers of the input thread are `InputTimer`s (Core/InputTimer.swift, #181), never `CFRunLoopTimer`: macOS fires those about 0.1 s late
  for an app in the background. On another queue use `makeTimerSource(flags: .strict)`.
- macOS disables an event tap whose callback is slow; `KeyEventTap` re-enables it, but don't be slow.
- The Accessibility permission (#156): never name the pane in a text, use `AccessibilityPane.current.name` (tests and
  pictures pin it with `$override`; macOS 27.3's "Accessibility" pane is another one). On 27.3 `AXIsProcessTrusted()` is
  true when a single app may be allowed: ask `Permissions.isAccessibilityTrusted` (all apps). Only the window
  actions keep the plain call, because a chosen app may work there.
- AX coordinates have their origin top-left of the primary screen; Cocoa bottom-left (`WindowManager`).
- TCC grants are tied to the signature: always sign local builds with the team certificate.
- Log with `dexLog("…")` (Core/Log.swift), never `NSLog(text)`: NSLog's first argument is a format, and a `%@`
  from a rules file would crash the app. A test fails on any NSLog with interpolation (docs/SECURITY-AUDIT.md).
- Rule approvals (ADR-0034) need the `keychain-access-groups` entitlement, which only a provisioning profile
  grants: Xcode makes them with `-allowProvisioningUpdates` (wildcard development profile, 1 year; Developer ID
  profile for app.dexterity, 18 years). macOS checks the profile at every launch: an expired one stops the app
  from starting, so release.sh refuses an expired profile, a development profile (ProvisionedDevices) and one
  for another app id, and warns 60 days ahead. A build signed with the
  group but without a profile is killed at launch (exit 137); unsigned or no-team builds get -34018 and run.
  Every keychain query names the group and `kSecUseDataProtectionKeychain`; tests never touch the real keychain.
- A saved rule runs only through `Engine.runIfApproved` (ADR-0034). Never pass a rule's actions to the
  executor anywhere else, and never let a transport other than `ui` approve (`Command.isApproval`). On the
  input thread take the fingerprint from the index (`RuleIndex.fingerprint(of:)`), never `rule.fingerprint`.
  A waiting rule is read-only in the Rules window; saves send `basedOn` (`RuleEditorSession.madeFrom`).
  Approvals under way (`Engine.underWay`) count in the gate as done, a revocation too: anything new that reads or changes
  `storedApprovals` or `sessionApprovals` must know about them, and nothing writes the store on main while the queue has
  work (`writesNow`), or a revocation overtakes its approval. Quit writes revocations first and waits for them up to 5 s,
  for approvals 1 s in all; what is not
  written is asked again (`ApprovalWriterEngineTests`).
- **A key Dexterity holds down, or holds back, is as bad a bug as a stuck Command (#104, ADR-0048).** The key engine
  (`KeyArbiter`/`KeyEngine`) runs on the input thread only; nothing else posts its keys. Keys the engine holds are posted only
  through `KeyPosting` (tap proxy inside the callback, `KeySender` from the timer or an end): never post a held key from
  anywhere else, and no test or probe may post a real key (fakes only; the default `EngineDependencies` posts nothing).
  A key waits only while an armed recognizer can still match it, at most its `maxWait` (capped at 1 s): do not add a second
  timer, a second waiting list or a "forced release" from another thread. Each recognizer has its own time: one that ran out is out for that key, the others go on waiting (so a short chord
  recognizer never cuts a longer tap-hold short), and a match by recognizer j is held back only by a still-alive maybe of a recognizer with a smaller index (matches are
  remembered per index while the front of the queue is unchanged; a later key does not take one away). Keys that may not wait
  any more (`keysMayWait` false) end the engine first: what waits is forgotten, never typed. The watch also runs while a real
  key's up is still to be swallowed or replaced. An end takes the modifiers really down from the caller
  (`Environment.modifierFlags`, live from the session's keyboard state). A down's up follows its down per key code (`fates`), even if the armed set changes or a recognizer
  consumes the up: the arbiter sends the up of a typed key on its way. **An end forgets every fate**: afterwards an up goes on
  as typed (the tap may have been blind: Secure Input, sleep, disarmed), because an orphan up is harmless and a swallowed real
  up is a stuck key. The ups an end posts keep the modifiers that are still held, and a modifier is posted as a modifier change.
  **Every end calls `KeyEngine.endAll()`** (module stop through `Engine.stopModule`, Pause, sleep, a changed armed set,
  Secure Input and `keysMayWait` via the timer's watch while a key is held (a fixed time, typing cannot push it out), macOS disabling the tap, Quit): it posts one up per held key, forgets
  every waiting key (none is typed later) and is safe to call twice. A new way the engine can stop needs a case in
  `KeyEngineEngineTests`; `KeyModelTests` (random, seeded, `MODEL_SEED`) must stay green. Fail open: `keysMayWait` false
  (paused, asleep, recording a trigger, Dexterity or an unknown app in front, the app switcher holding Command) means keys go on
  as typed; `swallowsKey` keeps priority over the engine. Nothing the arbiter sees is logged, shown, recorded or reported (no
  `dexLog` in these files, a test scans); fixtures are hand-written timelines (`Fixtures/keys`), never real typing. Known
  limit of the foundation: a key that waited and is then typed is posted marked as Dexterity's own, so no shortcut rule runs
  for it, and a key the rules swallow while the engine is armed has its up passed. A recognizer's `id` must change when its parameters
  change (the armed lists are compared in order, order is precedence).
- **Hyper and Super (#105, ADR-0050).** The modifiers they hold are held by the key engine like any held key: put down
  only inside `KeyArbiter` matches (`HeldModifiersRecognizer`), let go by the key's up or by `endAll` (one up each, the last put
  down first), never posted anywhere else. The system does not know them, so a key that goes on while they are down is answered
  `KeyDecision.passAfter` and the tap ORs `heldModifierFlags` into it (key-downs, repeats and ups; the user's own modifier
  changes never: their own flags say whether they are down); the flags are added when the key goes on, after the keys that
  waited before it were decided, never at arrival. Events a recognizer posts itself carry the flags it gave them. Only a match
  with `carries` does this,
  so every other recognizer is exactly as before. Hyper and Super are armed by the keyboard module's settings, not by rules, and
  read at start (a save stops and starts the module: stopping lets go of everything and clears Dexterity's hidutil entries).
  Caps Lock goes through `HIDRemapController` with the user's remaps, never `hidutil` directly. A key other than Caps Lock is
  never a modifier key (the system knows a modifier's state and would put it on every key). A mouse click while Hyper is held
  does not carry the modifiers (only keys do). Two holders that share a modifier (Super under Hyper) share it: a holder's up lets go only of what it put
  down and no other holder or the user holds; nothing stays down. Recognizers read the flags of the moment (`evaluate(_:held:)`),
  never the first key's. A key that stays ordinary is `handle(ordinaryDown:)`, never `canWait: false` (that flushes the queue).
  Whether the user holds a modifier is known only from the real modifier changes the arbiter saw (`userDown`, cleared by every
  end, pruned by every real event whose flags show the key up and by Dexterity putting that modifier down itself, and trusted at a
  holder's up only if that up's own flags show it too; an idle blind interval can hide an up. Every end lets go of everything
  Dexterity put down): never from `Environment.modifierFlags`, which also shows what Dexterity posted (a carried modifier would look like the
  user's and stay down). A key code has one hold: a new press of a holder's key closes the old
  one (`closeOpenPress`, without its tap action; nothing is counted, so a lost up heals, ADR-0050 point 7). When a match is taken, the consumed ups are decided first and the recognizer is asked again with the modifiers as
  they are then, so a tap or a press goes out with what is really down; a user's modifier that decides a Hyper goes on first. The Hyper recognizer needs no clock of its own:
  it decides on the next key or the key's up, and the arbiter's `timedOut` hook asks it at its `holdTime`. Keep `timedOut`
  returning nil for every recognizer that has no use for it. Model test: `KeyModelTests` arms Hyper and Super (random sets).
- **Tap-hold, double press, keys together (#106, ADR-0051).** Same rules, plus: a modifier is never held back, so a double press
  of a modifier is a `ModifierDoublePressWatcher` in the arbiter's `watchers` (sees every real event while keys may wait, returns
  no decision, is reset by every end and while `canWait` is false); never make it a recognizer that waits. A recognizer whose
  `trigger` cannot run now (`canFire`) is skipped, and a remembered match whose trigger cannot run now is forgotten before it is
  committed, so a key never waits for a rule that would not run and is never taken for one that then does not. A watcher is fed only
  while its trigger can run (else it starts over). Double press and chord judge `flags ∪ held`; tap-hold judges `flags − held`. Triggers are run by the
  engine after the decision (`takeTriggers`), never from the arbiter. Tap-hold: a key pressed before the user's modifier is typed
  first (`testAKeyPressedBeforeTheUsersModifierIsNotLost`); never decide on a rolled key's press alone in the safe mode; one hold per
  key code, so two tap-hold keys on one code are refused (`problems`). Precedence = armed order (see ADR-0051 point 6); a recognizer's
  id holds every parameter. Every new way these can end needs a case in `KeyPressEngineTests`; `KeyModelTests` arms them (random).
  Fixtures: `tap-hold-*`, `chord-*`, `double-press-key*`. The files do not log (`KeyPressEngineTests` scans them).
- **A modifier pressed alone (#110, ADR-0055).** An observer like the double press: it returns no decision, holds nothing back, is reset
  by every end and while keys may not wait, and is fed only while its rule can run. A false press is worse than a missed one: anything
  unknown means no (mouse state, Secure Input). It does not wait for a double press. A new trigger of this kind must not ask the mouse
  at every event, only at the up. What else the up asks: the last key-down in `.hidSystemState` (another tool's tap may swallow the
  letter of a shortcut), the keys' real state for those down longer than 2 s, and the events' own times (`KeyEvent.eventTime`: arrivals
  that disagree with them by more than 0.1 s mean a stalled thread). Keys held back for a snippet insertion spoil the press
  (`KeyTapping.onDelayedKey`), also those an abandoned insertion posts again (`typingGivenBackMarker`, still the user's keys):
  anything new that holds keys and plays them later must call it. **Which layouts are used is private**: an action's title, a rule's default name, the status, `lastEvent`
  (a layout rule shows its trigger only), logs and reports never hold a layout's name or id; names are read for the screen only. Tests use
  `FakeKeyboardLayouts`/`FakePointerActivity`; no test switches this Mac's layout.
- **A layout per app (#110, ADR-0055).** `LayoutSwitcher` is the ONE observer of the input source (`watch` for "previous",
  `follow` for the module): never add another TIS observer. What an app had is read as it is left (`appCameToFront`), never from the
  input-source notification, which can come late; a switch still under way is not remembered, and asking for what is still selected
  takes its place (`unsettled`). Every switch goes through `maySwitch` (paused, asleep, Secure Input, own window, excluded app,
  quitting). Every new way the module can stop needs `hold()`/`stop()` and a case in `LayoutModuleEngineTests`. AX is never asked of
  Dexterity's own process (it would run AppKit off main). Module settings files that are missing take `enabledByDefault`.
- **Leader sequences (#107, ADR-0052 part 2): a mode that will not end is a dead keyboard.** The mode (`KeyArbiter.mode`) swallows the
  leader and every key down after it, and **their ups, also after the mode ended** (fate `.swallowed`; an end forgets fates as ever, so
  an up after an end goes on as typed: harmless). A repeat is swallowed and never counts. A modifier change goes on and never ends it. It
  starts only on a key at the head of the queue with `canWait`, after `closeOpenPress`, and is matched on the physical key, before layers
  and recognizers. It ends in `validateSequence` (timeout from the previous key, no candidate under `canFire`, `canWait` false),
  checked at the top of `handle`, at every head in `drain`, and in `timeUp`; the engine's one timer fires at `deadline`; `isIdle` includes
  the mode so the watch (Secure Input, `keysMayWait`) keeps running; `endAll` clears it and `KeyEngine` publishes `closed`. **A new way the
  mode can stop needs a case in `SequenceEngineTests`**; `KeyModelTests` has sequence rules next to everything else (always ends, a key
  outside the mode is never swallowed, nothing stays down). A key that matches nothing is never shown, logged or stored: only
  `sequenceMisses` (a count) and the neutral notice (a test scans the files for `dexLog`/`print`). The hint publishes with a
  generation that only grows; the panel drops older ones; it draws only and takes no click or focus. **A key taken from typing
  (leader, mode key, layer-mapped key, consumed press) goes through `closeTypedPress` first**, so a typed press whose up was lost is
  let go and never overwritten: the next feature that takes a key must use it too. A leader never starts where a shortcut rule on
  the same combination can run (`canFire` of that shortcut) nor where a held layer maps its key. F13 to F20 are read by name but
  their saved name stays `keycode:NN` (`KeyCodes.name(for:)` never returns `f13`): changing that would break saved rules and approvals.
  A shortcut file that says `f13` keeps main's fingerprint and is filed by `Trigger.matchKey` (`keycode:105`) in `RuleIndex`.
  **An end forgets every fate, but not the repeats of a taken key** (`KeyArbiter.repeatGuard`, ADR-0052): they stay swallowed until the
  key's up or its next real press; ups go on as typed. The leader's modifiers count as "still held" only until seen up
  (`SequenceMode.userModifiers`, or still held by Hyper/Super).
- **Layers (#107, ADR-0052).** A layer key is held like a tap-hold key; the keys it maps are NOT a recognizer's: the arbiter turns them
  in `drain` the moment they are the head of the queue while a hold with a layer exists (`layerKey(for:)`, `canWait` only: fail
  open), so a mapped key never waits, and a key that waited behind the layer key is mapped after the layer is on. Never turn a
  key anywhere else. The fate of a key code is kept until its up (`Fate.mapped`): the up and the repeats follow even if the layer
  key went up first; an end forgets every fate as ever. A mapped key is a key Dexterity holds (`held`), so **every end must let it
  go** (`endAll` posts one up; `LayerEngineTests` has a case for module stop, a changed setting, Pause, sleep, Secure Input, a
  disabled tap, keys that may not wait, Quit, twice, a conflicting save). **A new press closes the old one first** (round 3): when a
  code that still has a fate (turned into another key, swallowed, replaced) is pressed again, in `drain` for the head AND in `apply`
  for every consumed down, the old press is let go with exactly what its up would have posted (`closeOpenPress`, before the match's
  output) and the new one is decided like any fresh press. Nothing is counted (only a hold that carries modifiers keeps ADR-0050 point 7's count, a layer key does not,
  and `apply` releases such a hold properly instead of overwriting it), so an up that never came heals at the next press of the key and
  the other keyboard's later up goes on as typed (an orphan up is harmless). **No table of who holds a target**: every mapped press
  posts its target's down and every mapped up its up, whatever else holds that target; the target may come up early, never stay
  down, so every posted down (repeats too) is in `held` and the source's up and every end let it go. A stale "typed" fate
  (`.passed`) changes only where the key's own up goes. `endAll` clears the counts after the waiting ups are decided.
  A layer whose remaps are all refused is dropped (`noRemaps`): no F19, no key kept from others. A roll that ends in the tap of the
  layer key consumes everything up to the first pressed key (earlier ups come first, a Hyper let go meanwhile has let go).
  Modifiers on the output go down and up around the key's DOWN in the same post (`mappedEvents`); the up and the repeats are the key
  alone (one press = one Command tap to other apps), and the flags the SOURCE key carries on a real keyboard (Fn, keypad:
  `KeyFlags.keyOwnFlags`) are taken off, the output's own are added where the event is made (`makeCGEvent`). The tap of a layer key in a roll
  consumes only the layer key's down (`tapped`): consuming more would reorder the ups of keys that came before. A layer key
  conflicts (a problem, off) with a user's key remap, Hyper, Super, a tap-hold key and another layer; a remap with Hyper, Super,
  tap-hold and layer keys and with a key the user remapped; the settings never fix it silently. `KeyEvent.makeCGEvent` adds the
  flags a real keyboard gives a key (Fn on the arrows) and the autorepeat field of a repeat. `KeyModelTests` arms layers (random, two
  keyboards, blind gaps, canFire flipping): every press of a mapped key reaches the world once, as itself or as its key, and none stays down.
  Fixtures: `layer-*`. The files do not log (`LayerEngineTests` scans them).
- **Mouse keys (#114, ADR-0061): a button Dexterity holds is as bad as a stuck key.** Only `MouseKeyDriver` posts mouse events for
  them, and nothing but the arbiter's changes starts anything. What is on is what the arbiter's `Fate.mouse` records ask for
  (`syncMouse`): the same target from two keys ends with the last up; every end of the key engine ends all, and the driver is told
  again (`mouseEnd`); the driver lets go by itself after 30 s. Never query "is the button down" before letting go: post an up for every
  down posted. A switched-on layer holds no key, so it must end by itself: its key, Escape, its time (30 s at least while a key of it
  is down), `canWait` false, every end; a new way the engine can stop needs a case in `MouseKeyEngineTests`. `KeyModelTests`
  (`testRandomStreamsWithMouseKeys`) and the `mouse-*` timelines must stay true. A slide that holds the pointer wins over movement. A click by
  a key forgets an abbreviation under way. Tests use `FakeMouseKeys`; no test moves the pointer or posts a mouse event.
- **Macros (#114, ADR-0061): one that goes on when it should stop types and clicks in the wrong place. When in doubt it stops.**
  Only `MacroRunner` posts for a macro, only whole (down and up), only after `mayGoOn` under its lock; nothing is posted after a stop.
  **A new way the engine can stop, go blind or hand the screen to something else calls `macros.stop(reason)`** and gets a case in
  `MacroEngineTests` (and, if it is a state the runner can ask, in `Engine.macroBlocker`). A new thing that can be under way when one
  starts (held keys, a mode, a pointer hold, an insertion) is ended or keeps it from starting (`startMacro`, `beginMacro`). A macro plays
  only from `runIfApproved` (the `runActions` command refuses it). Dexterity's own events are marked, so they start no rule; a click
  Dexterity posts for something else counts as the user's (the safe side). Steps, places, apps and pauses are never in `dexLog`, the
  status, `lastEvent` or a report (the title says the count only). `MacroModelTests` (random, `MODEL_SEED`) must stay green. Tests use
  `FakeMacroSystem`; no test posts a key or a click or asks for a window.
- **Recording a macro (#114, ADR-0061) is the one place what the user types is written down.** It must not run unseen, run on after its
  end, or leave anything behind that was not saved. **A new way the engine can stop, go blind or change what runs calls
  `endMacroRecording(reason)`** (and a new command that saves goes into `Engine.isSave`), with a case in `MacroRecordingEngineTests`. Only
  `MacroRecordingController` hears events, only while recording; it only listens (every event goes on unchanged). Steps, places, apps,
  pauses and counts go only to the window that asked: never `dexLog`, status, `lastEvent`, a report or a recording. No rule runs meanwhile
  (the pause formula and `runIfApproved`). The random tests (`MacroRecorderTests`, `MacroRecordingEngineTests`, `MODEL_SEED`) must stay green.
- **Quit and close protection (#112, ADR-0060): an up follows its down.** A down that went on never has its up kept back
  (`passedDown`). An end (`QuitProtection.end`: module stop, settings, Pause, sleep, Secure Input, disabled tap, trigger recording,
  Quit) sends nothing and forgets everything but the repeats of a taken key (`repeatGuard`, carried over a module restart), or a
  held ⌘Q would repeat into an app. A new way the engine can stop needs a case in `QuitProtectionEngineTests`;
  `QuitProtectionModelTests` (random, `MODEL_SEED`) must stay green. A key the key engine types late is marked `KeyEvent.isTyped`
  by the arbiter and meets the protection in `send` / `ProtectedKeyPosting`: a new way the arbiter lets a user's key go on as
  typed must go through `carrying` (or `.typed`), or it gets past the protection. A rule's or a layer's keys are never marked.
- **The cleaning lock (#112, ADR-0060): a lock that does not end is the worst bug this app can have.** When in doubt it ends. The
  deadline is a monotonic time, looked at by the controller's timer, by both taps at every event and by the window's clock; none
  waits for another, so nothing of it may wait for main (a hung main thread must not keep the keyboard). A new way the engine can
  stop or go blind calls `endCleaning` and gets a case in `CleaningLockEngineTests`; a new reason says in `CleaningEnd.mayBeBlind`
  whether releases may have been missed (then none is ever kept back). Otherwise a swallowed press has its release swallowed, also
  after the end (the tap keeps its full mask until then), and a press that went on has its release go on. Dexterity's own events
  always pass. No rule runs while locked (`cleaningHoldsRules`, never the user's Pause). No key is logged, stored or shown;
  `CleaningLockTests` scans the files; `CleaningLockModelTests` (random, `MODEL_SEED`) must stay green. Tests use fake taps;
  the default `EngineDependencies.cleaningPointer` makes none.
- **Menu shortcuts (#113, ADR-0057) only look.** No key is held back, swallowed or posted and no menu item is pressed. The panel must
  not stay: every end goes through `Engine.closeMenuShortcuts()` or the machine, and a new way the engine can stop, go blind or
  change what is in front calls it and gets a case in `MenuShortcutsEngineTests`. A reading carries the machine's generation; an
  answer for another one is dropped. Accessibility is never asked about Dexterity's own process. Menu titles, app names and keys are
  never in `dexLog`, the status, `lastEvent`, a file, a recording or a report (a test scans the files). `MenuHoldTests.testRandomStreams`
  (`MODEL_SEED`) must stay green. Tests use a fake reader and timer; none asks a real app for its menus.
- **Complex rules (#108, ADR-0053).** A rule whose conditions do not hold does not exist: a new place that asks "is there a rule for this
  trigger?" must take the `RuleContext` (never the bare bundle id) from the same snapshot as the decision that follows. `VariableRules.problem` is the one rule for names and values (ADR-0053 point 2: letters and digits, 2 marks per letter at most, single inner spaces, `- _ . : / +`, apostrophes between letters, nothing `VisibleText` shows as a code point; compared and fingerprinted in NFC; `Rule.hasMisplacedConditionKey` refuses the word `conditions` anywhere but `trigger.conditional.conditions`): quotation marks and invisible characters
  in a name once let a name pass for two conditions in the approval list; `ApprovalDisplay` also escapes each part alone (`oneLine`). Every clash warning goes through
  `AppScope.overlaps` (apps and conditions). A variable is
  changed only by `Engine.runActions` (or `turnAllVariablesOff` / Pause / start / a reload's pruning), never from the action queue and never
  by a second thread-local copy; the input thread only reads `snapshot()`. Names and values are the user's words: never in `dexLog`, the
  status (`variablesOn` counts, `variablesRevision` counts changes), `lastEvent`, a problem report or a recording; the menu shows them through
  `VisibleText`, `getVariables` and `turnAllVariablesOff` are UI-only commands. Conditions are written inside the trigger
  (`{"conditional": …}`): never beside it, or an older version would run the rule without them. An unknown key inside `conditional` or a
  condition makes the rule unreadable. Conditions enter `RuleFingerprint` only when there are any (after everything else), so no existing
  approval changes: `FingerprintPinTests` pins values computed by the code of main before #108. A new action or trigger kind needs a case in
  the fingerprint writer, `ApprovalDisplay` and `needsApproval`. "Press several keys" holds 1 to 32 keys (more is an unreadable rule, never
  cut), each key is posted whole (down and up) through `KeySender.send`, and the sequence stops before the next key on Pause, sleep, the key
  tap stopping and Quit (`ActionExecutor.shouldStopKeys`); a `runActions` command with it is `execute` risk. The "same trigger" editor
  warning ignores rules whose conditions can never hold together (`ConditionCompatibility`); the other clash warnings stay conservative.
- **Keep awake (#172, ADR-0062): when in doubt, let the Mac sleep.** Only `KeepAwakeModule` takes assertions, at most one of each
  kind, and it lets go on every end (stop, switched off, Quit, a rule no longer true, the time over); a new way it can stop needs a
  case in `KeepAwakeEngineTests`, whose random test (`MODEL_SEED`) must stay green. It never touches the lid, `pmset` or `sudo`.
  The chosen apps are private: never in `dexLog`, the status, `lastEvent`, a summary or a report. Tests use `FakeKeepAwakeSystem`;
  no test takes a real assertion.
- **Mac load (#172): a tool that watches the load must not be the load.** With nothing asking (`MacLoadRhythm`) there is no timer
  and nothing is read. Nothing of it runs on main or the input thread. The menu's window keeps its views when it goes, so the
  section follows the window's visibility (and looks again every 2 s while it is shown), never `onDisappear`: if it failed, the 2 s
  reading would go on. The readings have two viewers (menu, Overview): `MacLoadModel.setViewer` tells the engine only of the first
  and the last; the Overview counts only while its window is visible and uncovered and Dexterity is active. A new way the engine can
  stop or sleep reaches the module and gets a case in `MacLoadEngineTests`; its random test (`MODEL_SEED`) must stay green. Readings
  and process names are never in `dexLog`, the status, a file or a report (a test scans the files). Tests use
  `FakeMacLoadSystem` and a fake notification sender; no test posts a notification or asks for the permission.
- **Quick actions (#172, ADR-0062): the Trash cannot be brought back.** The engine never empties by itself: only
  `confirmEmptyTrash` with the number of the open question, sent by the app's own window, once. Pause, sleep and Quit answer no.
  No default button; Return, repeating keys and keys Dexterity presses itself are ignored (`TrashQuestionPanel`). A rule with `emptyTrash` needs approval and only the
  app starts it. Ejecting never by force, never on main; `EjectChoice` leaves the startup disk and the disks of the app and the
  config folder. Names of volumes go only into a `QuickNotice` (card, on screen). Tests use fakes: no test runs a script, ejects
  or empties.
- A module option that holds JSON text needs an entry in `ModuleOptions.readers` (#160): text that cannot be read is then copied to
  backups/broken-… and named in the menu, before a save in the app writes over it.
- Edge slides hold the pointer (ADR-0036) by warping it to its place every 0.1 s; a hold ends by itself after
  0.25 s. `CGAssociateMouseAndMouseCursorPosition` does nothing here: it works only for the app in front.
  A held pointer is the worst bug this app can have: hold and release only through
  `Slider` (pointer queue, watchdog that needs no frame, with or without a hold). Every new way a
  slide can stop (a module, a pause, a reload, sleep, quit) must call `slider.endAll()` and get a test in
  `SliderEngineTests` (edge) and `SlideEngineTests` (3-5 fingers). Tests use `FakePointer`/`FakeLevels`; the default `EngineDependencies` never
  holds the pointer or writes a level, and no test or probe may change the Mac's real volume or brightness.
- **A stuck Command key (#90, ADR-0044) is one of the worst bugs this app can have**, as bad as a held pointer or a
  swallowed click: after a crash it stays down until someone presses it. Press it only through `AppSwitcherKeys`
  (behind `SwitcherKeyBackend`; the default `EngineDependencies` posts nothing, only `.live` is real, and no test or
  probe may post a real key), only from `Slider`, always through `KeySender` with the synthetic marker. **One worker owns
  the key**: nobody else posts, sleeps or touches the marker; everybody else writes a request under the condition. Do not
  add a second poster, a gate, a second watchdog thread or a "forced release" from another thread: the first two versions
  had them and each race was a stuck key or a stray Tab. The only exception is Quit (and a module that stops), through
  `cancelAndSettle`: if the wait (1.75 s from the end being asked for) runs out it marks the hold abandoned and posts ONE
  Command up from the caller if Command is held. An abandoned worker posts no more Tab or Escape but STILL ends with Command up
  (once Command down was posted no path leaves `work` without it).
  A hung `CGEvent.post` means a hung window server and is not defended against. Escape only if a Tab was posted; Command up
  that fails is retried every tick until 1.0 s after the end was asked for, the marker goes only after a success; typed keys are
  swallowed until 1.5 s, Quit waits 1.75 s (`AppSwitcherAbandonTests` fixes that order), so a bug here cannot take the keyboard away. **Every new way a slide can stop needs a case in
  `SwitchAppsEngineTests`**, and `AppSwitcherModelTests` (random, real queue, logged seed, `MODEL_SEED`) must stay green.
  The marker is written before Command goes down; unwritable means nothing is pressed. Switching the keyboard module off or
  reloading goes through `Engine.stopModule`.
- Switch windows (#88): a window's title is private. It lives in `WindowSwitchEntry` and the panel only: never
  `dexLog`, never a recording, a problem report or the Visualizer (a test scans the log lines). Titles come from AX,
  never from Screen Recording. AX calls to other apps never run on main or the input thread; a hung app costs one
  per-app timeout. Every non-lift end must cancel exactly once and close the panel (`SwitchWindowsEngineTests`); a new
  way a slide can stop needs a case there. A list ready later than 1 s after the lift is dropped. Tests use
  `FakeWindowList`; no test may list or raise this Mac's real windows. Escape cancels only while the panel is open
  and the keyboard module's tap runs. The window that is raised is the listed one: the AX element lives in the
  `WindowListing` object under the slide's token (`list`/`raise`/`forget`), never in `WindowSwitchEntry`; a stale
  element fails, nothing else of the app is raised. Quit waits for a raise at most 0.5 s on main.
- Brightness keys (ADR-0038): where macOS has no brightness, a slide presses F14/F15 for an app on
  `BrightnessKeyApp.known` (BetterDisplay only; add one only with evidence it answers F14/F15). That mode has
  no value: never show or invent a percentage. A key is pressed only on the levels queue and only while
  `Slider` says the slide goes on; Quit waits for the levels queue. Tests use `FakeBrightnessMac`; no
  test or probe may press a real key.
- Swipes (ADR-0041): with no diagonal armed for a finger count, `SwipeRecognizer` must stay the code path from
  before #58 (normalized, four sectors); `DiagonalSwipeTests.testWithoutADiagonalEveryAngleIsAsBefore` checks a
  grid of angles against a copy of the old decision. `SwipeDirection.allCases` is the four straight ones on
  purpose; all eight are `everyDirection`. An edge swipe is judged by where its fingers landed, never where
  they pass, and measures movement exactly as a swipe does (same frame, priority decides).
- Rotations (ADR-0042): a rotate recognizer exists only for finger counts with a rotate rule, so without one
  nothing changes. It must fail where a swipe is recognized (centre travel `swipeMinDistance`, measured by
  `SessionTracker` as the swipe does) and before a pinch (spread below `pinchMinRatioChange`). What keeps two-
  finger scrolls out is the arc ÷ travel test, not the 25°: `noise-scroll-03` turns 25.2° normalized. The
  visualizer's check arms rotations only for counts with a rule. `RotateMeasure` is the one implementation of the
  measure: the rotation and the turn (#86) both call it, so a change to it changes both, and `RotateTests` and
  `TurnTests` replay every real rotation. After a turn began it adds only the angle (centre travel and spread are
  ignored; a frame closer to the centre than the minimum radius adds nothing). Direction: counterclockwise is a positive
  angle with y up after `invertY`; never flip it anywhere else.
- Spreads (#91, ADR-0044): `PinchMeasure` is the one decision of a pinch (more fingers fail it, the centre's travel of
  `swipeMinDistance` fails it, then the normalized spread at `pinchMinRatioChange` either way): `PinchRecognizer` and
  `SpreadRecognizer` both call it, so a change to it changes both. One condition more: a touch that was already
  recognizable as a rotation is never a spread. Three real 2-finger rotations go on and draw the fingers together by
  35 % long after the rotation fired, where a pinch armed alone fires; so until it begins the spread also feeds a
  `RotateMeasure` (shared, no copy) and fails (`spreadAfterRotation`) if it said `.turned` on an earlier frame. The
  rotation's other answers never fail it; the pinch is untouched. `testNothingButAPinchBeginsASpread` and the real
  pinches in `SpreadTests` keep both true: never tune either away. After the start the spread is measured in mm (the
  normalized one stretches with the trackpad's shape, so fingers that only turn would change it); a frame under 1 mm
  or not a number adds nothing. How a begun slide, turn or spread ends by its fingers is one helper,
  `FollowedFingers.end`: a finger that was not there at the start is a landing (`.interrupted`) even when the count
  went down, because a lift picks in window switching.
- Fine settings (#62, ADR-0047): steps are applied once, by `GestureArbiter` through `GestureSettings.effective`
  (idempotent, middle step bit for bit as before); never read `sensitivity` anywhere else, and a new threshold goes in
  one kind's mapping. `SensitivityFixtureTests` keep every recording that fires nothing silent at every step; a factor
  that breaks it gets smaller (recording named in `SensitivityFactors`), never an exemption. A pinch, a spread, a rotation
  and a turn give way at `giveWayDistance` (the swipe distance before any step), never at `swipeMinDistance`, which is the
  swipes' stepped one; pinches and rotations have a second step for 3-5 fingers (`pinchChange(fingers:)`,
  `rotate.minTurn(fingers:)`), because only two fingers also scroll. Neither extra number is ever written to config.json.
  Palm rejection is only in `TouchSessions` (raw frames reach the recorder and the click tracker): a contact at palm size
  on its first frame never reaches the arbiter; one that grows within 0.1 s, undecided, starts the touch over
  (`GestureArbiter.restartTouch`); a later one ends it (`abandonTouch`, every recognizer `abandon()`s). Never feed the
  arbiter a frame that makes a finger vanish without one of the two. Haptics only through `Engine.playRuleHaptic` (after
  `runIfApproved`, never a click) and `Slider.onStep`; tests use `FakeHaptics`, the default plays nothing.
- Shapes (ADR-0046) are decided only at the end of a drawing and never allocate per frame: the path buffer is reserved
  once and capped, the comparison runs once at the lift. Every number is in `ShapeSettings`. `ShapeTests` (closest
  pair, 32 armed shapes) and `ShapeFixtureTests` (every real touch fires what it did with every shape armed; with only
  shapes armed none is a shape) must stay true: a real touch that is taken for a shape is fixed by a stricter condition,
  never by exempting it. Keys are only the four modifiers; nothing else of the keyboard is read.
- Own shapes (ADR-0046, #96): `shapes.json` is never created before the first save (missing = none). The engine builds the
  `ShapeLibrary` on main (`rebuildShapes`) and hands the same value to modules and touch sessions, which rebuild
  recognizers and drop a drawing under way when it changes; never a global library. Only `saveShape`/`deleteShape` write the
  file (UI only, they refuse when the file changed on disk meanwhile). Recording a drawing (`startShapeRecording`) holds the
  rules with `recordingShape` in the engine's pause formula (never the user's Pause) and arms nothing in the module; every
  new way it can end must call `endShapeRecording()` and get a test in `OwnShapeEngineTests`. A rule naming a deleted shape
  stays, and its shape is never armed. Names, ids and points never go into logs, summaries, status or the problem report.
  In the sheet one finger records only while a modifier key is held (the same keys for the whole drawing; none = pointing,
  no result, no notice), 3-5 fingers need none. Each recording has a number carried to the module and back
  (`ModuleContext.shapeRecorded(_:number:)`); main drops results of another number. The live path goes through
  `ShapeLiveFeed` (newest only, 60/s, only while recording). Shape ids are exactly `UUID().uuidString`, any other
  spelling is unreadable (kept), so a rule's id and the file's agree.
- Holds (ADR-0043) fire from a timer while the fingers rest (`holdTimers` in `TrackpadModule`, one per device,
  input thread), never at the lift. The timer is dropped, never fired, wherever a waiting tap is: `cancelWaits`
  takes both maps, and `dropWaitingTaps` (Pause, sleep) also calls `interruptRests`, so a later frame of that
  touch cannot fire it either. A new way the module can stop must drop it and get a test in `HoldModuleTests`.
  The engine refuses a hold while asleep. Holds are never recordable (a resting hand would record one), and two
  real resting hands (`noise-rest-02/03`) are a 5-finger hold: `RestTests` names them; never tune it away.
- 1-2 finger taps (ADR-0039) fire only with each finger's phase and the button state (`TouchFrame.pressed`):
  missing information means no tap. A tap waiting for a double tap is dropped, never fired, on every stop,
  reload, pause, sleep and device change; a new way the module can stop must drop it too (`dropWaitingTaps`)
  and get a test in `TapModuleTests`. A tap waits only if `ModuleContext.mayWaitForDoubleTap` says yes
  (engine snapshots: pause, sleep, the double-tap rule in the front app). Never read the buttons when no
  small tap, click rule, recorder or visualizer is armed. Landing zones (`TapZone.landingZones`) are never offered, decoded or written.
- The gesture check (ADR-0045) arms a step's gestures in `TouchDiagnostics` only: never in the real sessions,
  `smallTapsArmed`, the clicks or the mouse tap (`GestureCheckModuleTests`). It holds rules back with its own
  flag (`gestureCheckHoldsRules`), never by writing the user's Pause; `status.paused` is the user's. Every way
  a run can end (its end, Stop, closing the visualizer, `Engine.stop`) must clear the flag and the armed set;
  a new one needs a test in `GestureCheckEngineTests`. Run folders only by `GestureCheckRunName`.
- Swallowed clicks (ADR-0040) are the other worst bug: a click that should have happened, or a button left
  down. Decide at the button-down only (`Engine.clickDown`), and fail open: anything unknown, paused, asleep,
  recording, waiting, excluded, Dexterity's own window (either window the down names) or front app, stale
  frames, or a macOS setting that clicks without the button (tap to click, three-finger drag, dragging:
  `SystemGestureMap.clicksWithoutTheButton`, read on main only) → the click goes on. A
  swallowed down's up is swallowed and a passed down's up passed (`ClickPresses`), across reloads and stops
  (the tap drains); only Quit takes the tap away at once. A gap (macOS disabled the tap, or it stopped)
  forgets every press. Nothing in the click tap's callback may use AppKit or ask the window server. A one-finger click may keep the click back only in
  a corner (`ClickSuppression`). Every new way a click can be decided or a module can stop gets a test in
  `ClickEngineTests`/`ClickModuleTests`. Tests use `FakeMouseTap`; the default module taps nothing
  (`NoMouseTap`), only `EngineDependencies.live` makes a `MouseEventTap`, and no test posts a real click.
- A continuous rule is exactly one `adjustLevel` on an edge trigger (`Rule.isWellFormed`); anything else is
  never run. The executor skips `adjustLevel`, `runRule` refuses edge rules: a level only follows a finger.
- Sparkle's public key lives only in `SPARKLE_PUBLIC_ED_KEY` (project.yml). Empty = updates off, release.sh
  refuses. The private key is in the Mac Mini Keychain only; never run `generate_keys` without the owner.
- CI compiles with an older Xcode (26.3) than the Mac mini, so a green check.sh does not prove that CI compiles: give a literal like
  `.max - 9` its type, and no long chain of `+` or `??` in one expression (an array with a type and `compactMap`/`flatMap` instead).
- The skeleton was written without a compiler. Expect a first round of compile fixes (issue #1).

## Definition of done

- Acceptance criteria of the issue met; `./scripts/check.sh` green; CI green. Both once per finished module, not per step: the PR
  stays a draft while the module is being written, and `gh pr ready <n>` starts CI. After a fix: `gh workflow run ci.yml --ref <branch>`.
  Documents only: neither is needed.
- New logic in DexterityCore has tests; new gestures have fixtures.
- Every feature and update ends with translations: each new or changed user-visible text is in the
  catalogs in all supported languages (de, fr, uk, pl, es, ru), with macOS's own terms, in the same PR.
  `LocalizationTests` and `scripts/tests/app_catalog_test.py` (in check.sh) fail otherwise. After a change
  to the Kit's catalog, run `make strings` and commit the .lproj folders with it. Look at new
  windows in the longest language (usually German) for cut-off text.
- Docs updated: this file if architecture changed, an ADR if a decision changed, README if users see it.
- The PR description says what to check by hand on a real Mac (in English) and a 2–3 line summary for
  the owner (in Russian).
