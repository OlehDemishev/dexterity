# 0050. Hyper and Super keys: modifiers held for the user

Status: Accepted, 2026-12-21 (#105; approved by Oleh); point 2 changed 2026-12-26, F18 → F19 (#151; approved by Oleh)

## Context

Hyper (a key that held acts as ⌃⌥⇧⌘) and Super (held, a combination the user chose) are the first recognizers of the key
engine (ADR-0048) that hold keys down which the user never pressed. Four things in ADR-0048 did not cover them:

1. The engine is armed only by rules (point 2). Hyper and Super have no rule: they are a property of a key.
2. Caps Lock is a toggle (flagsChanged, a light, a delay) and has no usable down and up.
3. A modifier Dexterity posts through the tap proxy is not in the system's modifier state, so the next real key event reaches
   the app without it.
4. A Hyper key held alone must wait for the next key or its up, and the arbiter caps a wait at 1 s: past that, the key was typed.

## Decision

1. **Settings of the keyboard module arm them, not rules** (a narrow amendment to ADR-0048 point 2). The options `hyper` and `super`
   (lenient JSON, none = off, no schema change) are read when the module starts; a save stops and starts the module. With both off
   nothing is armed and the tap stays on the key-down-only path. A rule can still use Hyper as a modifier (`⌃⌥⇧⌘W`).
2. **Caps Lock becomes F19 through `HIDRemapController`**, in the same call as the user's remaps (ADR-0008, #67), and Dexterity
   recognizes F19. Hyper's entry is cleared with the others on every way off, and after a crash by the marker. A user remap of
   Caps Lock (or onto F19) switches Hyper off and the settings say so; another app's mapping of Caps Lock is a conflict the menu
   shows. Nothing is replaced silently. The keys offered are Caps Lock, F13, F16, F17, F20, never a modifier key: the system knows a
   modifier key's state and would put it on every key whatever Dexterity does.
   Until 2026-12-26 it was F18. BetterDisplay turns the brightness and volume keys into F14 to F18 on every keyboard, F18 being
   volume up, so Caps Lock and volume up would have been one key. Nothing has to be carried over: Hyper is stored as `capsLock`,
   and an entry an older version left behind is listed in the marker and cleared by it.
3. **Modifiers held for the user are put on every key that goes on.** A match can say what it `carries` (the modifiers it stands for,
   whether it put them down itself or found them down); while its key is down, every key down or up the arbiter lets go on has
   their flags, added at the moment it goes on (never at arrival: keys that waited before it are decided first), and a modifier
   change of the user's never gets any (its own flags say whether it is down), and the answer is a new `KeyDecision.passAfter(events, flags:)`:
   post `events` first through the proxy, then the real event goes on, not swallowed, with `flags` ORed in, so shortcut rules still
   see it. Other recognizers and the unarmed path are exactly as before. Mouse clicks do not carry the modifiers (left out).
4. **Recognizers get one more hook, no clock.** `KeyRecognizer.timedOut(window)` (default nil) is asked when the recognizer's own time
   is up while it still says `.maybe` (and both hooks are told which modifiers other holders hold; the events' flags are what the
   keyboard really showed, so the recognizer puts down only what is not down at that moment, never what the first key showed): Hyper held alone for `holdTime` (0.5 s, config file only) takes hold of the modifiers instead
   of being typed. Hyper decides "held with another key" on the next key down and "alone" on its up; both need no time.
5. **Super's apps are decided at the key-down**, from the engine's front-app snapshot (`Environment.staysOrdinary`): in a listed app
   the key is not a candidate for Super (`handle(ordinaryDown:)`); keys that wait before it keep their own fate, so Hyper still
   takes hold on it. For Caps Lock that "ordinary key" is the key it was remapped to (does nothing).
6. **Ends** are ADR-0048 point 6 unchanged: one up per held modifier, the last put down first, on every way out. Two holders that
   share a modifier (Super under Hyper) share it: a holder's key coming up lets go only of the modifiers it put down that no other
   holder still holds and the user does not hold himself; nothing stays down.

7. **Who holds what.** The arbiter knows what the user holds only from the real modifier changes it saw, never from the system's
   modifier state (which also shows what Dexterity posted). A key code has one hold; another keyboard's press of it is counted and
   the last up lets go. A match is settled in order: the consumed ups are decided first, then the recognizer answers again with the
   modifiers as they are then.

## Consequences

- `KeyDecision` has a fourth case; every consumer of it handles it (the tap, `KeyEngine.handle`'s ends, the tests' worlds).
- #106 (tap-hold as a modifier) and #107 (layers) can use `carriesHeldModifiers` and `timedOut` as they are.
- Not done, by choice: a modifier key as the Hyper key, a clock in the recognizers, the modifiers on mouse clicks, per-keyboard Hyper.

## Change to point 7 (#127), accepted and built 2026-12-30 (CLAUDE.md rule 11)

It replaces the second sentence of point 7 ("another keyboard's press of it is counted and the last up lets go"). One case more than
foreseen: if the first keyboard's up arrives before the second press was decided, it is that press's up, so it acts as its tap.

**The fault.** Point 7 counts a second press of a key that already holds, because it may come from another keyboard, and the last up lets
go. If one up never arrives (a Bluetooth keyboard goes away while Hyper is held), every later press is counted and its own up only takes
the count back: the modifiers stay down, and pressing the key again does not help. Only Pause, the lock screen or quitting does.
Found by reading the code, not seen on a real Mac. Whether macOS makes up the missing up by itself is not known.

**The rule now: a new press closes the old hold**, the rule layers and mapped keys already follow (ADR-0052 point 3). The old hold is let
go exactly as its up would have done it, without its tap action (no Escape), and the new press is decided like any other. Nothing is
counted any more. It covers Hyper, Super and tap-hold keys.

**What it costs.** Only for somebody who holds the same Hyper key on two keyboards at once: the first of the two ups lets go of the
modifiers although the other key is still down. The next press puts it right. Nothing can stay down because of it, and an up without a
press is harmless.

**Not done: ending everything when a keyboard disconnects.** It would need an observer of all keyboards for one rare case, and an up
lost for another reason would still stay.

**How it is proved.** `KeyModelTests` loses ups of holder keys at random; `HyperSuperReviewTests` and `HyperSuperEngineTests` cover a
lost up, two keyboards, Pause and an end. The tests that pinned the counting were changed with this decision. By hand: switch a Bluetooth keyboard off while Hyper
is held, then press the key again.
