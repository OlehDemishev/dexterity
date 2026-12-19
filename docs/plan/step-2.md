# Step 2 — Trackpad, complete: issues

Milestone "Step 2 — Trackpad, complete", label `step-2`. "Needs" = blocked by. Every issue: the criteria below
+ the Definition of done in `CLAUDE.md` (tests, fixtures, six translations, docs). Every new trigger also gets:
an entry in the rule editor and in trigger recording, a line in `SystemGestureMap` if macOS uses the gesture,
and recordings of real fingers. A new trigger must not slow down or steal the ones that exist: all fixtures are
replayed with it armed.

Order: A and B first (everything else stands on them), then C–G one by one, H–K after that. A beta after each
two or three.

## A. #53 Devices: hot-plug and what a touch carries

- [ ] A Magic Trackpad that connects, sleeps or reconnects works without restarting Dexterity; none left behind.
- [ ] Each device has its own touch session: two trackpads used at once never mix their fingers.
- [ ] A frame knows its device (built-in trackpad, Magic Trackpad, Magic Mouse), its size, and each finger's
      contact size and phase. Recordings keep them; old recordings still load.

## A2. #65 Edge sliders: brightness left, volume right (needs A)

Requested by the owner. The first continuous gesture; its ADR lays the ground for H. Details in the issue.

## B. #54 Touch visualizer (needs A)

- [ ] A window that draws the fingers live, the zones, and the gesture Dexterity recognized or why it did not.
- [ ] Reads only while the window is open; nothing is stored (ADR-0015).
- [ ] "Record touches" can be started there, with the gesture's name, so fixtures are easy to make.

## C. #55 Taps: 1–5 fingers, double taps, corners and edges (needs A)

- [x] Taps with 1 and 2 fingers that do not fire while pointing, scrolling or clicking.
- [x] Double tap. A single tap waits for a second one only if a double-tap rule exists for that finger count.
- [x] Corner and edge zones, next to halves and quarters (#19).

Done in `feat/taps` (ADR-0039, Proposed). The thresholds are guesses until the owner's recordings of
1–2 finger taps, double taps, pointing, scrolling and clicks are in the fixtures (listed in the ADR).

## D. #56 Clicks and Force Click (needs A)

- [x] Physical clicks with 1–5 fingers, with the same zones as taps; a rule decides whether the normal click
      still happens.
- [x] Force Click where the trackpad has it.
- [x] Middle click with three fingers, by tap or click, as a ready-made rule that is off at first.

Done in `feat/clicks` (ADR-0040, Proposed). The thresholds and the Force Click path are unverified on a real
trackpad until the owner's recordings and hand checks (listed in the ADR and the fixtures README).

## E. #57 Hold and tip-tap (needs C)

- [x] N fingers resting for a set time.
- [x] Tip-tap: one or more fingers rest, another taps to the left or right of them.

Done in `feat/hold-tiptap` (ADR-0043, Proposed): holds with 2–5 fingers that land together and rest 0.6 s,
fired while they are down by a timer per device; taps to the left or right of 1–3 resting fingers. Two real
resting hands fire a 5-finger hold (the editor warns on every hold rule). The thresholds are guesses until the
owner's recordings of holds and taps beside resting fingers are in the fixtures (listed in the ADR and the
fixtures README).

## F. #58 Swipes: diagonals and from the edges (needs A)

- [x] Four diagonal directions. The four straight ones keep working as before when no diagonal rule exists.
- [x] Swipes that begin at an edge.

Done in `feat/swipes` (ADR-0041, Proposed): diagonals for 3–5 fingers, two-finger swipes in from each edge.
The sectors and the edge-swipe thresholds are guesses until the owner's recordings of diagonal and edge
swipes are in the fixtures (listed in the ADR and the fixtures README).

## G. #59 Rotate (needs A)

- [x] Rotation left and right with 2–5 fingers, told apart from pinches and swipes.

Done in `feat/rotate` (ADR-0042, Proposed): clockwise and counterclockwise with 2–5 fingers, fired once at a
turn of 25° while the turn moves the fingers further than the centre moves. The spread limit (35 %) was set
from the owner's first recordings of rotations and turning pinches (#82); the other thresholds are still
guesses until more recordings are in the fixtures (listed in the ADR and the fixtures README).

## H. #60 Continuous gestures (needs F, G)

- [x] A gesture that acts while it goes on: began, changed, ended (an ADR first: how rules describe it).
- [x] First uses: volume, display brightness, switching between windows.

Done (ADR-0044): slides, turns and spreads with volume, brightness and switching windows (#84, #86, #88, #91). Open: macOS's
own app switcher (#90), which is measured on the owner's Mac first. Hand checks of the whole section: #93.

## I. #61 Drawn shapes (needs B)

- [ ] Draw a shape to run a rule ($1/$P recognizer); the user records own shapes; a preview in the editor.

## J. #62 Fine settings (needs C)

- [ ] Palm rejection, haptic feedback when a gesture fires, sensitivity per gesture kind.
- [ ] Three-finger drag: Dexterity only opens the macOS setting. Switching it from Dexterity would write the
      user's system settings, which `CLAUDE.md` forbids; that needs an ADR and the owner.

## K. #63 Magic Mouse (needs A, C, F)

- [ ] Taps, swipes and clicks of the Magic Mouse as triggers of their own, separate from the trackpad's.
- [ ] Needs recordings from a real Magic Mouse. The owner does not have one listed; without it this waits.
