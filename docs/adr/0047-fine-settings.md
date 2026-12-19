# 0047. Sensitivity per gesture kind, palm rejection, haptic feedback

Status: Accepted, 2026-12-19 (#62; approved by Oleh)

## Context

#62 (part J of `docs/plan/step-2.md`). Today four raw numbers can be set ("Max movement: 0.040"); everything else is fixed in code.
Every threshold was tuned on one person's hand, and all recognizers lean on each other: the distance that makes a swipe is also the
one that ends a rotation. A setting must not let one gesture take another's place.

What the recordings say about palms: there are none. The largest real finger has a contact size of 2.6 (a thumb at rest), usual
ones stay below 1.8. Where a palm begins is therefore a guess.

## Decision

### Sensitivity: five steps per kind, the middle is today

`config.json`, in `gestures`: `"sensitivity":{"taps":0,"swipes":1}`. A whole number from -2 (less) to 2 (more); missing or not a
number is 0, anything beyond is clamped. Optional keys, so no new schema version (as `doubleTapInterval` before).

| Kind | A step up (less effort) | Also moves |
| --- | --- | --- |
| Taps | 20 % more time and movement | taps beside resting fingers |
| Swipes | 20 % less distance | where a slide begins |
| Pinches | 20 % less change | where a spread begins |
| Rotations | 20 % less turning | where a turn begins |
| Holds | 20 % less time | |
| Following | 20 % less way for the full range | edge slides, slides, turns, spreads and the steps of window switching |
| Drawn shapes | 0.04 lower score, the margin to the next shape stays | |

The longest pause of a double tap gets a slider of its own (0.2-0.6 s): it is a time, not an effort. Force Click follows macOS's own setting.

Steps are applied on top of the raw numbers, in one place (`GestureSettings.effective`), before any recognizer is made. Recognizers,
the visualizer and the gesture check all get the effective values, so what the visualizer explains is what happens. The raw sliders stay,
under "Exact Values".

**A pinch and a rotation give way at the raw swipe distance, whatever the swipes' step.** Coupled to the step, "Less" for swipes
gave two-finger scrolls room to become pinches, and the recordings allowed it to move by 1 %: a slider without effect. With harder
swipes a movement between the two distances is now nothing at all.

**A factor may depend on the number of fingers.** Two fingers also scroll, so the recordings allow easier two-finger pinches and
rotations only a little; three to five fingers are not held back by that. The setting says so.

**The limit of a step is what the recordings allow.** At every step of every kind, each recorded scroll, rest, pointing and other touch
that fires nothing today must still fire nothing. A factor that breaks this is made smaller for that kind; no recording is exempted. At
the middle step every recording does exactly what it did.

### Palm rejection: off, normal, strong

`"palmRejection":"off"|"normal"|"strong"`, off at first: nothing is known about real palms yet, and a wrong guess would take fingers away.
The default is decided again after the hand test (#93).

- A contact whose size reaches the limit (4.0 normal, 3.0 strong; both above the largest recorded finger) is a palm until it lifts, even if it shrinks.
- A contact that is a palm on its very first frame is left out, also during a gesture: no recognizer ever saw it.
- A palm lands small and grows. One that grows into a palm within 0.1 s of landing, before any gesture was decided, is left out too, and
  the touch starts over with the fingers beside it, as if they had landed now. Without that its first frames would be a tap of their own.
- A finger that becomes a palm later ends the touch's gestures: nothing more fires until the other fingers have lifted too, and a slide
  under way is interrupted, never completed. Changing the finger count in the middle of a gesture would invent one.
- A palm that stays down is no finger: once the others have lifted, new fingers beside it make gestures again.
- No size reported (old recordings, unknown devices): nothing is rejected.
- Clicks are not touched by it: whether a click is kept back is decided as before (ADR-0040).
- Recordings keep the palm's contact: they are raw. The Touch Visualizer draws it, marked as a palm.

### Haptic feedback: off, when a rule runs, also while following

`"haptics":"off"|"rules"|"rulesAndSteps"`, off at first.

- `rules`: one tap of the trackpad when a trackpad gesture ran a rule that passed every check. A click has its own feel and gets none.
- `rulesAndSteps`: also at each window in window switching, and once when a level reaches its end.
- macOS's public `NSHapticFeedbackManager` only, on main, at most one every 0.05 s. It plays only while a finger is on a Force Touch
  trackpad, so a gesture recognized at the lift may stay silent; the setting says so. Whether macOS plays it for an app in the background
  is checked by hand (#93). If it does not, the setting is removed rather than shown without effect; the private actuator calls would
  need a decision of their own.

### Three-finger drag

Dexterity shows whether it is on (read-only, as `SystemGestureMap` does) and opens macOS's Accessibility settings. It never writes it.

## Consequences

- Nothing changes for anyone who changes nothing.
- Easier swipes still win over a pinch or a rotation whose centre moves that far, when both have a rule.
- Raw numbers times steps can reach odd values; the effective ones are bounded to what the sliders allow today.

## Alternatives

- **One slider for everything:** simple, but a person whose taps fail may have perfect swipes.
- **A step per rule:** two rules on one swipe could then disagree about what a swipe is.
- **Rejecting palms by place or number of contacts:** the owner's real gestures start at the edges and use five fingers.
- **Palm rejection on at first:** without one recorded palm that would be a guess made for everybody.
