# Touch recordings

Real touch sessions, replayed by `TouchRecordingTests` on every test run (ADR-0007). Change a recognizer
or a threshold and every file here must still come out as its header says.

## Format

One touch session per `*.dexterity-touches.jsonl` file (first finger down to all fingers up). Line 1 is a
header with `expected` (the trigger it must be recognized as, or `null` for "nothing") and a short `note`;
then one frame per line, timestamps relative to the session's first frame, coordinates 0…1 with 0 at the
bottom left, rounded to 4 decimals (the replay results are the same as with the raw values). A file
that ends with fingers down is replayed with a lift.

Recordings made since #53 also carry, all optional: `devices` in the header (number, kind and surface size
of each device; nothing that identifies it), `device` on each frame, and `size` and `phase` on each finger.
A session is one device's; the replay gives each device its own session. The files below were made before
#53 and have none of these; they load and replay exactly as before.

Since #55 a frame also carries `pressed` (was a mouse button down: a physical click), optional too. A tap
with one or two fingers needs the phases and `pressed`: a recording without them never shows one (ADR-0039).
A double tap is two touch sessions: one file holds both (`split --pairs`), and the replay ends with any tap
still waiting for a second one fired, as its timer would.

Since #61 (ADR-0046) a frame may also carry `keys`: the modifier keys held while it was recorded, only
`ctrl`, `opt`, `shift`, `cmd`, written only when known (while a shape rule that begins with keys, or the
visualizer, is armed). Replay needs them: a drawing with one finger begins only with its keys held. It is
lenient: a recording without `keys`, or with names it does not know, loads, and the frame has no keys. Nothing
else of the keyboard is ever recorded.

## What the tests check

- `testFixtureRecordings`: each file is replayed twice, once with only the expected trigger armed and
  once with every tap, swipe and pinch for 3 to 5 fingers armed (taps in every zone of the precision the
  expectation needs). Both must fire exactly the expected trigger; noise must fire nothing.
- `testFixturesOfOneKindInARow`: all files with the same `expected` go through one arbiter one after
  another, as live input does.
