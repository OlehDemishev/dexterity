# 0038. Where macOS has no brightness, press the brightness keys

Status: Proposed, 2026-12-17. Amends ADR-0036 ("a level macOS offers no control for is not changed").

## Context

ADR-0036 changes brightness only through DisplayServices, on the built-in display. On a Mac mini with a
monitor over DisplayPort or HDMI that does nothing: on the owner's Mac mini M4 (macOS 27.3) with an LG
ULTRAWIDE over DisplayPort, `DisplayServicesCanChangeBrightness` is false and `DisplayServicesGetBrightness`
fails (error 1000). Yet the keyboard's brightness keys do change that monitor there (#69): BetterDisplay
remaps the keyboard's brightness keys at HID level to F14 (down) and F15 (up) and answers those as hot keys.
F14 and F15 are also macOS's own shortcuts for "decrease/increase display brightness" (key codes 107, 113).
The owner wants the slide to change the brightness the Mac changes, not to talk to the monitor (no DDC).

## Decision

**Which way, in this order**, chosen again on every read and on every frame's target (`BrightnessWay`):
1. the built-in display, if it is awake and DisplayServices can change it (as before);
2. else the first awake external display DisplayServices can change (Apple's displays, some others);
3. else, if an app that answers the brightness keys is running, the brightness keys;
4. else nothing: the same sentence as before ("no display whose brightness macOS can change").

**Which apps.** One short named list, matched by the bundle id of a running application
(`BrightnessKeyApp.known`): BetterDisplay (`pro.betterdisplay.BetterDisplay`) only. An app is added only
with evidence that it answers F14 and F15. Dexterity does not query or control the app; it only looks
whether it runs.

**Pressing.** Key codes 107 (F14, down) and 113 (F15, up), key down and up, no modifiers but the Fn flag
these keys carry on a keyboard (a hot key for F15 does not answer an F15 without it), posted like a
rule's shortcut (`KeySender.press`, carrying `syntheticEventMarker`), from the levels queue, never from the
input thread. Posting keys needs Accessibility: without it the level is unavailable and the indicator and
Settings say "Dexterity needs the Accessibility permission to press the brightness keys."

**Steps.** 16 presses for the full range (the travel of `EdgeSlideSettings`, 60 mm), as macOS's brightness
keys have 16 steps. `KeyStepper` counts a press when the finger has gone a whole step from where the last
press was counted (at first, where the slide began): a finger trembling on a border presses once, and a
finger that turns round presses the other key after one step back from there. The input thread feeds the
stepper the finger's position on every frame under the slider's lock (arithmetic only); the levels queue
takes the presses counted so far, so frames that pile up behind a slow press lose no step and double none.
Presses counted before the slide switched to the keys (the app started mid-slide) are dropped.

**No value, no indicator of ours.** The level cannot be read this way. `LevelReading.pressesKeys` carries no
value; Dexterity shows no indicator during such a slide (the app shows its own) and never invents a
percentage. If the app quits mid-slide the target changes, the slide reads again and the indicator says
there is nothing to change.

**Ends.** Pointer hold, pause, approvals, watchdog and every way a slide ends stay as in ADR-0036. A key is
pressed only while the slide is under way: before every press the levels queue asks whether the slide that
counted it still goes on, so after a lift, Pause, a reload or the watchdog at most the press already being
posted is made. Quit waits for the levels queue (`Engine.stop`), so no key is pressed after the engine stopped.

**Risk.** No approval (ADR-0034): the two keys are fixed by Dexterity, a rule cannot choose a key, and the
action stays `adjustLevel`. The press is what the user's own brightness keys do.

**Settings.** Gestures → Edge sliders says in one sentence which app changes the brightness:
"BetterDisplay changes the brightness of this display; the slide presses the brightness keys for it." It is
read again when Settings opens and when any app launches or quits.

## Considered and not chosen

- **Dimming the picture** (scaling the display's gamma tables with `CGSetDisplayTransferByTable`): it would
  fight BetterDisplay over the same tables, it can only darken (the backlight stays as set, so it cannot
  brighten), and getting the original table back after reconfigurations and wake is fragile.
- **DDC/CI** to the monitor: ruled out by the owner (the Mac's brightness, not the monitor's); step 6 at most.
- **Synthetic media (system-defined) brightness events**: BetterDisplay has no event tap for them; they reach
  only macOS, which has no brightness for this display.

## Consequences

Without BetterDisplay (or another app on the list) nothing changes for a Mac mini: the slide says so. Whether
BetterDisplay answers posted F14/F15 exactly as it answers the keyboard has to be checked by hand on the real
monitor, as do the step size it uses and its own indicator.
