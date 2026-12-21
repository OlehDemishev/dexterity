# 0051. Tap-hold, double press and keys together

Status: Proposed, 2026-12-21 (#106; needs Oleh's decision)

## Context

Three more recognizers of the key engine (ADR-0048, 0050): a key that types itself when tapped and acts as modifiers when held
(tap-hold, home row mods), a key pressed twice, and two keys pressed together (a chord). The engine so far had no way to say "run
this rule" (a match only replaced keys), and a modifier must never be held back, which every recognizer so far did.

## Decision

1. **Tap-hold is a setting of the keyboard module, like Hyper** (ADR-0050 point 1): the option `keyPresses` (lenient JSON, none =
   defaults, no schema change) holds the tap-hold keys (key, modifiers, own hold time), the default hold time (0.2 s), the choice
   "decide on release" (default, safe) or "on press", and the two windows. Double presses and chords are **triggers of rules**
   (`Trigger.keyDoublePress`, `Trigger.keyChord`, canonical keys, fingerprinted for approval). A rule arms a recognizer only
   while it exists and can run in the front app (`KeyArbiter.canFire`, from `Engine.canFireKeyTrigger`: not paused, not asleep, the
   rule index matches the front app); with none the tap stays on the key-down-only path. This amends ADR-0048 point 2 in the same
   narrow way as ADR-0050 (a setting arms, not only a rule).
2. **A match can carry triggers** (`KeyMatch.triggers`). The arbiter reports them (`takeTriggers()`), the engine runs them after the
   decision through the usual `Engine.fire` (`runIfApproved`), so a rule from a file still needs its approval. The keys of such a
   match are swallowed. Known limit: if the front app changes between the match and the fire, the rule may not run and the keys are
   gone (milliseconds).
3. **Tap-hold** reuses `HeldModifiersRecognizer` (`carries`, `passAfter`, `timedOut`, one hold per key code, the same ends as Hyper).
   Safe default: a key is its modifiers only if another key is pressed and released while it is held, or its hold time ran out; a
   user's modifier going down also decides it. Rolling letters stay letters and nothing is lost: a key pressed before the user's
   modifier is typed first. Two tap-hold keys held together combine.
4. **A modifier is never held back** (a double press of ⌘ ⇧ ⌥ ⌃ cannot be a recognizer that waits). It is an **observer** (`KeyArbiter`
   `watchers`): it sees every real event while keys may wait, decides nothing, holds nothing, and says "fire" on the second let-go;
   reset by every end. Everything the engine knows about ends (`endAll`) resets it.
5. **Double press of another key** waits like any recognizer: the first press is held back for the window (default 0.3 s, 0.15 to 0.6)
   and typed in order when no second press comes. **A chord** holds a key down only while the other can still come (window 0.05 s,
   0.02 to 0.15); beyond it both are typed in order, nothing lost or reordered.
6. **Precedence** is the order of the armed list: Hyper, Super, keys together (shortest wait), double presses, tap-hold keys, then
   what a caller adds; each group by key code (tap-hold in list order). Ids contain every parameter and change with them.
7. **Not recorded in the editor**: the keys are picked from lists (a recording of two quick presses would be unreliable, and a chord
   recording would have to type its keys).
8. **Privacy** is ADR-0015 unchanged: no logging in these files, a test scans them.

## Consequences

- A key with a double-press or chord rule is typed a moment late in the apps where the rule runs; the editor and the settings say so.
- Tests: `KeyPressTests`, `KeyPressSettingsTests`, `KeyPressEngineTests`, fixtures `tap-hold-*`, `chord-*`, `double-press-key*`,
  and `KeyModelTests` (random, with these recognizers, Hyper, Super, two keyboards, blind gaps).
