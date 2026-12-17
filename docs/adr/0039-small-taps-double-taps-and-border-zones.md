# 0039. Taps with one and two fingers, double taps, corner and edge zones

Status: Proposed, 2026-12-18 (#55)

## Context

Taps with 3–5 fingers have existed since the start (ADR-0005). #55 adds the taps everybody's hand makes all
day: one and two fingers. A finger that points, scrolls or clicks also lands, stays a moment and lifts, so
a careless one- or two-finger tap fires all the time. False fires are the worst failure here. #55 also adds
double taps (which make every single tap with as many fingers wait) and corners and edges as tap zones,
next to the halves and quarters of #19. Three things had no decision: when a small tap counts, how the wait
works without blocking the input thread (ADR-0006), and which rule a tap in a corner finds.

## Decision

### When a tap with one or two fingers fires

Decided at the lift, as every tap (ADR-0005 rule 3), by the session's maximum finger count. A tap with 1 or
2 fingers needs everything a 3–5 finger tap needs (short, still, all fingers down within the landing
window) and also:

- **Every finger pressed.** At least one frame where the finger's phase (`MTFinger.state`, #53) was
  making or touching. A finger that only hovered is no tap (`tapNoContact`).
- **No click.** The trackpad module reads the mouse buttons (`CGEventSource.buttonState`, read-only, no
  permission) into `TouchFrame.pressed` on each frame with fingers, but only while a 1–2 finger tap or
  double tap is armed, or the recorder or visualizer runs. A frame where a button is down *while every
  finger is still pressing* makes it no tap (`tapClicked`). macOS's own click for "tap to click" comes as
  the finger lets go (phase breaking), so it does not count. This ordering is a guess to check by hand.
- **Each finger still.** Each finger, not only the centre, stays within 2 mm of where it landed (1.5% of
  the surface when the size is unknown). Pointing and scrolling move more almost at once; two fingers
  pinching move apart while their centre stays.
- **Not a palm.** No finger's contact size above 2.5 (where sizes are reported).
- **No new finger.** A third finger id (one finger replacing another) makes it no 1–2 finger tap.
- **Known contact and button state.** A frame without phases or without the button state (recordings made
  before #53/#55) never makes a 1–2 finger tap: when in doubt, nothing fires (`tapContactUnknown`).
  3–5 finger taps do not need any of this and behave exactly as before.

Armed only when a rule uses them (ADR-0005 rule 1); never on a Magic Mouse (rule 8 of the arbiter: its
surface is touched to point and click all the time; #63 will give it triggers of its own). Edge slides keep
their strips: a finger that slides along an edge is a slide; a still tap in the strip is a tap. Trigger
recording does not offer the one-finger tap, as before (a hand on the trackpad would record it by
accident); the rule editor lists it.

### Double taps

A new trigger case, `trackpadDoubleTap(fingers:zone:)`, `{"trackpadDoubleTap":{"fingers":2}}` in a rules
file. Old files read as before; no schema change (ADR-0004). It has its own fingerprint atom (ADR-0034).
The editor shows it as a "Double tap" checkbox on any tap trigger, not as separate list entries; trigger
recording does not offer it (armed while recording, every recorded tap would wait).

GestureArbiter rule 9:

- A single tap **waits** only when an enabled, approved, well-formed double-tap rule exists for its finger
  count and for a zone on its chain (below). Otherwise it fires at the lift, as fast as today.
- The arbiter does not keep time. At the lift it returns `.waiting(trigger, token:, after:)`; the trackpad
  module puts a one-shot `CFRunLoopTimer` on the input thread's own run loop (never a sleep, never a
  block), `doubleTapInterval` + 0.05 s later. When it fires, `expireWaitingTap(token:)` returns
  `.resolved(tap)` if that tap still waits, nothing otherwise.
- A **second touch** that lands within `doubleTapInterval` (default 0.3 s, `GestureSettings`, written in
  config.json) of the first lift contests the wait: the timer then decides nothing. If it lifts as a tap
  with the same finger count within 10 mm (8% of the surface) of the first, it fires the **double tap** (in
  the first tap's zone) and only that. If its tap recognizer fails (it moved, more fingers, too long) or
  another gesture is recognized, the single tap fires first, at that frame, then whatever the second touch
  is. A second touch that lands later fires the single tap at its landing.
- A waiting tap fires **once** at most, and a double tap never also fires the single tap (tested).
- A waiting tap is **dropped, never fired**, when: the module stops, the rules or settings change (reload),
  the sessions reset, its device goes, Dexterity pauses, the Mac or the screens sleep, or another user takes
  the screen. A late lift after any of these must not run an action the user stopped expecting.
- A waiting single tap fires only if some single-tap rule exists for its finger count; with only a double
  tap rule, a lone tap does nothing.
- The wait is decided by the rules, not by the app in front: a double-tap rule limited to one app makes
  single taps with as many fingers wait in every app. Simpler and predictable; a refinement can come later.

### Corner and edge zones

Eight new `TapZone`s, precision `border`: `topEdge`, `bottomEdge`, `leftEdge`, `rightEdge`, and the four
corners. A strip is 12 mm wide where the device reports its size, 10% of the surface otherwise, at most a
quarter of the surface (`TapZoneSettings`). A point in two strips is in the corner, in one strip on that
edge, elsewhere in its quarter. The strip of a tap zone is independent of the edge-slide strip (ADR-0036).

The **less specific chain** a tap walks in `RuleIndex.match`, the first rule that matches wins:

| Zone tapped | Then |
| --- | --- |
| a corner, e.g. top left | top edge → left edge → top left quarter → upper part → whole trackpad |
| top or bottom edge | upper or lower part → whole trackpad |
| left or right edge | whole trackpad |
| a quarter | its part → whole trackpad |
| a part | whole trackpad |

Top/bottom before left/right because the upper and lower parts are the zones people already use. An edge
crosses two quarters, so it never falls back to a quarter, and a left or right edge crosses both parts.
A rule for a less specific zone does fire for the more specific zones under it; a double-tap rule for an
edge also makes taps in its corners wait.

### macOS's own gestures (read-only, #7)

`SystemGestureMap` adds "Tap to click" (one-finger tap and double tap) and "Smart zoom"
(`TrackpadTwoFingerDoubleTapGesture`, on when the key is missing, as on a new Mac) to the warnings; the
two-finger secondary click and Look up were already there. Dexterity never writes them.

### Touch Visualizer

Every new reason is a whole sentence. The check arms one-finger taps only when a rule uses one; ordinary
pointing (moved or rested, far from the edges) still gets no verdict. A tap that waits gets its verdict
when it fires, in its own session's place. Corner and edge lines are drawn only when a rule uses such a
zone, so the picture of everyone else stays as it is.

## Consequences

- One- and two-finger taps work only from live input and from recordings made since #55. The fixtures made
  before it carry neither phases nor the button state, so they cannot show a small tap; they are replayed
  with everything armed, and once more as if they were live, where every one fires what it did, except
  `noise-touch-01` (a 45 ms still finger, "a click or a touch"), which by shape is a one-finger tap and only
  the missing button state could tell. New recordings are needed (below).
- Every threshold above is a guess until those recordings exist: small-tap movement 2 mm / 1.5%, contact
  size 2.5, the interval 0.3 s and its 0.05 s slack, the double-tap distance 10 mm / 8%, the strip 12 mm /
  10%, and the order of "the click comes after the finger lets go".
- A double-tap rule slows down every single tap with as many fingers by up to 0.35 s. The editor's
  checkbox says so in its tooltip.
- Recordings needed (each with `scripts/split-touches.py`, `--pairs` for double taps): `tap1-01…20`,
  `tap2-01…20`, `doubletap1-01…10`, `doubletap2-01…10`, `point-01…10`, `scroll2-01…10`, `click1-01…10`,
  `click2-01…10` (secondary click), `tap1-corner-01…10`, `tap1-edge-01…10`, `tapdrag1-01…05`
  (tap, then press and drag), `rest-thumb-tap-01…05`, with tap to click on and off.
