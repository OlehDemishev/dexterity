# 0039. Taps with one and two fingers, double taps, corner and edge zones

Status: Accepted, 2026-12-18 (#55; approved by Oleh)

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
- **No click.** The trackpad module reads the mouse buttons (`CGEventSource.buttonState(.hidSystemState)`,
  read-only, no permission) into `TouchFrame.pressed` on each frame with fingers, but only while a 1–2
  finger tap or double tap is armed, or the recorder or visualizer runs. Measured on the Mac Mini: 12–16 ns
  for the two calls (left and right button), worst of 2000 under 1 µs, so it is a read of shared memory,
  not a round trip to the window server; reading it on every frame costs nothing worth saving.
  A frame where a button is down while **any** finger is pressing (making or touching) makes it no tap
  (`tapClicked`): a physical click needs a pressing finger for as long as the button is down, so a brisk
  two-finger click where the other finger is still landing or already lifting is caught too. Assumed, to
  check by hand: macOS's own click for "tap to click" comes as the fingers let go, on frames where none
  presses any more (breaking, or no fingers), so it does not reject the tap it came from. A button already
  down on the touch's first frame is not its click until it has been seen up once: tap to click with
  "dragging" on holds the button a moment after a tap, still down when the second tap of a double tap
  lands; a mouse button held in the other hand is the same. A physical click made while such a held button
  is still down cannot be seen; that is the one gap.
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
  count and for a zone on its chain (below), and the engine says yes when asked (`mayWait`, with the double
  tap it could become): not paused, not asleep, screens awake, no other user in front, and the double-tap
  rule applies in the app in front (`RuleIndex.match` on the same snapshots `fire` uses, input thread, no
  allocation). So a double-tap rule limited to one app slows single taps only in that app, and no tap made
  while paused or asleep can wait and fire after the condition ended. Otherwise it is decided at the lift,
  as fast as today. The engine sets its "asleep" flag before it asks the module to drop waiting taps, so a
  tap that lifts in between cannot begin to wait after the drop.
- The arbiter does not keep time. At the lift it returns `.waiting(trigger, token:, after:)`; the trackpad
  module puts a one-shot timer (`InputTimer` since #181) on the input thread's own run loop (never a sleep, never a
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
- A single tap, waiting or not, fires only if some single-tap rule uses its finger count (in any zone: then
  taps fire in every zone and the rules decide, as 3–5 finger taps always did). With only double-tap
  rules a tap that is no double tap fires nothing; a wait that ends so is `GestureEvent.expired`, and the
  touch visualizer says "waited for a second tap, but none came". A one-finger tap with no single
  one-finger tap rule is ordinary tap to click for the visualizer: no verdict, so it never floods the list.
- When GestureArbiter rule 5 starts a touch over (a stale first frame), the waiting tap is judged again
  at the touch's real start: a stale first frame "in time" never makes a touch seconds later the second tap.

### Corner and edge zones

Eight new `TapZone`s, precision `border`: `topEdge`, `bottomEdge`, `leftEdge`, `rightEdge`, and the four
corners. A strip is 12 mm wide where the device reports its size, 10% of the surface otherwise, at most a
quarter of the surface (`TapZoneSettings`). A point in two strips is in the corner, in one strip on that
edge, elsewhere in its quarter. The strip of a tap zone is independent of the edge-slide strip (ADR-0036).

A tap's fallback is decided by **where it landed**, never by which other rules exist. A tap at a point is
matched, most specific first, against: its corner (if in one), its edge or edges, its quarter, its part,
the whole trackpad (`RuleIndex.match`, the first rule that applies in the front app wins; the same chain
decides whether a tap waits for a double tap). Top/bottom edge before left/right in a corner, because the
upper and lower parts are the zones people already use.

An edge crosses a split line, so "left edge" alone does not say which quarter a tap lies in. Recognizers
therefore report a tap on an edge outside the corners as one of eight **landing zones**, half an edge each
(`leftEdgeUpper`, `topEdgeRight`, …), whose chain is the edge, the quarter, the part. They are internal:
not in `TapZone.allCases` (so never in the zone picker), refused when a rules file names one (the rule is
unreadable, like any unknown zone), written as their edge if ever encoded, and titled as their edge. No
zone a user can see was added for them, and files decode exactly as before. Chosen over a fired trigger
that carries its own chain because every other path (firing, approvals, the visualizer, `matchChain`)
stays one `Trigger` value, and over moving the chain into `RuleIndex` because the zone of the point is
then the only input. A test replays a grid of points on both trackpad sizes and an unknown one, with every
mix of other zoned rules armed: a rule for a quarter, a part or the whole trackpad matches exactly the taps
it matched before #55.

### macOS's own gestures (read-only, #7)

`SystemGestureMap` adds "Tap to click" (one-finger tap and double tap) and "Smart zoom"
(`TrackpadTwoFingerDoubleTapGesture`, on when the key is missing, as on a new Mac) to the warnings; the
two-finger secondary click and Look up were already there. Dexterity never writes them.

### Touch Visualizer

Every new reason is a whole sentence. The check arms one-finger taps only when a rule uses one; ordinary
pointing (moved or rested, far from the edges) still gets no verdict. A tap that waits gets its verdict
when it fires, in its own session's place. Corner and edge lines are drawn only when a rule uses such a
zone, so the picture of everyone else stays as it is.

When the arbiter begins a touch again after a stale first frame (rule 5), "held from before" is what that
first frame showed: a button that went down since then is this touch's click. A click whose button is
already down on the very first frame of a fresh touch cannot be told from a held button; real `click1`
recordings will show whether that ever happens.

## Consequences

- One- and two-finger taps work only from live input and from recordings made since #55. The fixtures made
  before it carry neither phases nor the button state, so they cannot show a small tap; they are replayed
  with everything armed, and once more as if they were live, where every one fires what it did, except
  `noise-touch-01` (a 45 ms still finger, "a click or a touch"), which by shape is a one-finger tap and only
  the missing button state could tell. New recordings are needed (below).
- Every threshold above is a guess until those recordings exist: small-tap movement 2 mm / 1.5%, contact
  size 2.5, the interval 0.3 s and its 0.05 s slack, the double-tap distance 10 mm / 8%, the strip 12 mm /
  10%, and the order of "the click comes after the finger lets go".
- A double-tap rule slows down every single tap with as many fingers, in the zones its chain covers and in
  the apps where it applies, by up to 0.35 s. The editor's checkbox says so in its tooltip.
- Recordings needed (each with `scripts/split-touches.py`, `--pairs` for double taps): `tap1-01…20`,
  `tap2-01…20`, `doubletap1-01…10`, `doubletap2-01…10`, `point-01…10`, `scroll2-01…10`, `click1-01…10`,
  `click2-01…10` (secondary click), `tap1-corner-01…10`, `tap1-edge-01…10`, `tapdrag1-01…05`
  (tap, then press and drag), `rest-thumb-tap-01…05`, with tap to click on and off.
