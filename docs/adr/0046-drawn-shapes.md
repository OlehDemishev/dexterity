# 0046. Drawn shapes run a rule

Status: Accepted, 2026-12-19 (#61; approved by Oleh)

## Context

#61 (part I of `docs/plan/step-2.md`): draw a shape on the trackpad to run a rule, with shapes of one's own and a
preview in the editor. ADR-0005 foresaw it as one more recognizer.

Drawing is movement, and every kind of movement on a trackpad already means something: one finger points, two scroll,
three to five swipe (macOS's gestures and ours). A shape is known only when it is finished, while a swipe fires on the
way. So the question is less how to compare shapes than how Dexterity knows that the finger is drawing. As for every
trigger: with no shape rule nothing changes, and with one, everything else fires the same and not later.

## Decision

### The trigger

`{"trackpadShape":{"shape":"circle","fingers":5}}` or
`{"trackpadShape":{"shape":"circle","fingers":1,"modifiers":["ctrl","opt"]}}`. Discrete: fires once, at the end of the
drawing. Never on a Magic Mouse.

**How a drawing begins is chosen per rule; both ways are offered:**

| Way | When Dexterity draws | Costs |
| --- | --- | --- |
| **Keys held, one finger** (default) | while exactly these modifier keys are held; any of Control, Option, Shift, Command, at least one | a hand on the keyboard; nothing is taken from any gesture |
| **3, 4 or 5 fingers** | whenever that many fingers move | a swipe, slide, rotation, turn, pinch or spread of that count decides first, so the shape works only where no such rule applies; macOS's own gestures with 3 and 4 fingers act too |

One finger without keys would be every movement of the pointer, two fingers every scroll: such a rule is not well formed
and never runs. Modifiers with 3-5 fingers are not offered.

With keys held the drawing begins at the first frame with exactly those keys and one finger down, so the finger may
already rest; it ends when the finger lifts or the keys are let go, whichever is first. The pointer moves along as
always: holding it would be the failure class of ADR-0036 for no gain. Nothing is clicked.

**Only modifier flags are read**, with `CGEventSource.flagsState`, on the input thread, per frame, and only while a shape
rule with keys is armed. No key is seen, stored or logged (ADR-0015).

### Comparing

Pure code in DexterityCore. The path is the finger's (or the centre of the fingers') in millimetres where the size is
known. It is resampled to 64 points at equal distances, moved to its centre and scaled **evenly** (a tall ellipse stays
one, an "L" does not become a square), then compared point by point with each armed shape ($1's method):

- turned by at most 20° either way (people draw crooked), never more: an arrow up and an arrow down are two shapes;
- **either direction of drawing** counts, unless the shape says "only as drawn"; for a closed shape the start may lie
  anywhere on it;
- the score is 1 for the same shape. The drawing is always compared with **every known shape**, armed or not; the best
  of them decides. It fires only if that best shape is armed, with a score of at least 0.80 **and** 0.05 above the next
  *armed* shape. If the best known shape is not armed, nothing fires (a sloppy square never runs a circle rule because no
  square rule exists) and the visualizer says what the drawing looked like; if two armed shapes are close, it says which.

A drawing is at least 40 mm long and 10 mm large and at most 4 s, counted from the finger's first real movement (not
from the keys going down or the landing: people hold the keys and think) to the frame that ends it; a button pressed at
any frame of the touch, or a frame that does not say, makes it no drawing (a drag is never a drawing); a path that is nearly a straight line is never a
shape (that is a swipe). Why $1's way and not $P's cloud of points: every drawing here is one stroke, and the order of
the points tells a "Z" from an "S" better. All numbers are first guesses, in `ShapeSettings`, until real drawings are
recorded.

The buffer for the path is reserved once (4 s at the device's rate, capped); a frame adds one point. The comparison runs
once, at the end, on the input thread: all known shapes are compared (8 now, room for 32 with own shapes), and a test holds it under 2 ms on a real Mac
(measured: 0.05 ms for the eight, 0.14 ms for 32, release build).

**In the arbiter** (rule 15): priority 40, after the tap: it is decided at the end, when everything else has had its
chance. An edge slide or any other gesture that decided the touch leaves no drawing.

### Shapes

- **Ready-made**, named in the file by a word: `circle`, `triangle`, `square`, `check`, `caret`, `zigzag`, `l`, `s`.
- **Own shapes**: `shapes.json` in the config folder (ADR-0004: `schemaVersion`, lenient, backed up, watched):
  `{"id":"<uuid>","name":"…","onlyAsDrawn":false,"samples":[[[x,y],…],…]}`, up to 3 samples of 64 points. A shape that
  cannot be read is kept and never used (as ADR-0030). A rule whose shape does not exist never runs; the editor says so.
- **Recording one**: "New Shape…" in the editor draws the trackpad; the user draws the shape up to three times, sees
  each drawing, names it, saves. Like trigger recording it arms only the recording; nothing fires meanwhile. A drawing
  too like an existing shape is named before saving. Only saved drawings are written, nothing else.
- Saving, renaming and deleting are commands (`modify` risk), UI and file only for now.

**Approvals** (ADR-0034) are about what a rule does. The trigger's atoms (shape id, fingers, modifiers) come after the
existing ones; a shape's points are not in the fingerprint, as a tap zone's size is not.

### Editor and visualizer

- A section "Shapes" in the trigger list; under it the shape with a drawn preview and a dot where it starts, and the way
  it begins (the table above). Warnings: a rule that takes the same fingers first; macOS's own gesture for 3 and 4
  fingers; a shape that does not exist; two armed shapes that look alike (score 0.80 or more to each other).
- The Touch Visualizer draws the path and says the shape and its score, or why not: too short, too small, a straight
  line, too slow, like none ("closest: Circle, 71 %"), or between two.
- Shapes are picked from the list, never recorded as a trigger.

## Considered and not chosen

- **A mouse button or a key held as the pen**: buttons are clicks (ADR-0040); a letter key would have to be swallowed.
- **Draw mode switched on by a shortcut**: a mode to forget about. Keys held end by themselves.
- **A swipe waits until a shape is excluded**: every swipe of those fingers would be late (ADR-0005).
- **A learned classifier**: needs data nobody has, and cannot say why.
- **Several strokes**: the first lift ends the drawing; waiting would delay every shape.

## Consequences

- No shape rule: no flags read, no path kept, nothing decided otherwise.
- One more config file. An older Dexterity reads the rule as unreadable and keeps it.
- Shapes with 3 and 4 fingers are of use only to people who switch macOS's gestures for them off.

## Implementation steps (one PR each)

1. Trigger, recognizer, ready-made shapes, both ways to begin, editor with preview, visualizer, translations. Replays:
   with every ready-made shape armed for 3-5 fingers, every real touch fires what it fired; no scroll, rest or tap is a
   shape.
2. Own shapes: `shapes.json`, recording, managing, the look-alike warning.

**For the owner to record**: each ready-made shape five times with one finger and keys held, and with five fingers;
careless pointing with the keys held.