- `testFixtureRecordingsWithSmallTapsAndDoubleTapsArmed` (#55): the same with 1–2 finger taps and
  double taps with 1–5 fingers armed on top; `testFixtureRecordingsAsIfLiveWithSmallTapsArmed` once more
  with every finger "touching" and no button down, as if recorded live (only `noise-touch-01`, a still
  45 ms finger, is then a one-finger tap: only its missing button state could tell);
  `testFixturesOfOneKindInARowWithDoubleTapsArmed` in a row through one arbiter.
- A kind that is recognized only while a rule of its own kind is armed (diagonals, edge swipes, rotations,
  holds, 1-2 finger taps, 2-finger pinches) is replayed with the whole family of that kind armed
  (`TouchRecordingTests.ownFamily`), so every sibling must still tell it apart. A few files are not re-tagged
  as another device's size (`onlyOnItsOwnDevice`): their angle or turn depends on the trackpad's shape.
- `testEnoughFixturesOfEachKind`: at least 20 of each default gesture and of noise. A missing or empty
  folder fails the tests.

## What is here

All from one recording by the owner on a Magic Trackpad with real fingers (December 2026):

| Files | Sessions | Expected |
| --- | --- | --- |
| `tap4-upper-01…24` | 24 | 4-finger tap, zone `upper` |
| `tap4-lower-01…25` | 25 | 4-finger tap, zone `lower` |
| `tap5-01…25` | 25 | 5-finger tap |
| `swipe4-down-01…24` | 24 | 4-finger swipe down |
| `swipe3-up-01…02`, `swipe3-down-01…02` | 4 | 3-finger swipes, made while recording noise (macOS gestures) |
| `noise-pointer-*`, `noise-touch-*`, `noise-scroll-*`, `noise-rest-*` | 16 | `null`: pointer, a still finger or click, two-finger scrolling, fingers and palm resting for seconds |
| `noise-pointer-long-01…04` | 4 | `null`: one 5.7 s touch of one finger moving and resting, cut into four consecutive parts |

From the owner's first guided gesture check (#79, #82; Magic Trackpad 156 × 110 mm, real fingers, December 2026),
only touches where the asked gesture was clearly made, at most five of a step:

| Files | Sessions | Expected |
| --- | --- | --- |
| `swipe3-up-left-01…05`, `swipe3-up-right-01…05`, `swipe3-down-left-01…03`, `swipe3-down-right-01…04` | 17 | 3-finger diagonal swipes, aimed at the corner |
| `swipe4-down-right-01…05` | 5 | 4-finger swipe to the bottom right |
| `swipe3-up-03…07`, `swipe3-down-03…07`, `swipe3-left-01…02`, `swipe3-right-01…05` | 17 | 3-finger straight swipes (`swipe3-up-01…02`, `swipe3-down-01…02` are the older ones) |
| `rest-then-swipe3-01…05`, `rest-then-swipe4-01…05` | 10 | swipes up after the fingers rested a moment |
| `swipe2-from-left-01…02`, `-right-01…02`, `-top-01…04`, `-bottom-01…03` | 11 | two-finger swipes in from an edge (`trackpadEdgeSwipe`) |
| `rotate2-cw-01…05`, `rotate2-ccw-01…05` | 10 | 2-finger rotations; `-05` of each is the one that was read as a pinch before #82 |
| `rotate3-cw-01`, `rotate3-ccw-01…03`, `rotate5-cw-01…03`, `rotate5-ccw-01…02` | 9 | 3- and 5-finger rotations |
| `pinch2-turning-in-01…05`, `pinch2-turning-out-01…04` | 9 | 2-finger pinches made carelessly, turning as they go |
| `hold2-01…04`, `hold3-01…05`, `hold4-01…04`, `hold5-01…05` | 18 | holds |
| `tap1-01…04`, `tap2-01…05` | 9 | 1- and 2-finger taps, with their phases and button state |
| `rotate2-small-01…05`, `scroll-from-edge-01…05`, `scroll-to-edge-01…03`, `rest2-point-01…04` | 17 | `null`: small twists, 2-finger scrolls starting near or ending at an edge, a thumb resting while the index finger points |

`tap4-upper-01` is the first tap after the trackpad had been idle: its first frame is stale, the next one
comes 940.669 s later. (Found in #53: before it, "Record touches" stored the first frame at 0 and every
later frame at its absolute time, so the first session of every recording showed such a gap. The gap here
may come from that rather than from the device.) `GestureArbiter` starts such a session over at the second frame (its rule 5).

`known-misses/` is not replayed: `swipe4-down-fifth-finger-01` is a 4-finger swipe down in which a fifth
finger touched for 3 frames, so no 4-finger swipe is recognized. The recognizers were left as they are
for it; it is kept for whoever improves them. The same for the first gesture check's `rest2-point-05` (the
thumb resting, the index finger pointing: armed 2-finger pinches fire pinch out); it expects `null`.

Two steps of that check were not made as asked, so their touches are not here: `scroll-arc` (three fingers) and
`scroll2-late` (the two fingers moved in opposite directions and turned 26-79° while their centre moved 1-4 mm:
rotations, not scrolls). Both are still to be recorded.

## Adding recordings

Record with "Record touches" in the Dexterity menu (README: "How to record a gesture for a bug report"),
or in the Touch Visualizer window (#54), which names the file after the gesture (`edge-left-up`,
`scroll-near-edge`, `tap-at-edge`, …; `TouchRecordingLabel.suggestions`) and shows what each touch was
recognized as while you record. For noise near the edges (pointing, scrolling, resting, tapping, clicking),
turn Pause on first. Every fixture is also replayed through the visualizer's check
(`TouchDiagnosticsTests.testTheCheckAgreesWithEveryFixture`).
Then split the recording into sessions and write the ones you want here:

```bash
scripts/split-touches.py list RECORDING.dexterity-touches.jsonl     # one line per session
scripts/split-touches.py split RECORDING.dexterity-touches.jsonl Kit/Tests/DexterityCoreTests/Fixtures/touches \
    --sessions 0-23 --name tap4-upper --expected '{"trackpadTap":{"fingers":4,"zone":"upper"}}' \
    --note "Magic Trackpad, real fingers: 4-finger tap on the upper part"
```

