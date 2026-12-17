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

## What the tests check

- `testFixtureRecordings`: each file is replayed twice, once with only the expected trigger armed and
  once with every tap, swipe and pinch for 3 to 5 fingers armed (taps in every zone of the precision the
  expectation needs). Both must fire exactly the expected trigger; noise must fire nothing.
- `testFixturesOfOneKindInARow`: all files with the same `expected` go through one arbiter one after
  another, as live input does.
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

`tap4-upper-01` is the first tap after the trackpad had been idle: its first frame is stale, the next one
comes 940.669 s later. (Found in #53: before it, "Record touches" stored the first frame at 0 and every
later frame at its absolute time, so the first session of every recording showed such a gap. The gap here
may come from that rather than from the device.) `GestureArbiter` starts such a session over at the second frame (its rule 5).

`known-misses/` is not replayed: `swipe4-down-fifth-finger-01` is a 4-finger swipe down in which a fifth
finger touched for 3 frames, so no 4-finger swipe is recognized. The recognizers were left as they are
for it; it is kept for whoever improves them.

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
