# 0052. Layers, and leader sequences

Status: Accepted, 2026-12-22 (#107; approved by Oleh). Part 1 (layers) is implemented in PR #126. Part 2 (leader sequences) is implemented
in #107's second PR (the choices are under "Implemented" below).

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

## Decision, part 2: leader sequences (implemented)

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

### Implemented (#107, part 2)

What the code does, where the design left a choice:

- **The mode lives in `KeyArbiter`** (`SequenceMode`, pure, no engine): `Trigger.keySequence(leader:keys:)` (1 to 4 keys, canonical
  names, lenient decoding, fingerprinted with the leader's key and modifiers), armed by `SequenceSet` (built by the keyboard module
  from the rules; fixed order, no limit on how many). Starting it swallows the leader. While it is on every key down is swallowed
  and matched, **its up too, also after the mode ended** (fate `.swallowed`, like any key the arbiter took); repeats are swallowed and
  neither count nor extend the time; modifier changes go on and never end it; keys that were down before keep their fate. Letters
  ignore the leader's modifiers (Hyper held through the sequence) and Shift; a newly held ⌃, ⌥ or ⌘ makes the key a shortcut, which
  matches nothing. Escape (reserved: not pickable, not a plain leader) leaves silently; any other key that matches nothing leaves and
  adds one to `sequenceMisses` (only a counter: the hint shows a neutral "No sequence for that key", never the key). A complete match
  runs the rule through the event's own trigger session. A shorter sequence wins at once, so a longer one it begins can never run
  (the editor warns on both rules).
- **Time**: each key must come within `keyPresses.sequenceTimeout` of the one before (default 2 s, 0.5 to 5 s; a field of the
  tap-hold settings, so no new command). The engine's one timer ends it (`deadline`), and the arbiter checks it again at the top of
  every event and at every key of the queue if the timer was late. `maxWaitCap` is unchanged.
- **What ends it** (all through `KeyEngine.endAll` or the arbiter's own check, one engine test each in `SequenceEngineTests`):
  module stop, Pause, sleep, display sleep, session switch, Secure Input, the tap being disabled, keys that may not wait (Dexterity or
  an unknown app in front, the app switcher holding Command), a settings change, a reload that changes what is armed (a rules reload that arms the same things ends nothing), Quit. A change of front app or of
  `canFire` so that no sequence can still match ends it too, and that key goes on as typed. Nothing is ever typed by an end.
- **With the rest of the key engine**: sequences are matched on the **physical key** (before a layer maps it and before a recognizer
  looks at it; layers, tap-hold, Hyper and Super do not see a key the mode took). A plain leader that is the key of Hyper, Super, a
  tap-hold key or a layer is not armed (Settings → Keyboard and the editor say so); the Hyper key pressed inside the mode matches
  nothing and ends it. Hyper made from Caps Lock works: the leader's modifiers are the flags Hyper holds while its key is down plus
  the event's own. A leader that is the deciding key of an earlier chord or tap-hold is taken by that recognizer first. Double presses
  and their modifier watchers see the leader as a typed key only if no mode starts. `swallowsKey` keeps its priority; the window
  switcher's Escape goes to the mode first (the mode swallows it). With no enabled sequence rule at all the tap stays
  on its key-down-only path; with one, for whatever app, the engine is armed, but where the rule cannot run no key is taken or waits.
- **What a leader meets first** (round 2 of the review of #128): (1) a combination that an enabled, approved shortcut rule which can run
  in the front app already uses (exactly the same key and modifiers) is **not** taken for a leader, as point 1 says: the shortcut runs
  and no sequence starts. The arbiter asks the session's one `canFire` snapshot for that shortcut, so a shortcut for another app, a
  rule that is off, one that waits for approval, or a paused Dexterity does not stop the leader; no lookup outside the session.
  The editor warns on both rules and says which works (the shortcut). (2) While a layer is held and maps the leader's physical key,
  the layer wins and no sequence starts (as for chords and double presses, part 1 point 5); inside a mode that is already on, keys
  are matched by the physical key whatever a layer maps. (3) A plain leader wins over a double press of the same key (the leader
  is looked at before recognizers); the editor warns on both. (4) A leader that waited behind another key and is decided late starts
  its time when it is decided, not when it was pressed: typing it late would type a key the user meant as a leader, and a mode
  already over would swallow it for nothing.
- **After an end, the repeats of a taken key stay swallowed** (a refinement of "an end types nothing", #130 review): an end forgets
  every fate, so a key the mode, a chord, a layer, a swallow or a replacement had taken, and that the user still holds, would start
  its auto-repeats typing. The arbiter keeps the codes of such keys (`repeatGuard`) and swallows ONLY their repeats until that key's
  up or its next real press (non-repeat press). Ups are not kept: an up goes on as typed after an end, as always (a swallowed real up
  could be a stuck key). It cannot go stale: a lost up is cleared by the next real press of the key, and a repeat only exists while the
  key is physically down. The keyboard module hands the codes to the next engine when a settings change restarts it. The guard ends when nothing is armed any more (`configure` with an empty set clears it): the key tap is then back on its
  key-down-only path and no longer sees repeats or ups, so the guard could never end by them. Tests: arbiter
  (mode, chord, layer), engine (Pause, Secure Input, a changed armed set), `KeyModelTests`.
- **Still held from the leader** (#130 review): the leader's modifiers count as "still held" for a key of the sequence only while the
  user has not let them go: a modifier seen up (in its change or in the flags of a later key) is new when it is pressed again, and
  then ⌘, ⌃ or ⌥ make the key a shortcut that matches nothing (Hyper + W, let go of everything, then ⌘Q is no match and types nothing).
  What Hyper or Super hold for the user counts until their key lets go of it.
- **Default leader**: the editor starts from Hyper + Space, not Hyper + W: macOS may take some ⌃⌥⇧⌘ letter combinations for its own
  diagnostics (W suspected, not verified); W stays a normal choice. Hand check: does Hyper + W reach Dexterity?
- **Reading**: a leader without `modifiers` and a sequence without `keys` are read (none), by `Rule` only, after the exact form failed.
  A `KeyCombo` elsewhere (a shortcut without `modifiers`) stays unreadable as before: reading it would run rules that did not run.
- **A key taken from typing** (the mode's leader and keys, a layer's mapped key, a consumed press) first lets go of a typed press of
  that key whose up never came (`closeTypedPress`, one helper); a modifier change inside the mode never overwrites an open fate.
- **Key names**: F13 to F20 are read by name (`f13`), but `KeyCodes.name(for:)` still says `keycode:105` etc., so everything saved,
  compared and fingerprinted by code is as before they had names. A shortcut whose file says `f13` keeps the fingerprint main gave
  it (main's code at fa9b505 computed it) and runs for the key: the rule index files it under the name the key tap builds
  (`Trigger.matchKey`), the rule itself is untouched. A double press or a chord by name did not run on main (unusable); now it runs and
  has the fingerprint of the code's name. `FunctionKeyNamesTests` pins main's values.
- **The hint** (`App/Sources/SequenceHint.swift`): the arbiter publishes its step (`sequenceStep`), `KeyEngine.publishSequence`
  turns it into `SequenceHintContent` (leader, typed so far, up to 10 rows of key and **rule name**, and a count of the rest) and
  `SequenceHintFeed` numbers it (a generation only grows) and delivers the newest to main; the panel drops anything not newer than what
  it showed. A non-activating, mouse-transparent panel on the screen of the front app's window, over full screen, glass or blur, no
  animation (so nothing to reduce), announced to VoiceOver. The hint is closed by a match, a timeout and every end.
- **Privacy**: no key that matched nothing is shown, logged, stored or reported; none of the files has `dexLog`/`print` (a test scans).

## Consequences

- Layers add `KeyMatch.layer`, a `Fate.mapped` and a `Hold` with a layer in `KeyArbiter`; `KeyEvent.makeCGEvent` adds the flags a
  real keyboard gives a key (Fn on the arrows) and the autorepeat flag of a repeat.
- Tests: `LayerTests`, `LayerEngineTests` (every end), fixtures `layer-*`, and `KeyModelTests` arms layers with Hyper, Super,
  tap-hold, chords, double presses, two keyboards, blind gaps and canFire flipping.
- Leader sequences: `SequenceTests` (arbiter), `SequenceEngineTests` (what is armed, what runs, the hint, one test for every end),
  `KeyModelTests` (random streams with sequence rules next to everything else: the mode always ends, a key outside the mode is never
  swallowed, nothing stays down), fixtures under `Fixtures/keys`.
