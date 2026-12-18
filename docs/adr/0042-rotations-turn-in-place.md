# 0042. Rotations turn in place

Status: Accepted, 2026-12-18 (#59; approved by Oleh)

## Context

#59 asks for rotation left and right with 2–5 fingers, told apart from pinches and swipes. One touch can turn,
spread and drift at once: a pinch turns a little, a swipe turns a little, and two fingers scrolling along an
arc (the wrist as the pivot) turn a lot. Everything that works today must keep working: with no rotate rule
the trackpad must decide exactly as before, and with one, every real fixture (taps, swipes, scrolls, resting
hands) must still fire what it fires. Continuous rotation (a level that follows the turn) is #60, not this.

## Decision

### The trigger

`Trigger.trackpadRotate(fingers:direction:)`, `{"trackpadRotate":{"fingers":2,"direction":"clockwise"}}`,
for 2–5 fingers; `RotateDirection` is `clockwise` or `counterclockwise`, as the user sees it looking down at
the trackpad. Discrete: it fires once, during the gesture, when the turn passes the threshold. No schema
change (ADR-0004): only a new case; an older Dexterity reads such a rule as unreadable, keeps it and never
runs it (ADR-0030).

**Which way is which.** The angle is measured with the trackpad's y axis pointing away from the user: 0 at
the bottom edge, as `TouchFrame` has it, after `invertY` (the same flip swipes up and down use). In that frame
a positive angle (`atan2` of the cross product) is counterclockwise. A device that reports y downwards turns
the other way unless `invertY` is on, exactly as its swipes up and down would be swapped; it cannot swap
rotations alone. `RotateTests.testDirectionFollowsTheYAxisAndInvertY` pins both.

### Measuring the turn (`RotateRecognizer`, `Gestures/Rotate.swift`)

- **Reference.** From the first frame on which all N fingers are down (fingers landing one by one are waited
  for, as the swipe and the pinch do).
- **Per frame, least squares.** Each frame with the same N fingers, paired **by id**, adds the angle that best
  turns the fingers' positions of the frame before into this frame's, each relative to its own frame's centre:
  `atan2(Σ a × b, Σ a · b)`. Relative to the centre, moving the whole hand turns nothing. It is the per-finger
  angle averaged with each finger weighted by the square of its distance from the centre, so a finger near the
  centre, whose angle is mostly jitter, hardly counts, and one exactly at the centre does not count at all
  (tested: two fingers 1 mm from the centre spinning ±170° every frame move a 30° turn of the others by under
  2°). Fingers may come in any order.
- **Unwrapping.** The per-frame angles are small; summing them gives the turn since the reference, past ±180°
  (tested to 270°).
- **Millimetres** where the device reports its size, so a circle on a wide trackpad is a circle; normalized
  otherwise.
- **Too close together.** A frame whose fingers are on average (root mean square) closer than 5 mm to their
  centre (0.04 of the trackpad without a size) adds nothing.
- **A finger lifts or lands.** A finger beyond N fails it (too many fingers). One of the N lifting, or one
  replaced by another between two frames, ends it (`rotateTooSmall` with the turn so far): a rotation is one
  set of fingers turning.

### When it is a rotation (`RotateSettings`)

It fires on the first frame on which all of these hold:

1. **turn ≥ 25°**;
2. **the turn moves the fingers around the centre at least 0.7 times as far as the centre has moved, with two
   fingers 1.2 times** (#82): arc (turn in radians × the fingers' RMS distance from the centre) ≥ that ×
   the centre's travel since the reference, both in millimetres where known. This is what tells a rotation
   from a scroll along an arc, and with two fingers from one finger moving beside a resting one. A
   rotation about the centre has no travel at all; one finger circling the other, which rests, moves the centre as far
   as the arc (ratio about 1.0, tested not to fire); a two-finger scroll that turns moves the centre two to
   four times as far as the arc (ratio 0.27–0.59 in the fixture below). A turn past 25° that fails this does
   not fail the rotation yet: the turn may still grow while the centre stays.

   **One finger resting, the other moving.** A thumb at rest and an index finger pointing sideways is, by its
   geometry, a pivot: with the fingers 50 mm apart, 25 mm of pointing turns 26.6° and moves the centre 12.5 mm,
   less than a swipe's distance. The first guess let pivots fire, as macOS's own Rotate does. The first
   recordings (#82, `rest2-point`) came within 0.4° of it: 24.6° in one touch on the Magic Trackpad, and 25° with
   the same frames read as a built-in trackpad. So **both fingers have to move**: a pivot's ratio is
   about 1.0 (1.01 at 25°, 1.2 only after 118° around the resting finger), and two fingers need 1.2. The price: a rotation made by keeping one finger still does nothing.
   With three fingers or more one at rest does not look like a turn, and a whole hand travels while it turns
   (ratio 1.1 to 3.1 at 25° in the recordings), so there the limit stays 0.7.

It **fails** for the rest of the touch when:

- the centre has moved `swipeMinDistance` (0.12, normalized), measured exactly as the swipe, the edge swipe and
  the pinch measure it (`SessionTracker`). A swipe or an edge swipe is recognized at that distance, a pinch
  fails at it: on that frame the rotation has failed too, so it can never be recognized on the same frame as a
  swipe or an edge swipe;
- the fingers' spread (mean distance from the centre, in millimetres where known) has changed by **35 %**: a
  pinch. A pinch needs 35 % too, so for a pinch measured the same way the rotation has failed as the pinch is
  recognized (first guess 25 %, see "Measured on real rotations");
- the trackpad is clicked during the touch (`noteClick`, ADR-0040);
- all fingers lift before it fired.

### Measured on the fixtures

The 122 real fixtures (Magic Trackpad: taps with 4 and 5 fingers, swipes with 3 and 4, two-finger scrolls,
pointing, resting hands) replayed through the recognizer with no threshold (`RotateTests.testHowMuchTheRealFixturesTurn`
and a script with the same arithmetic), for every finger count they reach, until the rotation would fail
(centre travel, spread, a finger lifting):

| Fixtures | Largest turn, mm (160 × 115) | Largest turn, normalized | Largest spread change |
| --- | --- | --- | --- |
| swipes, 3 and 4 fingers (28) | 4.0° | 5.1° | 10 % (11 % normalized) |
| taps, 4 and 5 fingers (74) | 1.1° | 1.5° | 2 % |
| resting hands, up to 7 contacts (3) | 0.6° | 0.6° | 2 % |
| two-finger scrolls (4) | **18.9°** (`noise-scroll-03`) | **25.2°** | 16 % (22 % normalized) |

`noise-scroll-03` is two fingers scrolling up along an arc: they turn 14° in the first 7 mm the centre moves
and 19° by the time it has moved a swipe's distance. Its arc ÷ travel is at most 0.54 (0.59 normalized), and
0.27–0.29 where its turn is largest. So the turn alone does not keep it out (without a size it even passes
25°); the arc ÷ travel test does, with 0.7 against at most 0.59. Counting only frames where arc ÷ travel ≥ 0.7,
no fixture turns more than 1.1°. Every fixture replays to its own trigger with every rotation of 2–5 fingers
armed on top of every tap, swipe (diagonals too), pinch, edge slide and edge swipe, on its own device and as a
Magic Trackpad and a built-in one; with only rotations armed none fires (tested).

The 25° turn is a margin over the swipes (4–5°) and taps (1.5°), and 1.3 times the largest turn of any
non-rotation fixture measured in millimetres. The spread limit is a margin over swipes (11 %) and, since the
first real rotations (#82), at a pinch's 35 %, not below it: real rotations change it by up to 28 %.

### Measured on real rotations (#82)

The owner's gesture check on a Magic Trackpad (156 × 110 mm) recorded ten two-finger rotations (thumb and index
finger), five each way, 3 and 5 finger rotations, and pinches that turn on purpose (five in, five out):

- The hand draws the fingers **together while it turns**: at 25° of turn the distance between the fingers had
  changed by 2-28 % (millimetres). With the first guess of 25 % two of the ten (one each way) were read as a
  pinch in. A **real pinch** is far away: when its spread has changed by 25 % it has turned at most 6°, and the
  pinches that turn (`pinch2-turning-in`, `-out`) stay pinches. So the limit is the pinch's own 35 %: the
  spread change at which a pinch is a pinch (`RotateSettings.maxSpreadChange`). The two rotations are in the
  fixtures (`rotate2-cw-05`, `rotate2-ccw-05`) and a test fails if they are a pinch again.
- **Both fingers move** in them: one of the ten has a ratio of 1.09 and one of 1.06 at 25° (the thumb starts
  later), and both pass 1.2 a moment later, as the turn goes on to 116-168° with ratios of 2.6 to 18. All ten fire.
- The small twists (`rotate2-small`, 16-22° at most) and the thumb resting while the index finger points
  (`rest2-point`) give no rotation. Rotations with 3 and 5 fingers that were made as asked were
  recognized as before.
- **Not settled.** The step "scroll with two fingers, the second landing late" gave no scrolls: the fingers moved in
  opposite directions and turned 26-79° clockwise while their centre moved 1-4 mm. Those are rotations in
  place, and armed rotations recognize them; they are not in the fixtures, and late scrolls are still to be recorded. A
  pinch is read in one pointing touch (`known-misses/rest2-point-05`), with 2-finger pinches armed.

### Against every other gesture (GestureArbiter rule 11)

- **Not armed, not there.** The arbiter builds a rotate recognizer only for finger counts that have a rotate
  rule (ADR-0005). Without one, that count is decided exactly as before #59: the code path is the same.
- **Priority 12**: after the pinch (10), before the edge swipe (15), the swipe (20) and the tap (30).
- **Swipe, diagonal swipe, edge swipe.** Never on the same frame (the centre's travel, above). A rotation can
  win a touch only by turning 25° while the turn dominates the centre's travel, which no real swipe did.
- **Pinch.** Measured the same way, never on the same frame (the spread, above). They measure differently in one
  case: the rotation's spread is in millimetres, the pinch's normalized, so on a device that reports its size a
  turn of the fingers can change the normalized spread while the millimetre one stays. If both are then
  recognized on one frame, **the pinch wins** by its priority and only it fires (rule 2): a pinch that fires
  today must keep firing, and the pinch is the gesture whose measure saw the change. Tested with two fingers
  turning 90° in one frame on a Magic Trackpad (normalized distance +39 %). A turn that spreads less than 35 %
  and turns 25° first is a rotation, even where a pinch rule exists.
  **Known limit.** Because the pinch is normalized, on a trackpad that is wider than high a rigid turn from
  level towards upright stretches its spread by up to the aspect ratio (39 % on 160 × 115 mm, 60 % on
  160 × 100 mm). A rotation fires at 25° before that matters (at most about +12 % by then on the Magic
  Trackpad), but a turn held back by the centre's travel, or made with some natural spread, can reach the
  pinch's 35 % first where both rules exist, and the pinch fires. Measuring the pinch in millimetres would end
  this, but it changes how pinches are recognized today, with only ten real pinches (`pinch2-turning`) to hold it: left for
  the pinch's own work.
- **Tap.** A tap needs still fingers; no fixture tap turned more than 1.5°.
- **Click.** `noteClick` fails it, as it fails taps and edge swipes.
- **Two-finger scroll.** Fails on the arc ÷ travel test (above) or, once the centre has moved 12 %, for good.
- **Magic Mouse.** Never armed: its surface is under the fingers all the time (#63) and no turn on it was
  ever measured.

### Two fingers and macOS's Rotate

macOS turns what the app under the pointer shows (a photo, a map) when two fingers turn (`TrackpadRotate` = 1,
Trackpad → Scroll & Zoom → Rotate). `SystemGestureMap` now maps it, read-only as every other key, to the
two-finger rotation both ways, so the Rules window warns that both will happen. The key, its values and its
default of on are general knowledge; unlike the other trackpad keys it was not seen in the domains on the
owner's Mac. macOS has no rotation with more fingers.

### Everywhere a trigger lives

- **Approvals** (ADR-0034): new atoms only, `trackpadRotate`, the finger count and the direction. The canonical
  encoding v1 of every existing rule is unchanged (tested).
- **Rule editor**: a new section **Rotate** (macOS's name for the gesture) after Pinch, with both directions for
  2–5 fingers; "rotate left" and "rotate right" find counterclockwise and clockwise.
- **Trigger recording** arms all eight rotations, two fingers included: a two-finger scroll or pinch made while
  recording records nothing new by it (the tests above).
- **Touch visualizer** (ADR-0037): misses in whole sentences: turned too little (with the degrees), the centre
  moved (with the degrees and the millimetres), the spread changed (with the percentages), clicked. Its check
  arms exactly the rotations the rules have, direction included: an armed rotation can win a touch that
  would otherwise be a pinch or a swipe, so the check must explain those exactly as the real session decides
  them (tested, also for a turn the other way followed by a pinch). The price: a rotation no rule uses gets
  no "a rotation, no rule uses it" verdict.
- **Ready-made rules**: none.

## Consequences

- The 35 % spread is measured (#82); 25°, 0.7, 1.2 and 5 mm are still guesses that the real rotations did not
  contradict: one hand on one Magic Trackpad. Recordings needed (`Fixtures/touches/README.md`): the same on the
  built-in trackpad, scrolls along an arc with two fingers (the first run's
  were made with three), and scrolls where the second finger lands late.
- A rotation of 25° with two fingers is a deliberate twist; one with five fingers is a turn of the whole hand.
  If the recordings show hands turning less, the threshold can go down only as far as the scrolls allow.
- With a two-finger rotate rule, macOS's own Rotate still turns the picture in apps that support it.
- A rotation and a pinch of the same count, both armed: a hand that turns 25° first and then spreads runs the
  rotation, not the pinch.
