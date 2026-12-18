# 0041. Diagonal swipes, and two-finger swipes in from an edge

Status: Accepted, 2026-12-18 (#58; approved by Oleh)

## Context

Swipes with 3–5 fingers have had four directions since the start (ADR-0005): the larger of the normalized x
and y movement decides, so each direction owns a 90° sector. #58 adds the four diagonals and swipes that
begin at an edge of the trackpad. Both touch gestures that work today: the 28 real straight swipes in the
fixtures, every macOS gesture, scrolling, pointing, and the edge slides (ADR-0036), taps (ADR-0039) and clicks
(ADR-0040) that start on the same strips. The rule that frames everything below: what worked before #58
must keep working bit for bit when no new rule exists, and one touch never fires two rules.

## Decision

### Diagonals

`SwipeDirection` gets `upLeft`, `upRight`, `downLeft`, `downRight`, written as such in a rules file
(`{"trackpadSwipe":{"fingers":3,"direction":"upLeft"}}`). Old files read and write exactly as before; no
schema change (ADR-0004): only new values. An older Dexterity that meets one reads the rule as unreadable,
keeps it and never runs it (ADR-0030). `SwipeDirection.allCases` stays the four straight directions, as
`TapZone.allCases` leaves the landing zones out: everything that armed "every swipe" before (tests,
`SystemGestureMap`) arms the same; code that wants all eight says `everyDirection`.

**Four sectors or eight, per finger count.** The swipe recognizer of a finger count splits the circle into
eight only while a diagonal rule of that count is armed. Without one, its code path is the one before #58,
unchanged: same sectors, same threshold, no device size. A test replays a grid of angles (every 0.5°, and a
hair on both sides of each 45° line) on three device sizes against a copy of the old decision, with every
straight direction armed, one at a time, and with diagonals armed for another count.

**Sectors with a diagonal armed** (`SwipeSettings`):

- straight: at most **18°** off an axis (a 36° sector);
- diagonal: at least **20°** off every axis, so at most 25° off 45° (a 50° sector);
- **dead band** of 2° between each straight and each diagonal sector (eight bands, 16° in all): nothing
  fires there, and the touch visualizer says so (`swipeBetweenDirections`: how far off straight it went, and
  both limits).

Why these (first guess 20°/25°, set from the first real diagonals, #82): the owner's gesture check on a Magic
Trackpad (156 × 110 mm) recorded diagonals with 3 and 4 fingers towards the four corners and straight swipes, also after the fingers had rested. The corner of that trackpad lies at
35° from its axes, not at 45°, and that is where the hand aims: at the moment of the decision (the frame where
the fingers have moved `swipeMinDistance`) real diagonals were **21°-45°** off straight, the shallow ones to the
bottom right at 21° and 24.6°; real straight swipes, also after resting fingers, at most **15°** (the 28
earlier ones at most 11.9°). The first guess's dead band (20°-25°) swallowed two of five swipes to the bottom
right, so the diagonal sector now starts at 20°. The straight sector shrank to 18° to keep a dead band at all,
3° above the straightest real straight swipe's worst case. The dead band is what keeps a hair's difference from
turning one rule into another: on its border a swipe goes from "up" to nothing, never from "up" to "up-right".
Its price: a swipe there fires nothing, and 2° is little room, so a careless straight swipe 18°-20° off is
the one that does nothing. Every real fixture fires the same with diagonals armed (tested); the swipe at 21°
sits 1° above the band, as it does on the Magic Trackpad only: the same frames read as a built-in trackpad's
shape are 18.8° (the tests that re-tag recordings as each device size skip that one file).

The direction is decided once, on the frame where the fingers have moved `swipeMinDistance` (unchanged,
normalized), and then the swipe is recognized or failed for the rest of the touch: it never flips, and it
fires at most once (GestureArbiter rule 2). With a diagonal armed the angle is measured in **millimetres**
where the device reports its size, so a hand moving at 45° is at 45° on a wide Magic Trackpad too
(normalized, the same movement is about 54° there); without a size, normalized. The straight-only path keeps
its normalized angle, as before.

Diagonals are offered and recorded for 3–5 fingers, like the straight swipes; two fingers moving are a
scroll. Trigger recording arms them, so while recording a swipe about 19° off straight records nothing (the dead
band) and the user tries again.

### Swipes in from an edge

A new trigger, `trackpadEdgeSwipe(edge:)`, `{"trackpadEdgeSwipe":{"edge":"right"}}`, for the four edges
(`SwipeEdge`: left, right, top, bottom; not `TrackpadEdge`, whose top and bottom would make edge slides along
the top readable). **Always two fingers**; the trigger has no finger count. A count can come later as an
optional key (missing: two), without a migration.

- **Not one finger.** It could not fight an edge slide geometrically (a slide starts within 30° along the
  edge, an edge swipe within 30° straight in), but it would fight ordinary pointing: putting a finger down at
  the edge and moving it inwards is exactly what a hand does when the pointer needs more room. Every such
  move would run a rule. One-finger taps on the edge strips (ADR-0039) land there too. Left out.
- **Not three to five fingers.** Those are macOS's own swipes (Mission Control, spaces): from an edge they
  would fire both, and add nothing a straight swipe cannot do.
- **Two fingers** is what macOS itself uses from the right edge (Notification Center). It does not stop the
  scroll: two fingers moving scroll the app under the pointer whatever Dexterity does, and from the left or
  right edge they also go back or forward a page in apps like Safari. The editor warns where macOS has a
  setting for it (below); the scroll of a swipe in from the top or bottom edge has none, so only this ADR and
  the README say it.

**When it is one** (`EdgeSwipeRecognizer`; first guesses, `SwipeSettings`):

- Where the fingers **landed** decides, never where they pass: each finger's first position in the touch. At
  least one must lie in an armed edge's strip. A hand swiping in from the right has its fingers side by side
  across the strip, so only the outer one is required. Fingers that came to the edge from elsewhere landed
  elsewhere.
- The strip is the **tap zones' strip** (`TapZoneSettings`, ADR-0039): 12 mm where the device reports its
  size, 10% of the surface otherwise, all four edges. Edge slides have their own 12 mm strip (8% fallback),
  for the left and right edges only; the tap zones' is the one that already has all four.
- Both fingers land within **0.15 s** of the first (the real swipes and taps land within 0.06 s): a resting
  finger joined later by another is no fresh touch.
- Movement is measured exactly as a swipe's: the centroid from the frame with both fingers down, the same
  `swipeMinDistance`. It must get that far within **0.5 s** of landing (real swipes take 0.06–0.2 s; fingers
  that rest first and then move are scrolling), at most **30°** off straight inwards (in millimetres where
  known), with the fingers' spread changing less than a pinch's, and no third finger.
- In a corner both strips hold the fingers: the direction picks the edge.
- A click of the trackpad during the touch (the mouse tap's `noteClick`, ADR-0040) makes it none: that is a
  click and a drag.
- Never on a Magic Mouse (its surface is under the fingers all the time, #63), like edge slides.

**GestureArbiter rule 10.** Because both measure the same way, an edge swipe and a two-finger swipe are
decided on the same frame; the edge swipe's priority (15, between pinch 10 and swipe 20) makes a fresh touch
on an armed strip an edge swipe, never also a swipe. Fingers that land on the strip but are too slow or too
steep for an edge swipe are what they would have been without it. Against the others: a pinch fails once the
centre has moved a swipe's distance, and an edge swipe fails if the spread changed like a pinch's; a tap
needs still fingers; an edge slide is one finger. Each pairing is tested.

### Everywhere a trigger lives

- **Approvals** (ADR-0034): new atoms only — diagonals as their direction's name, `trackpadEdgeSwipe` plus the
  edge. The canonical encoding v1 of every existing rule is unchanged (tested).
- **Rule editor**: the trigger list holds the diagonals for 3–5 fingers and the four edge swipes, in the swipe
  section. Diagonal titles name the corner ("3-finger swipe to the top left"), so "3 swipe up" still finds
  the straight swipe only; "diagonal" finds the four.
- **Trigger recording** arms both, as said above.
- **macOS's gestures** (`SystemGestureMap`, read-only): Notification Center
  (`TrackpadTwoFingerFromRightEdgeSwipeGesture`, 3 on, default on) for the swipe in from the right edge;
  swipe between pages with two fingers (NSGlobalDomain `AppleEnableSwipeNavigateWithScrolls`, 1 on, default
  on) for the left and right edges. The values and defaults are general knowledge, not seen on a Mac. macOS
  has no diagonals and takes one as its vertical or horizontal swipe, so a diagonal warns for the gestures of
  both straight directions it is made of; the list of uses itself holds straight swipes only, as before.
- **Touch visualizer** (ADR-0037): new reasons in whole sentences (dead band, strip with the distance in mm,
  fingers landing apart, too slow, not inwards, clicked). Its check arms diagonals only for the finger counts
  that have a diagonal rule, so it splits the circle as the real session does and never calls a straight swipe
  "between" or diagonal where no diagonal rule exists; and edge swipes only as the rules have them: a two-finger scroll that lands on an edge no rule uses
  is no news. A two-finger touch that did nothing still counts as passing (scrolling).
- **Ready-made rules**: none.

## Consequences

- The sectors (18°/20°) are measured on one hand and one Magic Trackpad (#82); the built-in trackpad, with
  its other shape, may want other angles. The edge swipe values are still guesses: the 0.15 s landing spread,
  0.5 s, 30°, and the strip (borrowed from tap zones). In the first run, misses landed 13-36 mm from the edge,
  or the fingers rested first or landed apart, and no scroll that starts near an edge and must not count was
  recorded as one: nothing was changed. Recordings needed (`Fixtures/touches/README.md`): the same with the
  built-in trackpad, straight swipes made carelessly, and two-finger scrolls that begin on a strip.
- A rule for a diagonal makes straight swipes of its finger count that are 18–20° off straight fire nothing
  where before they fired; the visualizer says why. Only for that finger count, and only while the rule is on.
- A swipe in from an edge always scrolls too, and from the left or right edge it may also turn a page; from
  the right edge it also opens Notification Center while that is on.
