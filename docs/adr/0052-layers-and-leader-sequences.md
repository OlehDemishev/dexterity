# 0052. Layers, and leader sequences

Status: Accepted, 2026-12-22 (#107; approved by Oleh). Part 1 (layers) is implemented in PR #126. Part 2 (leader sequences) is
to be built in its own PR after that one merges; nothing of it is in the code yet.

## Context

#107 asks for two things on the key engine (ADR-0048, 0050, 0051): layers (while a key is held, H J K L are the arrows, the number
row is the F-keys), and leader sequences (a leader, then letters, runs a rule; a timeout and a visible hint of what can follow).

## Decision, part 1: layers (implemented)

1. **A layer is a property of a key, like Hyper and tap-hold** (ADR-0050 point 1, ADR-0051 point 1): the keyboard module's option
   `layers` (lenient JSON, none = no layer, no schema change): up to 8 layers, each with the key that holds it on, what that key does
   when tapped (nothing, itself, Escape) and its remaps (key → key, with optional modifiers); one hold time (0.2 s) and one choice
   of when a held key is taken for the layer (as tap-hold). Settings → Keyboard. A save starts the module again (every end, ADR-0048
   point 6). This amends ADR-0048 point 2 in the same narrow way as ADR-0050 and ADR-0051: a setting arms the engine, not only a rule.
2. **The layer key is a recognizer** (`LayerRecognizer`) decided like tap-hold's safe default, because a layer key is often a typed
   key (Space): it waits (swallowed) for another key to be pressed and let go while it is held, or for the hold time, or for a user's
   modifier going down; then the layer is on. Tapped alone: its tap action. Rolls stay typing. A key typed with Command, Control or
   Option is a shortcut and never waits.
3. **A mapped key is decided by the arbiter, not by a recognizer.** A match can carry a layer (`KeyMatch.layer`); the arbiter keeps
   it with the other holds. While the layer key is down, a key down that the layer maps is replaced, at once, in its place in the
   queue (no waiting: its own time is zero), by the mapped key; its repeats are repeats of the mapped key (an arrow keeps going), its
   up is the mapped key's up. **The fate of a key code is kept until its up** (ADR-0048 point 4), so the up follows even if the layer
   key was let go first, and a key that was pressed before the layer turned on keeps its own fate. **A new press closes the old one first**: a code that still has a fate when it is pressed again (another keyboard, or an up that never came) lets the old press go with what its up would have posted, and is decided fresh; nothing is counted, so a lost up heals at the next press, and the other keyboard's later up goes on as typed (harmless). This is the rule for every fate except that of a key that holds modifiers (Hyper, Super, tap-hold: ADR-0050 point 7 keeps its count, see #127). The layer key itself follows it too: a lost up must not leave a layer on. Keys the layer does not map go on
   as typed. A mapped key's modifiers go down just before it and up just after it **in the same post**, and every one of its events
   carries them: no modifier is ever held for a layer, so there is nothing more for an end to let go of except the mapped key. The up and the repeats are the key alone (one Command tap per press for other apps); the source key's own Fn and keypad flags are not passed on. Every mapped press posts its target's down and every mapped up its up, whatever else holds that target (it may come up early, never stay down: every posted down, repeats included, is a key Dexterity holds).
4. **Every end releases the mapped keys** (ADR-0048 point 6): a mapped key that is down is a key Dexterity holds (`held`), so every
   end posts one up for it, from the input thread. After an end no fate is kept: an up that comes later goes on as typed.
5. **Precedence is deliberate**: in the armed list, layer keys come after Hyper, Super, keys together, double presses and tap-hold
   keys (ADR-0051 point 6). A layer's mapped keys are turned before any recognizer sees them. The settings refuse (with a problem,
   never silently) a layer key that is a modifier or Fn, that one of the user's key remaps changes, that Hyper, Super or a tap-hold
   key uses, or that another layer already uses; and a remap whose key is any of those or is unknown. A double press or chord rule
   on a key that a held layer maps does not run while the layer is held (the layer wins).
6. **Caps Lock** is F18 through the same hidutil entry as Hyper (ADR-0050 point 2), cleared with the others on every way off.
7. **Privacy (ADR-0015)**: no logging in these files; a test scans them. Fixtures and model tests are hand-written and random.

## Decision, part 2: leader sequences (accepted, to be built in its own PR)

### Why it cannot be built now

ADR-0048 point 3 caps a key's wait at 1 s, **counted from the key's down** (`KeyArbiter.maxWaitCap`), and says "a sequence 1 s". A
leader sequence holds back the leader and every key after it while a sequence can still match. With the leader at time 0 the whole
sequence (leader, W, L) must be typed within 1 s, and the hint of what can follow, which a person reads before choosing, appears
and is read inside that second. Nobody can use that. The per-key timeout of "1 s from the previous key" does not help either:
the arbiter's cap is on the first held key. Raising the cap changes a point of an accepted ADR for every recognizer, and
re-posting a key later than 1 s hits the wrong app (ADR-0051 point 2): that is why it is a decision for the owner.

### Design

1. **A sequence is a mode, not a wait.** The leader is a match that is taken at once (a key combination: the key and its modifiers,
   Hyper being ⌃⌥⇧⌘ — held with a key; a plain key may be the leader too). Taking it swallows the leader and **starts the mode**
   (`KeyMatch.mode`): while the mode is on, the keys that follow are not typed, they are matched against the sequences of the rules.
   A complete match runs the rule through the trigger session (ADR-0051 point 2; the same snapshot rules). An end of the mode with no
   match **types nothing**: it is a deliberate mode (like a menu), shown by the hint, left with Escape or a timeout; it does not
   hide typed keys. The leader key is typed by the user only to enter the mode: the editor says so, and Hyper+key combinations
   that a rule already uses are not taken for a leader.
2. **Timeouts belong to the mode**: each key must come within the timeout (default 2 s, 0.5 to 5 s, a setting) of the previous one;
   the timer is the engine's one timer (ADR-0048 point 3), and an end of the mode is every end of ADR-0048 point 6. The 1 s cap of
   a waiting key is unchanged: no key waits more than that, because the mode does not hold keys back, it consumes them.
3. **The hint** is a small non-activating panel (like the window switcher's, App side, draws only), driven by the engine's
   newest-only published state: the rule names and their next keys, only while the mode is on, closed on a match, a timeout and
   every end. Rule names only: a key that matches nothing is never shown (ADR-0015), and it is not typed either (it leaves the
   mode, with a short notice).
4. **The trigger** is `Trigger.keySequence(leader:keys:)`, canonical keys, lenient, fingerprinted for approval, picked from lists
   in the rule editor, never recorded (as ADR-0051 point 7).
5. **What the owner decides**: whether a sequence may consume keys it does not match (point 1: the keys after a leader are never
   typed while the mode lasts), the timeout limits, and that a rule named in the hint is shown there (rule names are already visible
   in the app's own windows).

## Consequences

- Layers add `KeyMatch.layer`, a `Fate.mapped` and a `Hold` with a layer in `KeyArbiter`; `KeyEvent.makeCGEvent` adds the flags a
  real keyboard gives a key (Fn on the arrows) and the autorepeat flag of a repeat.
- Tests: `LayerTests`, `LayerEngineTests` (every end), fixtures `layer-*`, and `KeyModelTests` arms layers with Hyper, Super,
  tap-hold, chords, double presses, two keyboards, blind gaps and canFire flipping.
- Leader sequences follow in their own PR. Nothing of them is in the code of PR #126.
