# 0045. The gesture check arms only the visualizer

Status: Accepted, 2026-12-18 (#79; approved by Oleh)

## Context

Four gesture branches (clicks ADR-0040, swipes 0041, rotations 0042, holds and taps beside resting fingers
0043) wait for the owner to try every new gesture by hand, and every threshold in them is a guess until there
are recordings of real touches (ADR-0007, `Fixtures/touches/README.md`, "Recordings still needed"). Written
instructions in four PRs are hard to follow and leave no record of what was seen. #79 puts a guided check into
the Touch Visualizer window (ADR-0037): it asks for one gesture at a time, says itself whether it was
recognized, saves the touches under the fixture's name, and leaves one results file.

Open questions it raised: how a step can watch for gestures no rule has without changing what the real
session decides; how the user's own rules (one closes the app in front with a 4-finger tap) are kept from
running during a step without leaving Dexterity paused; and what is written, where, and what never is.

## Decision

**A plan of steps in the core.** `GestureCheckPlan.standard` (DexterityCore/GestureCheck) is a list of
`GestureCheckStep`s in groups (swipes, rotations, holds and taps beside resting fingers, small taps, clicks,
holds with your rules). A step's id is stable and is the name of its touch recording. Four kinds:

- `expect(trigger)`: each attempt passes if the check recognized that trigger (or a zone of it, by its match
  chain), fails otherwise;
- `expectNone(of:)`: each attempt passes if none of those gestures was recognized (scrolls near an edge, small
  twists, a scroll whose second finger lands late);
- `observe`: no pass or fail; what the check recognized is written down (a resting hand, double taps, clicks);
- `manual`: the user tries it with his real rules and answers Works / Does Not Work / Skip, with a note.

`GestureCheckJudge` turns one finished touch session's verdict into an attempt. **One attempt is one touch
session the check gave a verdict for**, judged once, after the fingers lifted (a verdict published while they
rest may still learn what the check recognized at the lift). A touch with fewer fingers than the step needs,
or one that clicked the trackpad in a step that is not about clicks, is a stray touch: counted, not an attempt.
The gesture is what the check itself recognized (`SessionVerdict.checked`), never what only the real session
did: that one has the user's rules without the step's rivals, so a rule of his for the expected gesture would
pass a touch the check let go. Clicks are the exception: the trackpad module alone judges them. A run starts
after the newest touch session the window has seen, so a gesture made before "Check Gestures…" is no attempt.
`GestureCheckRun` is the progress (value type, no timers): current step, attempts, Skip, Back (the step left
and the step before start over), Stop, the summary per group.

**A step arms the visualizer's check, never the real session.** `TouchDiagnostics.configure(realTriggers:
checkTriggers:settings:)` arms the step's triggers on top of the rules' in the check's own `TouchSessions`;
`checkedTriggers(for:)` is unchanged and is given the union, so the check decides as a real session with a
rule for each of the step's triggers would. The click fingers of the check still come from the real rules
only. Each `SessionVerdict` carries `checked`: what the check itself recognized, which the real verdict
(`handled`/`unarmed`) may not name. The new command `setGestureCheck(arm:holdRules:)` (UI transport only,
risk modify) reaches the module through `TouchSourceModule.setCheckTriggers`, which hands the set to the
diagnostics on the input thread the way `configure` does. It never touches the real sessions, the real
arming of 1-2 finger taps (and so the button reading of the real path), the clicks, the mouse tap or the
pressure tap. Tests replay the same frames with every step of the plan armed and not armed and get the same
fires; with no rules nothing fires.

**Rules are held back, not paused.** While a step has `holdRules`, `Engine` keeps a second flag beside the
user's Pause: rules run only if neither is set (`paused = userPaused || checkHoldsRules`, one `Atomic` the
input thread reads). Holding back ends a slide and drops a waiting tap as Pause does. The status, the menu and
the visualizer's notice show the user's Pause only, and the check never writes it; so whatever the user does
with Pause during a run is what stays after it. The visualizer feed and the recorder keep working while
rules are held back. Manual steps run with the rules. The hold ends with the run: at the last step, Stop,
`setGestureCheck(arm: [], holdRules: false)`, closing the visualizer (`setTouchVisualizer(false)`) and
`Engine.stop` (Quit, restart). The window saves first, then ends it; the engine ends it anyway.

**Small taps.** While the visualizer is open, frames already carry the button state (ADR-0037, 0039), so the
check can judge 1- and 2-finger taps without arming the real path: `tap1`, `tap2` are `expect`. The check
never waits for a second tap (it has no timer), so `doubletap1`, `doubletap2` are `observe`: their recordings
are what is wanted. Clicks of 3-5 fingers are decided by the mouse tap, not by a recognizer, and the check
never installs it: `click3`-`click5` are `observe`, with taps of that count armed in the check.

**What is saved, where.** Each automatic step records its touches with the existing recorder into the run's
folder: `startTouchRecording(label:checkRun:)` (the new parameter is optional and decoded leniently; with a
run it is the check's own command, UI only, and without one an ordinary recording as before) saves to
`recordings/checks/<run>/<step id>.dexterity-touches.jsonl` (`-2`, `-3` when a step is done again in the
same run; nothing for a step nobody touched in; the touches of a step left with Back are saved but belong
to no step in the results). `<run>` is the local start time, `2026-12-18-143205`; the
engine refuses any other name, so nothing is written outside the checks folder. `saveGestureCheck(run:
results:)` (UI only) writes `results.json` and `results.txt` there, atomically, after every step and at the
end, refusing more than 2 MiB. The engine fills in what the window cannot know: the devices by kind and size,
the gesture settings, and the macOS trackpad settings `SystemGestureMap` already reads (tap to click, three-
finger drag, dragging, the swipe and rotate settings, Force Click). "Report a Problem" looks at the
recordings folder itself only, never into `checks/`.

**What is never saved.** No device name, serial number or address (ADR-0035), no key press, nothing of other
apps, no rule. The results are English and not translated, like a problem report (rule 10); the user's notes
are the only free text and stay in the file, capped at 1000 characters each.

## Consequences

- The owner can try every gesture of the four branches in about 15 minutes (233 touches in 51 automatic
  steps, 7 manual ones) and the tuning gets one file per run plus a recording per step, named for the fixture.
- A new gesture should get steps in `GestureCheckPlan.standard`, its ids taken from the fixtures README.
- The engine has a second reason not to run rules; every way the check can end must clear it
  (`GestureCheckEngineTests`).
- The check's verdicts can still differ from what a real rule would see where the arbiter weighs rivals the
  step did not arm; the step's set names the rivals that matter (all eight swipe directions, rotations with
  pinches and swipes, holds with swipes).

## Alternatives

- **Pause for the automatic steps.** Rejected: the check would have to remember and restore the user's Pause,
  and a crash or a Pause the user chose during the run would be lost or overwritten.
- **Arm the steps in the real session too, and swallow the fires.** Rejected: it would change what the real
  session decides (a hold armed delays a swipe's decision), the very thing the check measures.
- **Double taps judged with a timer in the check.** Rejected for now: a second timer per device on the input
  thread for a window that only watches; the recordings serve the tuning as well.

## Open questions

- Should the summary offer to re-run only the failed steps?
- Should the plan adapt to the trackpad (no Force Click step without Force Touch, no five-finger steps on a
  Magic Mouse)?