Use `--expected null` for noise, `--first N` to continue numbering, `--window START END` to cut a few
seconds out of one long session. Check every session by eye with `list` before labelling it; a
recording holds finger positions and relative times only (ADR-0015).

The gesture check in the Touch Visualizer (#79, ADR-0045) asks for the gestures below one step at a time and
saves one recording per step in `recordings/checks/<run>/<step id>.dexterity-touches.jsonl`, the step id being
the start of the fixture names here; its `results.txt` says which touch of the step was recognized as what.
Split such a file as above, with the expected trigger for an `expect` step and `null` for an `expectNone` one.

## Recordings still needed (#55)

`tap1` and `tap2` exist now (the table above, tap to click off). The thresholds of double taps and the corner
and edge zones are still guesses (ADR-0039) until the rest exists. Record on the Magic Trackpad and on the built-in one, with "tap to click" on and with it off
(System Settings → Trackpad), and say which in the note:

| Name | Sessions | Expected |
| --- | --- | --- |
| `tap1-01…20` | 20 | one-finger tap, as you tap anything |
| `tap2-01…20` | 20 | two-finger tap |
| `doubletap1-01…10`, `doubletap2-01…10` | 10 each | double taps (`--pairs`) |
| `tap1-corner-01…10`, `tap1-edge-01…10` | 10 each | one-finger taps in a corner or on an edge, with the zone |
| `point-01…10` | 10 | `null`: short pointer moves, the kind made between clicks |
| `scroll2-01…10` | 10 | `null`: short two-finger scrolls, including flicks |
| `click1-01…10`, `click2-01…10` | 10 each | `null`: physical clicks with one finger and secondary clicks with two |
| `tapdrag1-01…05` | 5 | one-finger tap: tap, then press and drag (`--pairs`). With tap to click on, macOS makes this a drag; Dexterity today still fires the tap of the first touch: the recording shows whether that must change |
| `rest-thumb-tap-01…05` | 5 | `null`: a thumb resting on the trackpad while a finger taps |

## Recordings still needed (#56)

Clicks are matched to the fingers of the newest frame at the button-down (ADR-0040); the frame age (0.1 s),
the drag distance and the claim that a click's fingers show as pressing are guesses until these exist.
Record with a click rule or the touch visualizer on, so the frames carry the button state (`pressed`), on
the Magic Trackpad and the built-in one:

| Name | Sessions | Expected |
| --- | --- | --- |
| `click3-01…10`, `click4-01…10`, `click5-01…10` | 10 each | `null` for taps: a physical click with 3, 4, 5 fingers is no tap |
| `click1-corner-01…10` | 10 | `null`: one-finger clicks in each corner (note which) |
| `click2-01…10` | 10 | `null`: two-finger clicks (macOS's secondary click) |
| `clickdrag1-01…05`, `clickdrag3-01…05` | 5 each | `null`: press, drag, let go (selecting text, three-finger window drag) |
| `forceclick1-01…10`, `forceclick3-01…05` | 10, 5 | `null`: Force Clicks; the pressure stage is not in a recording, the note says it was one |
| `tap3-then-click-01…05` | 5 | `null`: a 3-finger tap that turns into a click before the lift |

## Recordings still needed (#58)

Diagonal swipes and swipes in from an edge: the sectors (straight within 18°, diagonal from 20°, nothing
between) were set from the first real diagonals on the Magic Trackpad (#82, ADR-0041); the edge strips and the
edge-swipe times are guesses until more exist, and the built-in trackpad has none. Record on the Magic Trackpad
and the built-in one, and say which in the note:

| Name | Sessions | Expected |
| --- | --- | --- |
| `swipe3-up-left-01…10`, `swipe3-up-right-01…10`, `swipe3-down-left-01…10`, `swipe3-down-right-01…10` | 10 each | 3-finger diagonal swipes, aimed at the corner |
| `swipe4-up-left-01…05`, `swipe4-down-right-01…05` | 5 each | 4-finger diagonal swipes |
| `swipe3-near-diagonal-01…10` | 10 | the straight swipe you meant: quick, careless straight swipes (note which direction), to see how far off straight they go |
| `swipe2-from-left-01…10`, `swipe2-from-right-01…10`, `swipe2-from-top-01…10`, `swipe2-from-bottom-01…10` | 10 each | two fingers landing on that edge and swiping in (turn Notification Center off first for the right edge, or note that it opened) |
| `scroll-from-edge-01…10` | 10 | `null`: ordinary two-finger scrolls that happen to start near an edge, slowly, as when reading |
| `scroll-to-edge-01…05` | 5 | `null`: two-finger scrolls that end at an edge and come back |

## Recordings still needed (#86)

Turns with 2-5 fingers (ADR-0044) share the rotations' measurement, so every rotation fixture already tests them
(`TurnTests`). What is missing, to judge the 120° full range and the end: turns that go on after they began, and
4-finger rotations. Record on the Magic Trackpad and the built-in one:

| Name | Sessions | Expected |
| --- | --- | --- |
| `turn2-knob-01…05`, `turn3-knob-01…05` | 5 each | 2- and 3-finger turns like a knob that go on for 3-5 s, clockwise and back, a full turn or more, then lift |
| `turn3-regrip-01…05` | 5 | a 3-finger turn, lift all fingers, land and turn again (two touches) |
| `rotate4-cw-01…05`, `rotate4-ccw-01…05` | 5 each | 4-finger rotations: none exist yet |
| `turn3-then-land-01…05` | 5 | a 3-finger turn, a fourth finger lands in the middle: it must end |
| `turn3-small-radius-01…05` | 5 | 3 fingers close together (under 10 mm from their centre) turning: the angle is mostly jitter |

## Recordings still needed (#84)

Slides with 3-5 fingers (ADR-0044) share the swipes' measurement, so every swipe fixture already tests them. No
real 5-finger swipe and no real slide that goes on after it began exist yet; the 60 mm range, the lift and the
landing of a finger are tested with built frames only. Record on the Magic Trackpad and the built-in one:

| Name | Sessions | Expected |
| --- | --- | --- |
| `slide3-up-01…05`, `slide3-down-01…05`, `slide3-left-01…05`, `slide3-right-01…05` | 5 each | 3-finger slides that go on for 3-5 s, back and forth, then lift (the swipe that begins it, and the end) |
| `slide4-vertical-01…05`, `slide4-horizontal-01…05` | 5 each | the same with 4 fingers |
| `swipe5-up-01…05`, `swipe5-down-01…05`, `swipe5-left-01…05`, `swipe5-right-01…05` | 5 each | 5-finger swipes and slides: none exist yet |
| `slide3-then-land-01…05` | 5 | a 3-finger slide, a fourth finger lands in the middle: it must end |
| `rotate3-arc-01…05`, `rotate4-ccw-01…05` | 5 each | `null` for a slide: with the rotation not armed, a 3-5 finger rotation moves its centre far enough to begin one (see `SlideTests`) |

## Recordings still needed (#59)

Rotations: the spread limit of 35 % was set from the first real rotations and turning pinches on the Magic
Trackpad (#82, ADR-0042); the 25° turn, the arc ÷ travel of 0.7 and the 5 mm radius are guesses the real
rotations did not contradict. Only `noise-scroll-03` (an arc scroll that turns 19°) tests the scroll side (the
first check's `scroll-arc` was made with three fingers and is not in the fixtures). Record on the Magic
Trackpad and the built-in one, with Trackpad → Rotate on and off, and say which in the note:

| Name | Sessions | Expected |
| --- | --- | --- |
| `rotate2-cw-01…10`, `rotate2-ccw-01…10` | 10 each | two-finger rotations (thumb and index finger), as far as feels natural |
| `rotate2-pivot-01…05` | 5 | `null`: one finger still, the other turning around it: both must move (ADR-0042, #82) |
| `rotate3-cw-01…05`, `rotate3-ccw-01…05`, `rotate5-cw-01…05`, `rotate5-ccw-01…05` | 5 each | rotations with three fingers and the whole hand |
| `rotate2-small-01…10` | 10 | `null`: small twists of about 10–15°, to see how near the threshold careless turns come |
| `pinch2-turning-01…10` | 10 | two-finger pinches in and out made carelessly, turning as they go (note which) |
| `scroll-arc-01…10` | 10 | `null`: two-finger scrolls along an arc, the wrist resting, up and down and sideways |
| `rest2-point-01…10` | 10 | `null`: the thumb resting near the bottom edge while the index finger points, sideways and in circles: must never be a rotation (ADR-0042, known risk) |

## Recordings still needed (#57)

Holds and taps beside resting fingers are judged on made-up frames only (`RestTests`); the 0.6 s, the 0.15 s
landing, the 3 mm, the palm size, the 0.3 s of rest, the 8 mm and the 45° are guesses until these exist
(ADR-0043). Two resting hands (`noise-rest-02`, `noise-rest-03`) already fire a 5-finger hold. Record with a
hold rule or the touch visualizer on, so the frames carry the phases and the button state, on the Magic
Trackpad and the built-in one, and say which in the note:

| Name | Sessions | Expected |
| --- | --- | --- |
| `hold2-01…10`, `hold3-01…10`, `hold4-01…10`, `hold5-01…10` | 10 each | holds: the fingers land together and rest about a second, then lift |
| `rest-hand3-01…05`, `rest-hand4-01…05` | 5 each | `null`: a hand put down to rest with three or four fingers touching, as when reading (how often does a resting hand make a hold of fewer than five?) |
| `rest-palm-01…05` | 5 | `null`: the palm and fingers resting, to see whether a palm reports a larger size |
| `rest-then-swipe3-01…10`, `rest-then-swipe4-01…10` | 10 each | the swipe: the fingers rest a moment (under half a second) before they swipe |
| `tiptap1-left-01…10`, `tiptap1-right-01…10` | 10 each | one finger (the index) rests, another taps beside it |
| `tiptap2-left-01…05`, `tiptap2-right-01…05`, `tiptap3-left-01…05`, `tiptap3-right-01…05` | 5 each | two or three fingers rest, another taps beside them |
| `tiptap-between-01…05` | 5 | `null`: two fingers rest, a third taps between them |
| `rest-thumb-tap-01…05` (see #55) | 5 | with tap to click on: does macOS click? (note it) |
| `scroll2-late-01…10` | 10 | `null`: two-finger scrolls where the second finger lands a moment after the first |

## Recordings still needed (#91)

Spreads with 2-5 fingers (ADR-0044) share the pinch's measurement, so every pinch fixture already tests them
(`SpreadTests`), but all nine are 2-finger pinches made carelessly, turning as they go. Three real 2-finger rotations
(`rotate2-ccw-05`, `rotate2-cw-01`, `rotate2-cw-05`) go on after the rotation fired and draw the fingers together by
35 % 30-50 frames later: a pinch armed alone fires there, a spread does not (it has seen the rotation first). Record on the Magic
Trackpad and the built-in one:

| Name | Sessions | Expected |
| --- | --- | --- |
| `pinch2-in-01…05`, `pinch2-out-01…05` | 5 each | clean 2-finger pinches in and out |
| `pinch3-in-01…05`, `pinch3-out-01…05`, `pinch4-in-01…05`, `pinch4-out-01…05` | 5 each | 3- and 4-finger pinches: none exist yet |
| `spread2-knob-01…05`, `spread3-knob-01…05` | 5 each | 2- and 3-finger spreads that go on for 3-5 s, apart and back, to twice the distance or more, then lift |
| `spread3-then-land-01…05` | 5 | a 3-finger spread, a fourth finger lands in the middle: it must end |
| `rotate2-long-01…05` | 5 | 2-finger rotations that go on a full turn or more, to see how often the fingers draw together by 35 % |

## Recordings still needed (#61)

Drawn shapes (ADR-0046) are tested with synthetic drawings and with every real touch above (none may become a
shape). Real drawings are still needed to tune the score numbers on real hands, on the Magic Trackpad and the
built-in one, recorded with a shape rule that begins with keys armed (so frames carry `keys`):

| Name | Sessions | Expected |
| --- | --- | --- |
| `shape-circle-01…05`, `shape-triangle-…`, `shape-square-…`, `shape-check-…`, `shape-caret-…`, `shape-zigzag-…`, `shape-l-…`, `shape-s-…` | 5 each | the shape, one finger, Control and Option held |
| `shape5-circle-01…05` (and the other shapes) | 5 each | the shape, drawn with five fingers together |
| `shape-point-keys-01…10` | 10 | `null`: careless pointing with Control and Option held |
