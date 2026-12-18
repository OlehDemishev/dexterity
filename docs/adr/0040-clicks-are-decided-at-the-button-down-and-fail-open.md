# 0040. Clicks are decided at the button-down and fail open

Status: Accepted, 2026-12-18 (#56; approved by Oleh)

## Context

#56 adds physical clicks of the trackpad with 1–5 fingers as triggers, with the zones of taps (ADR-0039),
Force Click, and a Middle click action with two ready-made rules. Unlike every trigger before, a click rule
may **keep the normal click back**: the app under the pointer gets no click, the rule runs instead. That is
the first time Dexterity swallows a mouse event. A swallowed click that should not have been, or a button
that stays down because its up was lost, makes the Mac unusable until a restart of the app, so the design
starts from how it fails.

Clicks are mouse events (the button), touches are multitouch frames (the fingers). Neither alone says
"a 3-finger click in the top left corner": the button does not know the fingers, and the frames only show
the button when the module reads it (ADR-0039, `TouchFrame.pressed`).

## Decision

### Where the clicks come from

A mouse event tap (`MouseEventTap`, a session tap at the head, `defaultTap`) on the **input thread**, the
thread that receives the touch frames (ADR-0006). On one thread the tap's callback reads what the newest
frames showed without a lock and without waiting for anything; the frames are not delayed by the tap and
the tap is not delayed by the frames. The tap sees the left and right buttons' downs, drags and ups; never
mouse moves, scrolls, other buttons or pressure. Its callback reads only documented `CGEvent` fields (no
AppKit on the input thread, CLAUDE.md rule 1).

Pressure (Force Click) has a tap of its own (`PressureEventTap`): listen-only, at the tail, on the **main**
run loop, where `NSEvent(cgEvent:).stage` may be used. It never swallows anything, so it needs no place at
the head. It hands each change of stage to the input thread (`perform`). It exists only while the module runs
and a Force Click rule is armed, and the click tap never restarts because of it. It is installed only while the trackpad module runs **and** a click or Force Click rule is
armed: someone without click rules has no mouse tap at all. It needs Accessibility; without it
`tapCreate` fails and every click goes on as usual. The trackpad module keeps `requiredPermissions` empty:
its gestures work without Accessibility, only clicks need it.

macOS turns off a tap whose callback is slow (or on user input such as Secure Input). Events pass meanwhile,
so on either disable event the module **forgets every press at once**, before the tap is switched back on and
before any later event (`ClickPresses.forgetAll`). Nothing seen after a gap is matched to a press from
before it: an up or a drag without a known press always goes on. The same happens whenever the click tap is
stopped (no click rule left and no swallowed press). Sleep needs nothing more: if the tap kept running, every
down is seen and starts its button over; if macOS disabled it, that is a gap.

### Which fingers clicked

`ClickTouchTracker` keeps, per device, the newest frame: when it came (the input thread's monotonic clock,
never the frame's own timestamp, which can be stale after an idle trackpad), how many fingers press
(phase making or touching) and their centre. At the button-down:

- **One trackpad with pressing fingers, frame at most 0.1 s old** → a click with that many fingers, its zone
  from where they press at the down (not where they landed; a click is a press, the fingers settle first),
  as precise as the most precise zone a click rule for that count uses, with the device's edge strips and
  `invertY` (ADR-0039).
- **No finger pressing** → not a click of the trackpad: tap to click (its click comes as the fingers lift),
  another mouse, a click Dexterity posted. Nothing is asked, nothing fires.
- **Unknown** (the newest frame with fingers is older than 0.1 s, a finger without a phase, two trackpads
  pressed at once) → the click goes on, nothing fires, the touch visualizer says the fingers were unknown.

A Magic Mouse never counts (its surface is under the fingers all the time).

**Is it the trackpad's click at all?** Clicks of every mouse reach the same tap, and the frames' button
state is the global one, so a click of another mouse while fingers rest on the trackpad would look like a
trackpad click. `ClickOrigin.isTrackpadClick` is the one place that decides; all of these must hold, or the
click goes on and fires nothing:

- the down event's `mouseEventSubtype` is 3 (`NX_SUBTYPE_MOUSE_TOUCH`, IOKit/hidsystem/IOLLEvent.h).
  Measured on the owner's Mac mini (macOS 27.3) at a session tap: 3 for the trackpad's clicks, 0 for about
  65 clicks of a Logitech mouse. The events could not be labelled per device, so "3 = trackpad" is very
  likely, not proven. `mouseEventPressure` was 1.0 for every down of both and is not used;
- the pressing fingers are on a trackpad (built-in or Magic Trackpad), not a Magic Mouse or an unknown device.
  Pressing fingers also tell macOS's tap-to-click click from a physical click, whatever its subtype: its
  fingers are lifting, not pressing.

There is no lead time: a brisk click whose fingers show up as pressing only in the frame of the down is still
the trackpad's (an earlier draft wanted them pressing 20 ms before the down, which would miss brisk clicks and
added nothing the subtype does not already tell). Whenever both hold, the touch under way clicked, whatever
the engine then decides, so `TouchSessions.noteClick` fails its tap recognizers.

### When a click is kept back: decided once, at the down

The engine (`Engine.clickDown`, called by the module on the input thread, snapshots only) decides at the
button-down, never later, into a `ClickPlan`:

- `.swallowed`: the rule ran **at the down**; the down, its drags and its up are swallowed.
- `.passAndFireAtUp`: the click goes on; at the up the trigger fires as any trigger does (`Engine.fire`,
  which checks pause, approval and the app again), unless the pointer moved more than 6 points (a drag:
  selecting text, moving a window stays a drag) or a Force Click rule ran during the press.
- `.pass`: the click goes on, nothing fires.

A click is kept back only when **every** check says yes, in this order; anything else lets it through:
not recording a trigger, not paused, not asleep, a rule matches in the front app (`RuleIndex.match`, the
zone chain, excluded apps, app filters), the rule is approved (`ApprovalGate`), it asks to keep the click
back and may (`Rule.suppressesNormalClick`, below), no macOS setting is on that makes clicks without the
button (below), Dexterity is not the front app, no menu of Dexterity is open, and neither window the down
names is one of Dexterity's own: the topmost window under the pointer (`mouseEventWindowUnderMousePointer`,
which may be another app's click-through overlay above ours) and the window that gets the click
(`mouseEventWindowUnderMousePointerThatCanHandleThisEvent`); either one being ours lets the click through. The last two
come from a snapshot (`OwnUISnapshot` in an `Atomic`) that main keeps current: the app's visible window
numbers (leaving out our own windows that ignore the mouse, such as the HUD, so a click under it on another
app is judged by that app's window) after each pass of its event loop (`NSApplication.didUpdateNotification`) and when a window closes,
and the menus being tracked (`NSMenu.didBeginTracking` / `didEndTracking`), observed on the posting thread
(main) so the snapshot changes at once. `OwnUIMonitor` publishes it unconditionally at the start and an
empty one at the stop, so the engine never keeps a stale "menu open" or a window number macOS may reuse.
The callback only reads it and never asks the window server. If the rule asks to keep the click back but cannot here (its own
window, Dexterity in front), it behaves as a rule that keeps the click: it fires at the up.

### Clicks macOS makes without the button

`TouchPhase.isPressing` means "in contact", not "the button is pressed". With tap to click (`Clicking`),
three-finger drag (`TrackpadThreeFingerDrag`) or dragging (`Dragging`, with or without drag lock) on, macOS
sends button-downs made from touches alone while fingers are in contact: a tap while a thumb rests in a
corner, the start of a three-finger drag. Such a down would look like a click of those fingers, and a rule
that keeps the click back would swallow the tap or the drag. Whether these downs differ from a physical
click in any field is not measured: all three settings are off on the owner's Mac.

So, carefully: while any of them is on in either trackpad domain, Dexterity **never keeps a click back**;
`Engine.clickDown` answers at most `passAndFireAtUp` (the rule still fires at the up, a drag fires nothing).
`SystemGestureMap.clicksWithoutTheButton` reads them (read-only, defaults off, an unknown value off). The
engine reads them on main only, never per event: at start, on every status refresh (reload, Rules window
asking for the system gestures, permissions, devices) and when System Settings stops being the app in
front, into an `Atomic` the down reads. Between a change there and that moment the snapshot is old, so no
click is kept back while System Settings is the app in front either; that covers the click that leaves it,
whose down arrives while it still is in front. Gap: a setting changed by other means (`defaults write`, a
profile) while Dexterity runs counts only from the next refresh. The rule editor warns on a click rule that keeps
the click back while such a setting is on (`RuleWarning.clickNotKeptBack`, naming the setting). This can be
narrowed once downs are measured with those settings on, if a field tells them from a physical click.

### Down and up always go together

`ClickPresses` keeps one press per button. A swallowed down always has its up swallowed, a passed down
always has its up passed, whatever happens between them:

- **Rules reload** between down and up: the press keeps what was decided at its down. If no click rule is
  left, the tap stays until the swallowed press's up, then goes.
- **Module stops** (switched off, Dexterity paused does not stop it): no new click is looked at, but the tap
  stays for a swallowed press's up, then goes ("drain").
- **Quit** (`Engine.stop`): the tap is taken away at once, a swallowed press or not, because the input thread
  is about to end and could serve no tap. The up of a press it swallowed then reaches the app: a lone up does
  nothing there, and no button is left down. This is the one way a half press reaches an app.
- **Every down starts its button over**: a press whose up was lost can never decide about a later one.
- **Two downs on one button** (two devices hold it: a mouse and the trackpad, two trackpads): the second
  down is not decided (the engine is not asked), never swallowed, never replaces the first press and fires
  nothing. The two ups look alike, so if the first press was swallowed it is let through from then on: its
  drags and whichever up comes first go on, the other up finds no press and goes on too. The app sees one up
  more than downs (harmless) and never a button left down; the swallowed press's rule has run, so it gets
  no Force Click either.
- **Watchdog**: while a press is held, a timer on the input thread looks at the buttons every 0.5 s
  (`CGEventSource.buttonState`, read-only); a press whose button is found up on **two looks in a row** lost
  its up and is closed, firing nothing (the button state changes a moment before the up event arrives, so one
  look could close a press whose up is on its way). It needs no event and no frame, and ends with the last
  press.
- **A drag stays a drag**: once the pointer is farther than 6 points from the down, the press is a drag for
  good, even if it comes back before the up.

### Fail open, every way

Paused, asleep, recording, the module stopped, the tap disabled by macOS, Accessibility missing, the rule
waits for approval, the front app excluded or not in the rule's apps, the fingers unknown or the frames
stale, two trackpads, a one-finger click outside a corner, Dexterity's own window or Dexterity in front: the
normal click happens. Each has a test with fakes (`ClickEngineTests`, `ClickModuleTests`); no test taps or
posts a real event.

### One finger: only in a corner

A click with 2–5 fingers may keep the normal click back anywhere. A click with one finger is how everybody
clicks all day: a rule that swallowed it on the whole trackpad, a half, a quarter or an edge would take
clicking away. It may keep the click back **only in one of the four corners** (a small square, ADR-0039).
Edges were considered and refused: the bottom edge is where a trackpad on a hinge clicks most easily, and
people click along every edge while pointing. The editor refuses such a rule with a sentence
(`DraftProblem.oneFingerClickKept`); a file that has one anyway is read, and the rule fires at the up with
the click let through (`Rule.suppressesNormalClick` is false). One-finger click rules that keep the click
work anywhere, like any trigger.

### A click is not a tap

With a click rule and a tap rule for the same fingers, only the click rule fires. Both orders are covered:
the frames show the button down while a finger presses (`TapRecognizer` fails with `tapClicked`, now for 3–5
fingers too), or the mouse tap's down comes first (`TouchSessions.noteClick`, which fails the tap
recognizers of the touch under way on that device).

### Stored in the rules file

`Rule.suppressClick` (bool), read leniently (missing → false: the normal click happens) and written only
when true, so files without such rules stay byte for byte as they were. Triggers `trackpadClick` and
`trackpadForceClick` with `fingers` and an optional `zone`. No schema bump: only new keys, all optional.

### Approval (ADR-0034)

A rule that keeps the click back needs an approval (`Rule.needsApproval`): written by another program, it
could take clicks away. So does the Middle click action (it clicks in the front app; a middle click pastes
in some terminals). The pinned fingerprint encoding gets new atoms in the way #55 added its double tap:
`trackpadClick`, `trackpadForceClick`, `middleClick`, and for a click trigger only, after the trigger,
`suppressClick` with `true`/`false`. No existing rule's encoding changes.

### Force Click

The second pressure stage (`NSEvent.stage` 2, read on main) of the held press of the trackpad that was let
through fires `trackpadForceClick` once per press, with the fingers and zone of the press's down. The press
may be on either button: a two-finger click and a corner click arrive as the right button (macOS's secondary
click). macOS itself gives a two-finger Force Click no meaning of its own (its secondary click happens at the
down as usual); for Dexterity it is simply the 2-finger Force Click trigger, and when its rule runs the
2-finger click rule does not also fire at the up. It never swallows anything; a swallowed press belongs to its click rule and gets no Force
Click. A Force Click rule that ran means the click's rule does not also fire at the up. Pressure events are
tapped only while a Force Click rule is armed. A press that moved like a drag (farther than 6 points at any
time) gets no Force Click: pressing harder while dragging is part of the drag.

The stage is read on main and handed to the input thread, so it may arrive after its press ended and while
the next one is held. Each stage is stamped with when it happened, in the module's monotonic clock (the one
each press's down is stamped with on the input thread): the module's now minus the event's age, measured on
main as `systemUptime` minus `NSEvent.timestamp`. Both are documented as seconds since startup on the same
uptime clock (not counting sleep; not measured), and only their difference is used, so the module's clock
need not be that one; a negative age (if they disagreed) counts as none. A stage that happened before the
held press went down belongs to an earlier press and is dropped. A real stage dropped because the down
itself reached the tap late is an accepted miss: a Force Click never loses a click. The pressure tap forgets its last stage when macOS disables it and when it
stops, so the first stage after a gap counts as a change. A Force Click that main was too busy to read in
time (the stage is stamped late, or arrives after the up) is missed: accepted, nothing wrong fires.

Where a Force Click cannot happen, nothing fires. The engine's status says why (`EngineStatus.forceClick`,
`ForceClickAvailability`): no connected trackpad reports Force Touch (IORegistry `ForceSupported`), or
"Force Click and haptic feedback" is off (`ForceSuppressed` in the trackpad domains); the rule editor shows
it as a warning. macOS's own Look up by Force Click (`com.apple.trackpad.forceClick` in NSGlobalDomain) is a
system gesture on the one-finger Force Click, the secondary click (two fingers, or a corner) one on the
click; both warn like other system gestures (#7). Dexterity reads these settings and never writes them.

### Middle click

The Middle click action posts the middle button's down and up at the pointer (`SystemMiddleClick`), both
marked with `syntheticEventMarker`, through the HID tap, from the actions queue (never the input thread). The
mouse tap ignores marked events and never sees the middle button anyway.

### Ready-made rules

Two rules, off at first: "Middle click with a 3-finger tap" and "Middle click with a 3-finger click" (the
latter keeps the click back). They are in `RuleFile.defaultRules`, so a new user gets them on the first
start and they run without an approval (`ApprovalGate.builtIn`). An existing user's rules file is never
changed behind their back: the Rules window's **Add Ready-Made Rule** menu lists the default rules missing
from the file (`RuleFile.readyMadeRules`, by fingerprint) and saves the chosen one, off, through
`upsertRule` from the Rules window, so it is the user's own and approved. No new command.

### Not recorded, listed

Clicks are not recorded as triggers: the user clicks to get around the Rules window while it records. While
recording, every click goes on and fires nothing. Clicks are picked from the list (group "Click"), with the
zone, Force Click and "Instead of the normal click" under the trigger.

## Consequences

- One new event tap, only for people with click rules, on the input thread; a slow callback would make macOS
  disable it, so the callback does no I/O and reads only snapshots. A second, listen-only tap on main only
  for people with Force Click rules.
- The thresholds (frame age 0.1 s, drag 6 pt, watchdog 0.5 s) are first guesses until recordings of clicks
  exist (`Fixtures/touches/README.md`). Guesses not verified on hardware: that a listen-only session tap receives
  pressure events (it may need Input Monitoring), that a right-button press also reports pressure stages,
  that a click's frames show the fingers as pressing within 0.1 s of the button-down, and that subtype 3
  holds for the built-in trackpad too.
- Quit with a swallowed press outstanding lets its lone up reach the app.
- Two devices holding one button: a swallowed press is let through from the second down on, so its app
  may see a lone up.
- A Force Click is missed when main is too busy to read its stage in time.
