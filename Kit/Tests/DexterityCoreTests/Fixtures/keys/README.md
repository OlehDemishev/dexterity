# Key timelines

Hand-written key timelines for the key engine (ADR-0048, #104), replayed by `KeyFixtureTests`. **Never recorded from
real typing** (ADR-0015): the key codes are made-up test codes (100 = a key tapped alone or held with another,
101 = a key pressed twice, 4 = any other key), the times are chosen to show one rule each.

One JSON object per line. The first line names the recognizers armed (`tap-or-hold`, `double-press`; they are made up
for the tests, in `KeyTestSupport.swift`). Each next line is an event and what the arbiter must answer:

    {"t": 1.00, "e": "down", "k": 100, "expect": "swallow"}

- `t`: seconds. `e`: `down`, `up`, `repeat` (a down that auto-repeats) or `timeUp` (the timer, no `k`).
- `expect` for a key: `pass`, `swallow`, or `replace 55d 4d` (key code, `d` down or `u` up, in the order they are posted).
- `expect` for `timeUp`: `post 100d 4u`, or just `post` when nothing is posted.

A new timeline is a new `*.keys.jsonl` file here; the test finds it by itself and fails if there are none.
