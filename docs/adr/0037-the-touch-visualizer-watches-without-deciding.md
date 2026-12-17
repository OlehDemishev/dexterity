# 0037. The touch visualizer watches without deciding

Status: Proposed, 2026-12-17

## Context

When a gesture does nothing, the user cannot tell why: no rule, the rule off or waiting for approval, an
excluded app, Pause, or a touch the recognizers refused (moved too far, too slow, outside the edge strip).
#54 adds a window that draws the fingers live and says what happened in plain words, and lets the user
record touches with a name for test fixtures (ADR-0007). Three things had no decision yet: where the
reasons come from, how live finger positions leave the input thread, and who may see them (ADR-0015).

## Decision

**Reasons come from the recognizers.** Every `GestureRecognizer` keeps a `GestureMiss` when it fails, with
the threshold it compared against (`tapTooLong(limit:)`, `swipeTooShort(moved:needed:)`,
`edgeOutsideStrip(distanceMM:stripMM:)`, …). Recognizing never reads it. The window prints these words; it
holds no copy of any threshold. Drawing values come from the core too (`TouchSurface`: device size,
`TapZone` split lines, `EdgeSlideSettings` strip width).

**A check beside the real session, never instead of it.** While the window is open, the trackpad module also
feeds every frame to `TouchDiagnostics`: its own `TouchSessions`, armed with every gesture a rule can use,
whose results go nowhere but into the verdict. The real sessions, the arbiter, firing, the pointer hold and
the level sliders are unchanged: the same frames give the same calls whether the window is open or not
(tested). What the engine did with a trigger comes from the engine's own decision (`Engine.fire` /
`beginContinuous` with `explain`), not from a second reading of the rules: ran, paused, app excluded, rule
only in other apps, no rule, waiting for approval, recorded as a trigger. A gesture only the check
recognized gets its reason (no rule, rule off, waiting) from the rules on main.

**Live positions go to the app's window only.** `Command.setTouchVisualizer(active:)` has risk `read` and is
allowed on the `ui` transport only, like approvals (`Command.isUIOnly`); every other transport is denied,
even confirmed. The engine hands the module a feed only while the window wants it, the Mac is awake (sleep,
screens off and a switched-away session take it back), the engine runs and the trackpad module runs. With
no feed the input thread reads one optional per frame and nothing else: no timer, no hook, no allocation.

**Newest only, at screen pace.** The input thread posts into a one-slot mailbox (`LatestValueMailbox`);
at most one delivery to main is pending, at most 60 a second. An update carries the latest decided verdict,
so coalescing never loses one.

**Nothing kept.** Updates live in the window's model; closing the window drops them. Nothing is written to
disk or to the log. Device names are never shown: a device is its kind and number (ADR-0035). A recording
started in the window is an ordinary touch recording (ADR-0007), named `<stamp>-<label>.dexterity-touches.jsonl`
with the label reduced to lower-case ASCII letters, digits and hyphens (`TouchRecordingLabel.slug`).

## Consequences

- A new recognizer must set `miss` when it fails, or the window shows no reason for it.
- The check runs the recognizers twice while the window is open; with it closed, the cost is one read.
- The verdict of a gesture only the check knows (no rule) can differ from the real one only if the arbiter
  would have picked something else; the fixtures are replayed through the check to keep them in step.
