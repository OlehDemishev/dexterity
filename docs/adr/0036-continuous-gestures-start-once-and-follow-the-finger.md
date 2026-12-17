# 0036. Continuous gestures start once and follow the finger

Status: Accepted, 2026-12-17

## Context

Every gesture so far is discrete: it is recognized once and its rule's actions run once (ADR-0005). The
edge sliders (#65) are the first gesture that acts while it goes on: one finger slides along the left or
right edge of the trackpad and the display brightness or the volume follows it. #60 (volume, brightness,
switching windows by other gestures) builds on what is decided here. Input arrives about 100 times a
second; a `Command` or an action-queue job per frame would flood the engine (ADR-0003, 0006).

## Decision

**A rule.** A continuous gesture is an ordinary rule: trigger, app filter, on/off, approvals. Its trigger
is continuous (`{"trackpadEdgeSlide": {"edge": "left"}}`, edges `left`, `right`) and it has exactly one
action that follows a value: `{"adjustLevel": {"level": "brightness"}}` (`brightness`, `volume`). The
trigger fixes the axis and its direction: along the edge, up is more (after `invertY`). No other
direction option for now; one can be added later as an optional key. A continuous trigger with other
actions, or a level action under a discrete trigger, is refused by the editor and never runs (the index
leaves such a rule out; `ActionExecutor` ignores a level action). #60 adds triggers (a pinch or rotation
that goes on, a swipe that holds) and actions (window switching) to the same two lists.

**Recognizers.** `RecognizerState` gains `began(Trigger)`. A continuous recognizer
(`ContinuousGestureRecognizer`) reports its travel since the start (`progress`, in units of the full
range: 1 = 0 % to 100 %). The arbiter asks `shouldBegin` once, when a recognizer reaches `began`; on a no,
that recognizer fails and the session goes on as if it had never been armed. On a yes the session is
decided (every other recognizer fails) and the arbiter emits `began`, then `changed` on every frame
(also a resting one: it is the heartbeat), then `ended` on the lift, a second finger, a device that is
gone, a reset or a reconfiguration. `process(_:)` still returns triggers: a start counts as the trigger,
so recordings, trigger recording and the fixture replays see it like a discrete one.

**The edge slide** (`EdgeSlideRecognizer`) counts only a fresh touch (owner's rule): the session's first
frame has exactly one finger, and it is in the edge strip. It begins once that finger has moved the start
distance within the start angle of the edge's direction, within the start delay. A
finger that moves inwards or across, rests too long or is joined by another fails, and
the touch is ordinary pointing, tap or click. A finger that slides to the edge from elsewhere never
starts one: its first frame was not in the strip. The strip is 12 mm wide (8 mm at first, too narrow in the
owner's check); after landing only the angle limits a drift inwards. Strip width, start distance, start angle, start delay
and the travel of the full range live in `EdgeSlideSettings`, in millimetres where the device reports
its size (normalized fallbacks otherwise). A Magic Mouse never arms it (#63). No rule: no recognizer.

**The engine.** `runIfApproved` stays the one place a rule runs: for a continuous rule it starts the
`LevelSlider` instead of the action queue, after the same checks, once, at the start: trigger recording,
pause, excluded apps and the app filter (`RuleIndex.match` with the front app), the approval gate.
Nothing is checked per frame. `runRule` of a continuous rule fails: there is no finger to follow.
Per frame the input thread only adds the change of progress to a pending `LevelStep` under a lock and
schedules one job on the levels queue if none is scheduled. A `LevelStep` composes any number of clamped
steps into one (`min(H, max(L, x + s))`), so the newest value wins, nothing piles up, and a finger that
turns round at either end moves the level back at once, exactly as if every frame had been applied.
The job reads the start level once, then applies the step and writes. Brightness of the built-in display
goes through DisplayServices (opened with `dlopen`, every symbol optional); volume through CoreAudio's
`VirtualMainVolume` of the current default output (it covers devices with per-channel volume only).
Raising the volume unmutes it, as the volume keys do, also at 100 %. If the default output changes during a slide,
the slide goes on from the new device's level. A level macOS offers no control for (no built-in
display, an output without volume such as DisplayPort audio) is not changed: the indicator says so in
one sentence and Settings tells which edge can work on this Mac (`listSystemLevels`, a read).
(Amended by ADR-0038: where macOS has no brightness for any display but an app that answers the
brightness keys runs, such as BetterDisplay, the slide presses those keys.)

**The pointer.** Between the touch and the start the pointer moves as usual; from the start to the end
it stays. Mechanism (`WarpPointerHold`): `CGWarpMouseCursorPosition` to where the pointer is, at the start
and every 0.1 s after. After a warp macOS ignores the movements of every pointing device for the event
source's suppression interval (0.25 s); the next warp comes before that is over. At the end the interval is
set to 0 for one last warp, so the pointer is free at once, then back to macOS's default. Keys keep working
(the suppression filter permits them). No event tap, no permission, nothing per event, no display geometry.
A hold ends by itself 0.25 s after the last warp, so a crash or a stuck queue cannot leave the pointer held.
Measured on a Mac mini (macOS 27.3) with a Magic Trackpad, a real finger and another app in front, how far
the pointer moved during a slide: this way 1 pt; `CGAssociateMouseAndMouseCursorPosition(false)`, the first
choice, 474 and 722 pt (it works only for the app in front, which a menu bar app never is); swallowing
mouse-moved events in an event tap (with the association off) 0 pt, not chosen: it needs a new tap that sees
every movement and Accessibility, and nothing frees the pointer if that tap hangs. A real mouse moved or
clicked during a slide is ignored too; a slide lasts seconds.
Every way out releases it, idempotently: lift, second finger, device gone, module stopped, Pause, rules
reloaded or changed, display or system sleep, Quit (`Engine.stop`). The timer that repeats the warp is also
the watchdog, independent of frames: it ends a slide that has had no frame for 0.5 s or lasts longer than 60 s.

**Risk.** Changing volume or brightness is like a system command: `adjustLevel` runs no code, needs no
approval (ADR-0034) and saving such a rule is `modify` risk (ADR-0016). It cannot be run by name or by
`runActions` without a finger. `listSystemLevels` is `read`.

**Editor and recording.** The trigger list and trigger recording offer both edges ("Slide along the left
edge"); a recorded slide is recorded at its start, without moving the pointer or the level. Choosing an
edge for a rule with no actions adds the matching level (left brightness, right volume). The action list
offers "Adjust level" with a level picker.

**Defaults.** New users get two rules, off: left edge brightness, right edge volume. Existing users'
files are not changed (defaults are written only on first launch); they add the rule in the editor.

**Older versions** cannot read the new trigger or action: the rule is unreadable there, skipped and kept
(ADR-0030), and works again in a version that knows it.

## Consequences

No continuous rule: nothing is armed, nothing waits, no pointer call, no level read. DDC/CI for external
displays, BetterDisplay's own interface, and synthetic brightness and volume keys (for apps that take
those keys over) are later options, for step 6; not here.
The settings' first values wait for real recordings.
