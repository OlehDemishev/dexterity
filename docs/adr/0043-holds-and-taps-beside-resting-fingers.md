# 0043. Holds, and taps beside resting fingers

Status: Accepted, 2026-12-18 (#57; approved by Oleh)

## Context

#57 (part E of `docs/plan/step-2.md`) asks for two gestures of fingers that rest:

- **Hold**: N fingers resting for a set time.
- **Tip-tap** (BetterTouchTool's word): one or more fingers rest, another taps to the left or right of them.

Both are made of the one thing every other gesture is allowed to start with: fingers that are down and still.
A hand at rest, a thumb resting while a finger points or clicks, four fingers that land a moment before they
swipe, all look like the beginning of a hold. So the hard requirement is the same as for every trigger since
ADR-0005: with no such rule nothing changes, and with one, everything else fires the same and not later.

## Decision

### The triggers

- `Trigger.trackpadHold(fingers:)`, `{"trackpadHold":{"fingers":3}}`, for **2–5 fingers**.
- `Trigger.trackpadTipTap(resting:side:)`, `{"trackpadTipTap":{"resting":1,"side":"right"}}`, for **1–3 resting
  fingers**; `TipTapSide` is `left` or `right`. There is no "middle": a tap between resting fingers is
  neither, and the touch visualizer says so (`tipTapBetween`).

No schema change (ADR-0004): two new cases; an older Dexterity reads such a rule as unreadable, keeps it and
never runs it (ADR-0030). The arbiter arms holds only for 2–5 and taps beside only for 1–3 resting fingers,
whatever a hand-edited file says. Both are discrete: they fire once.

**Why no one-finger hold.** One finger resting is every moment of pointing, before every click, every
press-and-drag and every scroll that has not started yet. A one-finger hold would fire while the user reads with
a finger on the trackpad. It is left out, not guarded.

**Why at most three resting fingers.** With four resting fingers and a fifth tapping, the hand cannot keep
four fingers still; and a sixth contact beside five resting ones (the only shape like a tap beside resting
fingers in all 124 fixtures, `noise-rest-02`) is a hand settling. 1–3 is what the issue expected.

### A hold (`HoldRecognizer`, `Gestures/Rests.swift`, `HoldSettings`)

- **Landing.** All N fingers press within **0.15 s** of the touch's first frame (`maxLandingSpread`, the edge
  swipe's 0.15 s). Fingers that gather one by one, as a hand put down to rest does, are no hold
  (`holdLandedApart`). More than N fingers at any moment fail it (`tooManyFingers`).
- **Resting.** From the frame on which all N press, the same N fingers stay down and pressing (phase making or
  touching, or no phase in older recordings) and each stays within **3 mm** of where it was then (**2 %** of
  the trackpad where the device reports no size). A finger that lifts, lands or lets go ends it
  (`holdTooShort` with the time rested; the same whether one finger lifts a frame early or all lift at once); one
  that moves fails it (`restMoved`).
- **The time: 0.6 s**, one value in code (`HoldSettings.duration`). It fires on the first frame at least
  0.6 s after the rest began, with the same fingers still down and still, or when its timer runs out (below),
  whichever comes first. **A lift is never a hold**: the hold fires while the fingers are down.
- **Never** with a button down in the frame (`TouchFrame.pressed`) or a click seen by the mouse tap
  (`noteClick`, ADR-0040) (`holdClicked`); never with a contact larger than a finger (size over the small
  tap's 2.5) where the device reports sizes (`holdTooLarge`, a palm guard; a guess, the fixtures have no
  sizes); never after Pause or sleep interrupted the rest (`restInterrupted`).

**One time for all, not per rule.** A time per rule would be a new key in the rule format: lenient to decode
(a missing key is the default), no schema bump, but it needs a field in the rule editor, its validation,
its translation, a fingerprint atom, and the arbiter would have to arm a recognizer per (count, time) and
decide which of two holds of the same count fires first. Nobody asked for it. If it is wanted, it can be added later the lenient way without touching this ADR's
recognizer: the recognizer already reads its time from settings.

### The timer (GestureArbiter rule 12)

Frames may stop while fingers rest perfectly still, so a hold cannot wait for the next frame. It is done as
ADR-0039 does the double-tap wait:

- When the fingers of an armed hold have landed and rest, the arbiter emits
  `GestureEvent.holding(trigger, token:, after: 0.6)`. Nothing has fired.
- The trackpad module keeps **one timer (`InputTimer` since #181) per device** on the input thread (`holdTimers`, next to
  `waitTimers`). When it runs out it calls `TouchSessions.holdTimeUp(device:token:)`; the arbiter fires the
  hold only if that token's rest is still possible, the session is undecided, no continuous gesture runs and
  the arbiter does not wait for a lift. A token of a rest that ended, of a touch that lifted, or of recognizers
  built since, finds nothing.
- **Dropped, never fired**, every way the module can stop, exactly where waiting taps are dropped:
  `cancelWaits()` takes both maps (module stopped, rules changed, trigger recording on or off), devices that
  are gone take their timers (`cancelWaits(except:)`), and `dropWaitingTaps()` (Pause, sleep, screens asleep,
  another user in front) also calls `TouchSessions.interruptRests()`, which fails every hold and every tap beside
  resting fingers of the touch under way. Their recognizers then stay failed until the lift, so a frame that
  comes after the pause cannot fire them either. `TouchSourceModule.dropWaitingTaps` keeps its name: it is the
  one call the engine makes on those occasions.
- The engine refuses a hold while the Mac, the screens or the session sleep (`Engine.fire`), for a timer that
  runs out between the flag and the drop. Other triggers are unchanged (a tap during sleep needs a finger).
- Replays (`TouchRecording.replay`, fixtures) have no timer: their frames come every few milliseconds while
  fingers rest, and the recognizer fires on the first frame late enough.
- **Rule 5 (stale first frame)**: when the arbiter starts a touch over at its second frame, the hold begins
  again there and asks for a new timer; the old token finds nothing. Minutes on the clock are never a rest.
  Rule 6 (time backwards) decides the session: no hold.

### A tap beside resting fingers (`TipTapRecognizer`, `TipTapSettings`)

- **Resting**: while at most R fingers are down, they rest: the same fingers, each within 3 mm (2 %) of where it
  rests. A finger that lands, lifts or moves starts the rest over, so a finger that pointed and stopped rests
  from when it stopped.
- **The tap**: exactly one more finger lands while exactly R fingers rest and have rested **0.3 s**
  (`minRest`, more than a tap may last, so a tap of all the fingers is never one); fingers landing together
  (a two-finger tap, a scroll) fail it (`tipTapNotRested`). The tapping finger is a tap as ADR-0039 defines one:
  it lifts within 0.25 s, moves at most 2 mm, presses on the surface, is no palm, no button goes down; and,
  like a one-finger tap, it needs the phases and the button state: a recording without them never shows one
  (`tipTapContactUnknown`). The resting fingers stay down and still until it lifts (`tipTapRestLifted`,
  `restMoved`).
- **The side**, from where the tapping finger landed, against **all** resting fingers: left of the leftmost
  or right of the rightmost, in the trackpad's x. Between them is neither. Above or below: it must be at least
  **8 mm** (5 % of the width) to the side of that finger (`tipTapTooClose`) and at most **45°** above or below
  level with it (`tipTapNotBeside`). A rule for the other side only gives `otherDirection`.
- It fires when the tapping finger lifts, while the resting fingers are down, and decides the touch: **once per
  touch**; a second tap beside the same resting fingers fires nothing (a known limit: lift and rest again).
- The tapping finger alone is not a one-finger tap, and the whole touch is no two-finger tap: a touch is one
  session (rule 2), and a tap needs all its fingers to land and lift within 0.25 s.

### Against every other gesture

Priorities: hold 26, tap beside 27, between the swipe (20) and the tap (30). Neither is recognized on the frame
a swipe, pinch, rotation, edge slide or edge swipe is, because those need moving fingers and these still ones.

- **Taps** decide at the lift, long before 0.6 s: a hold never delays one, and a tap that waits for a second one
  waits as before. A waiting tap and a hold in the next touch: the waiting tap fires first (rule 9), then the
  hold (`testAWaitingTapFiresBeforeAHoldOfTheNextTouch`).
- **Swipes, pinches, rotations**: a hand that starts moving before 0.6 s fails the hold (`restMoved`) and the
  swipe fires on the same frame as without it. A hand that rests 0.6 s and then swipes is a hold; that is what
  a hold is (`testRestingBeforeASwipe`).
- **Clicks**: a click fails both (`noteClick`, the button state in the frame).
- **Edge slides** have one finger: no hold has one. **Edge swipes** are two fingers that move at once.
- **Hold and tap beside, the same resting fingers**: the tapping finger landing ends the hold (a finger landed),
  so a tap beside R resting fingers with a hold of R armed must land between 0.3 s and 0.6 s of rest; after
  0.6 s the hold has fired and decided the touch. A hold of R + 1 fails because the fingers did not land
  together. **Never both**: whichever is first decides, and sometimes neither (a tap at 0.2 s).
- **Magic Mouse**: neither is ever armed (its surface is under the fingers all the time, #63).

### Measured on the fixtures

124 recordings of the Magic Trackpad (160 × 115 mm), without phases, sizes or button state:

| | Landing spread (all fingers down) | Longest still rest after landing |
| --- | --- | --- |
| 3-finger swipes | ≤ 0.060 s | ≤ 0.075 s before they move |
| 4-finger swipes | ≤ 0.030 s | ≤ 0.075 s |
| 4-finger taps | ≤ 0.030 s | ≤ 0.18 s |
| 5-finger taps | ≤ 0.015 s | 0.15 s |
| 2-finger scrolls | (landed together) | ≤ 0.09 s |

Measured by the recognizer itself over every fixture but the resting hands (`testHowLongTheRealFixturesRest`), the
longest still rest is 0.195 s. So 0.6 s keeps three times the longest deliberate rest; 0.15 s keeps more than twice the widest deliberate
landing. Taps beside resting fingers: in every fixture a finger that landed next to 1–3 resting fingers landed
within 0.03 s of their rest start, far under 0.3 s: none is a candidate.

**The finding: resting hands.** Of the three recordings of a hand resting on the trackpad:

- `noise-rest-03`: 5 contacts land within **0.030 s** and stay within 3 mm for **4.0 s** (3.0 s at 2 mm).
- `noise-rest-02`: 5 contacts land within **0.015 s** and stay within 3 mm for **2.1 s** (1.1 s at 2 mm).
- `noise-rest-01`: 6 contacts over 0.12 s: too many fingers, no hold.

With a 5-finger hold rule, `noise-rest-02` and `noise-rest-03` **fire it**. No threshold separates them: they
land as fast as a deliberate 5-finger tap and rest still longer than any hold would need. A hand put on the
trackpad with five contacts *is* a 5-finger hold. None fires a hold of 2–4 fingers. Decision: keep 5-finger
holds (the issue expects 2–5), say it in the rule editor, and guard against palms where sizes are reported:

- The rule editor warns on **every** enabled hold rule (`RuleWarning.holdRunsOnRestingHand`): "This rule runs
  whenever that many fingers land together and stay still for 0.6 s, also when you only rest your hand on the
  trackpad." It is not limited to five: a resting hand with exactly N fingers fires a hold of N, and only
  recordings will tell how often a hand rests on three or four.
- `testFixturesFireTheSameWithEveryHoldAndTapBesideRestingFingersArmed` asserts the finding by name: with the
  new triggers armed, those two fire `trackpadHold(5)` and nothing else; every other fixture fires exactly what
  it fires today, also as each device size and as if live.
- The palm guard (contact size over 2.5) is a guess; whether a resting palm reports a larger size is not
  measured.

### Everywhere a trigger lives

- **Rule editor**: holds in a new group "Hold" (after Rotate), taps beside resting fingers in the "Tap" group;
  search words (`rest still wait long keep`; `tiptap tip resting beside` and the side); symbols `hand.raised`,
  `hand.point.left` / `hand.point.right`. Titles are whole sentences per count ("Tap to the left of 2 resting
  fingers"), with plural variations, never "tip-tap" (BetterTouchTool's jargon): each language describes it.
- **Trigger recording** takes taps beside resting fingers (resting first, then tapping beside them, is
  deliberate and arming them changes no other decision) but **never holds**: armed during recording, the
  hand that rests while the user gets ready would record one before the gesture starts. Holds are picked from
  the list, like clicks.
- **Approvals**: new atoms only, `trackpadHold` + count, `trackpadTipTap` + count + side. The pinned canonical
  encoding v1 of every older trigger is unchanged (ADR-0034).
- **macOS's gestures** (`SystemGestureMap`): macOS has no gesture of resting fingers, so holds meet nothing
  (three-finger drag starts when three fingers *move*: general knowledge, not checked). With tap to click on,
  the tapping finger of a tap beside resting fingers is also a tap to macOS, which clicks: every such trigger
  meets "Tap to click" and the editor warns (a guess: ADR-0040 assumes macOS clicks for a tap while a thumb
  rests; not measured).
- **Touch Visualizer**: every miss in plain words with its number (time rested, millimetres, degrees). The
  check arms **exactly the holds and taps beside resting fingers the real rules have**, the side of a tap
  included: an armed hold wins a touch whose fingers rest before they swipe, so arming every count would explain
  a resting hand as a hold no rule uses while the real session saw a swipe, and a tap on a side without a rule
  is let go by the real session, which may then see something else in the same touch. Without such rules the check explains taps and resting
  hands exactly as before (`testWithoutSuchRulesTheCheckExplainsTapsAndRestingHandsAsBefore`). A hold fired by
  the real session's timer gets its verdict between frames (`TouchDiagnostics.holdFired`), with the resting
  fingers still drawn; Pause and sleep interrupt the check's rests as the real ones (`restInterrupted`).
- **Buttons**: the trackpad module reads the button state into frames while a hold or a tap beside resting
  fingers is armed, as for 1–2 finger taps (ADR-0039); never otherwise.

## Consequences

- With no hold and no tap-beside rule, nothing changes: no recognizer, no timer, no button reads, the same
  check in the visualizer. Every fixture replays the same with them armed on top of everything, except the two
  resting hands above, which fire a 5-finger hold.
- A 5-finger hold rule runs when the user rests a hand on the trackpad. The editor says so on every hold rule.
- One more timer per device on the input thread while fingers rest for an armed hold; it dies with every stop,
  reload, pause, sleep and device change (`HoldModuleTests.testEveryWayARestEndsDropsIt`). A new way the module
  can stop must drop it (`dropWaitingTaps` / `cancelWaits`) and get a test there.
- Guesses until recordings exist: 0.6 s, 0.15 s, 3 mm, the palm size; 0.3 s of rest, 8 mm, 45°; that macOS's
  tap to click clicks for a tap beside a resting finger. Recordings needed are listed in
  `Kit/Tests/DexterityCoreTests/Fixtures/touches/README.md` ("Recordings still needed (#57)").
- A second tap beside the same resting fingers fires nothing until they lift.
