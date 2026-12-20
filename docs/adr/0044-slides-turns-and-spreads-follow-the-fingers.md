# 0044. Slides, turns and spreads follow the fingers

Status: Accepted, 2026-12-18 (#60; approved by Oleh). Extends ADR-0036; changes nothing it decided for edge slides.

## Context

#60 (part H of `docs/plan/step-2.md`) asks for gestures that act while they go on (began, changed, ended), an
ADR first on how rules describe them, and three first uses: volume, display brightness and switching between
windows. The owner decided (2026-12-18) that the variants this ADR first weighed against each other are all offered,
as choices in the settings, with the recommended one as the default.

One such gesture exists: the edge slide (ADR-0036). Its machinery is general already:
`ContinuousGestureRecognizer` (`progress` in units of a whole range), `RecognizerState.began`,
`GestureEvent.began/changed/ended`, `GestureArbiter` rule 7 (`shouldBegin` asked once, then `changed` on every
frame as the heartbeat, `ended` exactly once), `Engine.beginContinuous` → `runIfApproved(slideOn:)`, which
checks recording, pause, the app filter and the approval gate once at the start, and `LevelSlider` (one slide
at a time, per-frame work is a lock and arithmetic, levels on the levels queue, the pointer held by
`WarpPointerHold`, a watchdog that needs no frame). What is specific to edges is only the recognizer
(`EdgeSlideRecognizer`), the trigger (`trackpadEdgeSlide`), the one action (`adjustLevel`), the pointer hold and
the `Rule.isWellFormed` / `followedLevel` pair that ties them.

Two things are new. Step 2 added the discrete gestures that a continuous one would share fingers with: swipes
with diagonals (ADR-0041), rotations (ADR-0042), holds (ADR-0043), and the pinch from step 1. And window
switching is the first continuous action that is not a level: it walks a list and must end in a choice, and the
obvious way to build it (hold Command, press Tab) has the failure class of the held pointer (ADR-0036) and the
stuck mouse button (ADR-0040): a key left down makes the Mac unusable.

## Decision

### Which gestures follow the fingers

Three new continuous triggers, each the "held" form of a discrete gesture that exists, measured exactly as that
gesture is, and the edge slide unchanged:

| Trigger | JSON | Fingers | Follows | More is | Begins where |
| --- | --- | --- | --- | --- | --- |
| slide | `{"trackpadSlide":{"fingers":3,"axis":"vertical"}}` | 3–5 | centre's travel along the axis, mm | up / right | the swipe of that count would be recognized |
| turn | `{"trackpadTurn":{"fingers":3}}` | 2–5 | turn, degrees | clockwise | the rotation of that count would be recognized |
| spread | `{"trackpadSpread":{"fingers":3}}` | 2–5 | spread, log of the ratio | apart | the pinch of that count would be recognized |
| edge slide | `{"trackpadEdgeSlide":{"edge":"left"}}` | 1 | as ADR-0036 | up | as ADR-0036 |

`axis` is `vertical` or `horizontal`; there is no direction: a slide follows both ways along its axis.
"Up/right/clockwise/apart is more" is fixed, as up is for the edge slide; an optional key can reverse it later
without a schema change. Two fingers never slide: two fingers moving together are scrolling, and macOS scrolls
the app under the pointer at the same time (it cannot be intercepted, CLAUDE.md pitfalls). No continuous tap,
click or hold: they have no travel. A Magic Mouse never arms any of them (#63).

**Begins where the discrete gesture would be recognized**, on the same frame, by the same arithmetic
(`SessionTracker` for slide and spread, `RotateRecognizer`'s least-squares turn for the turn): the slide when the
centre has moved `swipeMinDistance` with the spread unchanged (as `SwipeRecognizer`), inside its axis's sector (the
four-sector rule, or within `straightMaxAngle` when a diagonal swipe of that count is armed, ADR-0041); the turn
at 25° with arc ÷ travel ≥ 0.7 (ADR-0042); the spread at a 35 % change with the centre still (as
`PinchRecognizer`). This is what keeps every existing arbitration true: whatever kept a scroll from being a
rotation, or a pinch from being a swipe, keeps it from being a turn or a slide. `progress` counts from the start
(as the edge slide's does), so the travel before the start changes nothing. The spread has one extra condition,
found with real recordings (#91): some 2-finger rotations go on and draw the fingers together by 35 % long after the
rotation was recognized, so a touch that was already recognizable as a rotation (the rotation's own measure, fed
until the spread begins) is never a spread; a pinch armed alone still fires on it. After its start the spread is
measured in millimetres where the device reports its size, because the normalized spread stretches with the
trackpad's shape and fingers that only turn would change it.

After the start the measure is freed: a slide ignores sideways drift and the spread, a turn ignores the centre's
travel and the spread, a spread ignores the centre's travel. Only the finger count ends it.

**Full range** (`progress` 1 = 0 % to 100 %), in `ContinuousSettings` beside `EdgeSlideSettings`, millimetres
where the device reports its size, normalized fallbacks otherwise: slide 60 mm (the edge slide's travel), turn
120°, spread a doubling of the spread (`progress = ln(ratio) / ln 2`). First guesses; fixed for everyone, not
per rule (per-kind sensitivity is #62).

### A continuous and a discrete rule on the same fingers

Both may exist. On the touch, the continuous one wins **where it applies**, per trigger, decided at the start:

- Priorities: spread 9 (before pinch 10), turn 11 (before rotate 12), slide 19 (after edge swipe 15, before
  swipe 20). Each begins on the very frame its discrete twin would be recognized, so the lower number decides.
- At that frame the arbiter asks `shouldBegin` (rule 7). The engine says yes only if a continuous rule matches in
  the front app, is approved, the Mac is not paused and no other continuous gesture runs. On a no the recognizer
  is refused (`refuse()`) and the discrete twin, recognized on the same frame, fires as it would without it.
  So a vertical 3-finger slide rule for Music only leaves 3-finger swipes up and down working in every other app.
- Where both apply, the discrete rule of those fingers on that axis (or that turn, that pinch) never fires. The
  editor warns on both rules (`RuleWarning.followedInstead`, naming the other rule). A slide on one axis does not
  touch swipes on the other: a horizontal movement fails a vertical slide.

Rejected: firing the discrete rule too (one touch never fires two rules, ADR-0005); deciding by time (a swipe
that holds still becomes a slide): a swipe fires mid-movement, so the slide would have to wait and every swipe of
those fingers would be late.

### macOS's own gestures meanwhile

macOS's gestures cannot be intercepted; both act. The editor warns through `SystemGestureMap` (read-only), which
maps each new trigger like its discrete twin (a slide to both directions of its axis). Defaults below are from
the table in `Gestures/SystemGestures.swift`, confirmed on the owner's Mac mini:

- **Slide, 3 fingers.** Vertical: Mission Control / App Exposé (`TrackpadThreeFingerVertSwipeGesture` = 2,
  default). Horizontal: spaces or pages (`…HorizSwipeGesture` = 2). With Three-finger drag on, macOS drags with the
  button down. Usable only with that macOS gesture off.
- **Slide, 4 fingers.** The same with the four-finger keys (default 2): usable only with them off.
- **Slide, 5 fingers.** macOS has no five-finger swipe in its settings. Whether it treats five fingers as a
  four-finger swipe: not known, to be measured. If not, the one slide free by default.
- **Turn, 2 fingers.** macOS Rotate turns the picture in apps that support it (`TrackpadRotate`, default on):
  usable, with a warning. **3–5 fingers**: macOS has no rotation; free, unless the spread changes enough for a
  four- or five-finger pinch (not known, to be measured).
- **Spread, 2 fingers.** Zoom in apps (`TrackpadPinch` = 1): usable with a warning. **3 fingers**: macOS has no
  pinch; free. **4–5 fingers**: Apps / Show Desktop (`TrackpadFour/FiveFingerPinchGesture` = 2): usable only with
  those off.
- **Edge slide**: as ADR-0036.

### How a rule describes it

- **Continuous is a property of the trigger** (`Trigger.isContinuous`, as ADR-0036). The arbiter arms by trigger
  and `RuleIndex` matches by trigger; only the trigger can say, before anything fires, that a touch will be
  followed.
- **Continuous actions**: `adjustLevel` (as today) and one new, `{"switchWindows":{"style":"windows","pick":"lift"}}`. `Action.isContinuous` is
  true for both. Any continuous trigger may carry either.
- **`Rule.isWellFormed`** keeps its definition word for word: a continuous trigger with exactly one continuous
  action, or a discrete trigger with no continuous action. `followedLevel` becomes `followedTarget`
  (`.level(SystemLevel)` or `.windows`). A rule that is not well formed is left out of the index and never runs;
  `runRule` refuses every continuous trigger (already: `Engine.execute`, `.runRule`); `ActionExecutor` skips every
  continuous action (already: `action.isContinuous`), so `runActions` cannot switch windows without a finger.
- **Mapping from progress to effect** belongs to the action, not the rule: a level is smooth (`LevelStep`, or 16
  presses per range in the brightness-keys mode, ADR-0038, unchanged); window switching is steps, one per 1/8 of
  the full range, counted like `KeyStepper` (a step from where the last was counted; turning back steps back at
  once; a trembling finger steps once).
- **Format (ADR-0004).** Only new cases and values: no schema bump. Every edge-slide rule reads, writes and
  fingerprints byte for byte as today. An older Dexterity reads a new trigger or `switchWindows` as unreadable,
  keeps it and never runs it (ADR-0030); a flag on an existing trigger would instead be dropped silently by the
  lenient decoder and turn the rule into another one (rejected below).

### The engine: one slider, two targets

`LevelSlider` becomes `Slider` with a target per slide: `.level(SystemLevel)` (all of today's code) or
`.windows`. Unchanged: one continuous gesture at a time for the whole Mac, whatever the device (one pointer, one
indicator); `begin` / `changed` / `end` from the input thread only take the lock and queue work (ADR-0006); every
check happens once, in `beginContinuous` and `runIfApproved(slideOn:)`; nothing is checked per frame.

**The pointer is held only for the edge slide.** It is the only one-finger continuous gesture; 3–5 fingers
do not move the pointer, and 2-finger turns and spreads are not pointing. A slide carries `holdsPointer` (true only
for `trackpadEdgeSlide`); without it no warp is made. The watchdog no longer depends on the hold: it runs on the
pointer queue for every slide (no frame for 0.5 s, longer than 60 s) and renews the hold only when there is one.

**How it ended.** `GestureEvent.ended` gains a reason: `.lifted` when the recognizer's finger count went down
(the normal end: fingers rarely leave together, so the first lift ends it), `.interrupted` for everything else:
a finger landed, a device gone (`close`), `reset`, a reconfiguration, time going backwards. A level ignores the
reason (it was applied as it went). Engine-side ends (`endAll`) are always interruptions.

### What can be chosen

Every variant is offered; nothing is fixed to one hand's habits. Where a choice belongs to a rule, it is in the
rule, so two rules may differ; a key missing in a file means the default.

| Choice | Where | Values (default first) |
| --- | --- | --- |
| Gesture | the rule's trigger | any held form of the table above: slides, turns, spreads, edge slides, with every finger count |
| What it changes | the rule's action | volume, brightness, switch windows |
| How to switch | the action, `style` | `windows`: Dexterity's own list of windows; `apps`: macOS's app switcher (Command-Tab) |
| How it ends | the action, `pick` | `lift`: lifting picks, sliding back to the start cancels; `rest`: the selection is picked only if the fingers rest on it for 0.3 s before they lift, any other lift cancels |

No trigger is refused because macOS uses the same fingers: it is offered with the warning that names macOS's
setting. Ready-made rules, all off: volume with a 3-finger turn, switch windows with a 5-finger slide left and
right. Escape cancels in both styles while the list is open.

### Switching windows: Dexterity's own list (`style: windows`, the default)

**No key held.** At `began` a list of windows is made, shown in a panel of Dexterity's
(app icon and window title, laid out along the gesture's axis so the selection moves the way the fingers move),
the steps move the selection, and only a lift picks (as `pick` says): the chosen window is raised and its app activated. Every
other end cancels: the panel closes and nothing changes.

- **The list.** Windows of regular apps on the current Space, front to back, not minimized, not hidden, not
  Dexterity's own: order and owner from `CGWindowListCopyWindowInfo` (on-screen, layer 0), titles and raising
  through Accessibility (the windows module already needs it, `WindowManager`). Matching a CGWindow to its
  AXUIElement by app and frame (public API); the private `_AXUIElementGetWindow` only if that proves unreliable on
  hardware, decided in that step's PR. No thumbnails (they need Screen Recording).
- **Threads.** The list is built off the input thread and off main's critical path (AX calls to other apps can
  take long; their time is to be measured), the panel shown on main when the list is ready. Steps counted before
  then are not lost: the selection is computed from the steps counted so far.
- **Start.** The front window is selected; one step selects the next. Lifting on the front window changes
  nothing. Steps clamp at both ends of the list (no wrap): a finger that overshoots and comes back is predictable.
- **Commit** happens on main, after `.lifted`, only if that slide is still the newest and was not ended by
  `endAll` meanwhile, and only if the list was ready within 1 s of the lift (otherwise cancel: a late switch the
  user no longer expects is worse than none). A window that vanished meanwhile is skipped: nothing happens.
- **Every way it ends**, and what happens: lift → pick, or cancel as `pick` says; finger landed, device gone, reset, reconfiguration, time
  backwards → cancel; Pause, rules reloaded or changed, module stopped, system / display sleep, a switch to another
  user, Quit (`Engine.stop`), watchdog (no frame 0.5 s, 60 s) → cancel (all go through `endAll`, as for levels
  today); a crash → the panel dies with the process. In this style nothing is pressed or held at any time, so there is
  nothing to release and no watchdog beyond the slider's is needed.
- **Secure Input** does not touch it (no key events). Accessibility missing: the slide begins, the panel says
  "Dexterity needs the Accessibility permission to switch windows." and nothing is picked.
- **Approval** (ADR-0034): none, in either style. It runs no code; the only keys it presses are the fixed ones of the
  app switcher, never any from the file. It does what the user picks on screen, like
  `snapWindow`. Saving such a rule is `modify` risk (ADR-0016).

### Switching apps: macOS's Command-Tab (`style: apps`)

Command goes down at `began` with a first Tab, each step is a Tab (Shift-Tab back), and the end lets go of Command,
which is what picks. It switches apps, not windows. The editor says so beside the choice, and that a crash at the
wrong moment can leave Command down until it is pressed again. A held key is of the failure class of the held
pointer (ADR-0036), so:

- **One owner of the key.** Only the slider holds and releases it, through `KeySender` with the synthetic marker.
  Every end of the list above releases it. An end that cancels presses Escape first, so that macOS picks nothing.
- **A watchdog of its own** that needs no frame and no main thread: no frame for 0.5 s, or 60 s in all, releases the key
  (as built: the worker's own wait; see "Switching apps: as built").
- **After a crash.** A marker file is written before Command goes down and removed after it is up, as for hidutil
  remaps; a start that finds it posts Command up. Until then the key may stay down.
- **Never begun** while the user holds a modifier, or with Secure Input on: nothing is pressed, the panel says why.
- **The user's own keys.** While Command is held, a key the user types would be a shortcut (Command-Q). The keyboard
  tap lets go of Command before it passes such a key on; nothing about the key is stored or logged (ADR-0015).
  *(Changed 2026-12-19 by #90, for the owner to accept: the key is cancelled and swallowed, not passed on. See
  "Switching apps: as built".)*
- **It ships only if measured safe** on a Mac: whether macOS's switcher answers synthetic keys, and what it does with
  Command after the process is killed. If it does not work, this style is left out and the owner is told why.

### Volume and brightness

Unchanged in `Slider`'s level code: the same `LevelStep`, `BrightnessWay`, `KeyStepper`, indicator and ends as
ADR-0036 and ADR-0038. Only the full range comes from the trigger (60 mm, 120°, a doubling), and the pointer is not
held. In the brightness-keys mode a key is still pressed only while the slide goes on.

### Approvals and fingerprints

No continuous action needs an approval, so no continuous rule does; the gate is still asked once at the start, as
for every rule (a later action that needs one is covered without change). New atoms only, after the existing ones
in the pinned v1 encoding (`RuleApproval.swift`, `CanonicalWriter`): `trackpadSlide` + fingers + axis,
`trackpadTurn` + fingers, `trackpadSpread` + fingers, `switchWindows` + style + pick. Every existing rule's encoding is unchanged
(tested, as for #55–#59).

### Lifecycle and the input thread

Every way out of today's slide also ends the new ones: `slider.endAll()` already runs on pause, reload and rule
changes (`rebuildIndex`), a touch module stopped, sleep, display sleep, a session switch and Quit; a device gone
ends it in the arbiter. Each gets a test per target in `EdgeSliderEngineTests` (renamed `SliderEngineTests`) with
`FakePointer`, `FakeLevels` and a fake window list; no test touches real windows, levels or keys. The input thread
does per frame what it does today: arithmetic under the slider's lock.

### Rules window and Touch Visualizer

- **Trigger list**: the held forms sit in the sections of their twins (Swipe: "3-finger slide up and down",
  "… left and right"; Rotate: "3-finger turn"; Pinch: "3-finger spread"), marked as following the fingers. Not in
  trigger recording: armed while recording they would take every swipe, rotation and pinch (priorities above), so
  they are picked from the list; edge slides record as today.
- **Choosing one for a rule without actions** adds "Adjust volume" (edge slides keep their own default).
- **Action list**: "Switch windows" beside "Adjust level", both offered only under a continuous trigger. The two
  problems become one sentence each for any continuous trigger ("A gesture that follows the fingers needs exactly
  one action: Adjust level or Switch windows." / "… works only with a gesture that follows the fingers.").
- **Warnings**: macOS's gesture (above) and the discrete twin it takes over (`followedInstead`).
- **Touch Visualizer** (ADR-0037): misses are the twin's (too short, between directions, spread changed …); a
  begun gesture shows its progress and the end reason ("lifted: switched to Safari", "a finger landed: cancelled");
  `slideNotStarted` reads "another gesture that follows the fingers was under way". Its armed-with-everything check
  arms a held form only for finger counts that have such a rule, as for rotations (ADR-0042): armed, it would take
  touches the real session gives to a swipe or a pinch.

### Switching apps: as built (#90, 2026-12-19, for the owner to accept)

**Measured** on a Mac mini (macOS 27.3) with synthetic keys at the HID tap: Command down + Tab opens the switcher and Command
up switches; Shift-Tab goes back; Escape closes it with Command still down; after `kill -9` of the process that holds
Command, Command stays down (the session's flags still say so) and the front app does not change; another process that
posts Escape and then Command up clears it. So the style ships with the protections above, and these decisions:

- **One owner, one worker**: `AppSwitcherKeys` (behind `SwitcherKeyBackend`: `SystemSwitcherKeys` live, a fake in tests,
  `NoSwitcherKeys` in the default `EngineDependencies`). Only `Slider` uses it. ONE worker (a block on its own serial queue
  that runs while there is work, never the input thread or main) alone calls the backend, sleeps and touches the marker;
  everybody else only writes a request under one `NSCondition` and signals it (`begin`, `frame`, `finish`: a moment under
  the condition, nothing else, so the slider may call them with its own lock held). The shared state is the active
  request, one pending request (a newer begin replaces it), `closed`, `holding` and when the end was asked for. Posts go
  through `KeySender` with the synthetic marker; Command is a flags-change event exactly as measured. Several threads
  that may release one key were tried and were the mistake: there is no second poster. A `CGEvent.post` that hangs means the
  window server hangs; a second thread would hang as well, so that case is not defended against, only covered by the marker
  at the next start.
- **What the worker does**, top to bottom: refuse (nothing pressed) if a modifier is held, Secure Input is on, Accessibility
  is missing or the marker cannot be written; drop the request if it was cancelled or closed meanwhile; Command down (a
  failure removes the marker and refuses); about 50 ms; the opening Tab, which selects the next app, so the fingers' position
  0 (the app you were in) is one Shift-Tab back; then, waiting on the condition for at most the watchdog interval each time,
  one Tab or Shift-Tab per step until the switcher shows where the fingers are. A step that fails cancels. Positions below 0
  clamp; there is no upper clamp (macOS wraps).
- **The watchdog is that wait**: it needs no frame, no main thread and no timer. No frame for 0.5 s, 60 s in all, Secure
  Input coming on, or Quit ends the hold as a cancel and the worker tells the slider (`onStopped`) after it let go. The
  frame timeout counts only while the hold is not ended.
- **One end per hold, the first writer wins.** A lift that selected another app (and, for `pick: rest`, rested) is a pick:
  the switcher is caught up with where the fingers were (at most 16 steps; a quick flick that lifts before the first Tab
  still posts it), then Command up. If it cannot catch up it cancels, never a wrong app. Every other end (pause, reload,
  rule change, a module stopped, sleep, display sleep, a user switch, quit, a device gone, a finger landed, the watchdog,
  a newer slide, a typed key) and a lift on the app you were in or without the rest is a cancel: **Escape only if a Tab was
  posted** (a stray Command-Escape would reach the user's app), about 50 ms, Command up.
- **Times**, all counted from `releaseAskedAt`, which is set once per hold by whoever ends it first: a Command up that fails
  is tried again every tick until 1.0 s (one attempt is always made, however late); typed keys are swallowed until 1.5 s,
  whatever happens, so a bug here cannot take the keyboard away; Quit and a stopping keyboard module wait 1.75 s. After a
  successful up the worker waits (50 ms at most) until the backend no longer reads Command as down, so a key typed right now
  cannot become Command-Q. The marker is removed only after a successful up; `holding` is cleared last. An Escape that cannot be
  posted is tried 3 times, 20 ms apart, then Command up. `closed` or Secure Input turns anything that is not a cancel into one,
  a pick as well, in every turn of the loop and before the opening Tab; the slider is told (`onStopped`) only if the slide had
  not ended by itself.
- **Quit and a keyboard module that stops** call one `cancelAndSettle`: nothing pending starts, the active hold (a pick too)
  becomes a cancel, and the caller waits for idle. A begin that comes later is stopped by the slider (`close()`, or the
  keyboard module's `keyTapStopping` flag and then a tap that is not active; tested). If the wait runs out, the active
  request is marked **abandoned** and, only if Command is held, ONE Command up is posted from the caller (the single exception
  to "one worker"). An abandoned worker posts no more Tab, Shift-Tab or Escape, but **it still ends with Command up**: once
  Command down was posted there is no way out of the worker that does not go through it; the marker is removed after that.
- **The marker** `state/command-key-held.json` is written before Command goes down and removed after it is up. At start
  `clearLeftovers` is the worker's first job: a marker with Command still reading as down posts Escape and Command up; with
  Command up it is only removed (a stray Escape must not reach the user's app); without Accessibility, or when the release
  could not be posted, the marker stays for the next start.
- **Never begun** (nothing is pressed; the panel says why in one plain sentence): the user holds Shift, Control, Option
  or Command; Secure Input is on; Accessibility is missing; the keyboard module's key tap is not running (it is what
  protects the user next); the marker cannot be written. A refused slide moves no selection and feels no step.
  Otherwise Dexterity draws no panel: macOS shows its own.
- **The user's own keys — a change to the text above, for the owner to accept.** The tap does not let go of Command
  and pass the key on. A key typed while Command is held already carries the Command flag, and the open switcher acts
  on some keys itself (Q quits the app, H hides it), so passing it on could quit an app. The slide is cancelled and that
  key is swallowed **in the key tap itself**, for every non-synthetic key-down, auto-repeats included, before the
  auto-repeat branch, one cheap read of the machine's state; so a key already held down when the gesture began cannot
  become Command-Q either. Escape is one such key. Nothing about the key is stored or logged. Key-ups of swallowed keys
  are not stopped. The keyboard module switched off, or a reload, first lets no new switch begin, then ends the slide,
  then waits (bounded) for the release, and only then stops the tap.
- **Not an approval**: like every continuous action, the rule needs none; its fingerprint carries the style, so
  an edited file is a different rule for the approval store anyway.
- **Not tried**: Shift-Tab from the opening Tab onto the app you were in (macOS wraps only past the first app, so one
  Shift-Tab from the opening Tab should be the app you were in, but it was not tried); that Command up posted as a flags
  change is accepted exactly like the measured one on other macOS versions; Accessibility revoked in the middle of a hold;
  a Mac with a keyboard that is held down by the user's own finger at the same time.

## Considered and not chosen

- **Synthetic Command-Tab as the only way, or not at all**: the first draft refused it for the held key. It is now a
  choice, not the default, with the protections above.
- **Command-` (windows of the front app)**: no list on screen, one app only, the same held key.
- **Mission Control / App Exposé, then arrow keys**: animations, focus rules of macOS, and still keys.
- **"continuous": true on the discrete triggers** (`{"trackpadSwipe":{…,"continuous":true}}`): a swipe has a
  direction, a slide an axis; an older version would drop the unknown key and run the rule as a discrete swipe
  with a level action, which `isWellFormed` refuses, and saving it there would lose the key for good.
- **Continuity from the action** (any trigger with `adjustLevel` follows): the arbiter must know at the start
  whether to wait for a finger; two rules on one trigger, one of each kind, would be ambiguous.
- **Sensitivity and direction per rule**: more fields, fingerprints and editor rows before anyone asked; #62
  brings sensitivity per gesture kind.
- **Two fingers sliding** with a modifier key held, or replacing scroll: scrolling would still happen.
- **One continuous gesture per device**: two trackpads at once is not a use; one pointer and one indicator.

## Consequences

- No continuous rule: nothing new is armed, nothing changes, no window list is made.
- With a held form armed, its discrete twin of the same count fires only where no held rule applies.
- Every default macOS swipe of 3 or 4 fingers collides with a slide of that count; most users must switch that
  macOS gesture off or use 5 fingers, turns or 3-finger spreads.
- The first 12 % of the trackpad's travel of a slide, 25° of a turn and 35 % of a spread do nothing: that is
  the twin's threshold. Shorter starts are possible only after recordings show what they would take from scrolls.
- Thresholds and ranges are guesses until recorded.

## Left out of #60

Per-rule sensitivity and direction; continuous gestures of a Magic Mouse; scrolling or zooming as an action; a
switcher across Spaces, minimized windows, thumbnails; haptic feedback per step (#62).

## Implementation steps (one PR each)

1. **Slide + levels.** `trackpadSlide`, its recognizer (sharing `SwipeRecognizer`'s measurement), arbiter priority
   and rule 7's end reason, `Slider` with optional pointer hold and the watchdog independent of it,
   `ContinuousSettings`, fingerprint atoms, editor, warnings, visualizer, translations. Replays: every real swipe
   fixture with its slide armed begins a slide, and with it refused fires its swipe; with only slides armed, no
   scroll, tap or rest begins one.
2. **Turn + levels.** `trackpadTurn` on `RotateRecognizer`'s measurement; the same replays against rotations and
   scrolls.
3. **Switch windows.** `switchWindows` with both values of `pick`, the window list (behind a protocol, faked in tests), the panel, commit and
   cancel, every end tested.
4. **Switch apps** (`style: apps`): measured first, then the held key with every end, the watchdog, the marker and the
   start-up release tested.
5. **Spread + levels.** `trackpadSpread` on `PinchRecognizer`'s measurement.

**To measure on hardware** (Magic Trackpad and the built-in one): how far 3-, 4- and 5-finger slides travel and
how long the fingers take to leave at the end; whether a five-finger slide starts macOS's four-finger swipes;
whether 3–5 finger turns or spreads start a macOS pinch; how a two-finger turn mixes with scrolling; how long
the window list takes with many windows and apps; whether matching AX windows by frame is reliable; that the
chosen window comes to the front from a menu bar app.

**For the owner to record** (`Fixtures/touches/README.md`): slides up/down and left/right with 3, 4 and 5 fingers;
turns both ways with 2 and 3 fingers as on a knob, including re-gripping; spreads in and out with 3 fingers;
scrolls along an arc and pinches that drift, as negatives.

## Decided by the owner (2026-12-18)

- All variants are offered in the settings (above), not one chosen for everyone.
- Default for switching: Dexterity's own list of windows; on his Mac with a five-finger slide left and right.
- Order of work, not objected to: levels on the slide, then the turn, then switching.
