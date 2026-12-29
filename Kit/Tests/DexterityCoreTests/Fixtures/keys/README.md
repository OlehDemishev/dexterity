# Key timelines

Hand-written key timelines for the key engine (ADR-0048, #104), replayed by `KeyFixtureTests`. **Never recorded from
real typing** (ADR-0015): the key codes are made-up test codes (100 = a key tapped alone or held with another,
101 = a key pressed twice, 4 = any other key), the times are chosen to show one rule each.

One JSON object per line. The first line names the recognizers armed (`tap-or-hold`, `double-press`; they are made up
for the tests, in `KeyTestSupport.swift`; and `hyper`, `hyper-nothing`, `hyper-itself`, `super`: the real Hyper and Super recognizer on
the made-up keys 80 and 105). Each next line is an event and what the arbiter must answer:

    {"t": 1.00, "e": "down", "k": 100, "expect": "swallow"}

- `t`: seconds. `e`: `down`, `up`, `repeat` (a down that auto-repeats) or `timeUp` (the timer, no `k`).
- `expect` for a key: `pass`, `swallow`, or `replace 55d 4d` (key code, `d` down or `u` up, in the order they are posted).
- `expect` can also be `passAfter 59d 58d` (these go first, then the event itself goes on) with a `flags` field: the modifier flags
  it goes on with, as words (`ctrl opt shift cmd`). Used while Dexterity holds modifiers for the user (Hyper, Super, #105).
- `expect` for `timeUp`: `post 100d 4u`, or just `post` when nothing is posted.

A new timeline is a new `*.keys.jsonl` file here; the test finds it by itself and fails if there are none.

Tap-hold, keys together and a double press of a key (#106, ADR-0051) have names too: `tap-hold` (key 4 = Command when held, a
letter when tapped, decided when another key is pressed and let go), `tap-hold-press` (decided when another key is pressed),
`chord` (keys 6 and 7 together within 0.05 s) and `double-press-key` (key 8 twice within 0.3 s). 5 is "any other key" there.

Layers (#107): `layer` (made-up key 12 holds a layer, tap = Escape; 13 becomes the left arrow 123, 14 becomes Command + down arrow) and
`layer-itself` (the same, tap = the key itself). A mapped key is decided at once while the layer is on; a roll stays typing.

Leader sequences (#107): a header with `"sequences": true` arms the plain leader 17 with the sequences 17 then 21, and 17 then 22 then 23
(1 s for each key); 9 is a key of no sequence, 53 Escape. The mode swallows the leader and every key after it, their ups and repeats too
(also after it ended), and types nothing when it ends by a miss, Escape or the timeout.

A modifier pressed alone (#110, ADR-0055): a header with `"modifierTaps": ["right_command", …]` arms those keys (0.3 s). `e`:
`modifier` is a change of a modifier key `k` (54 right Command, 55 left), `on` whether it is down afterwards; `fired` names the key
whose rule the event runs (none if absent); `"mouse": true` says the mouse was used while the key was down.

Mouse keys (#114): `mouse` (made-up key 12 holds a layer; 13 is the left button, 14 moves the pointer up) and `mouse-toggle` (the
same, switched on by a tap of 12, off after 5 s without a key of it). `did` names what began (`+click`) and ended (`-up`) with the
event; none if absent.
