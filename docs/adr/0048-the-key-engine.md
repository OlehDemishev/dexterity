# 0048. The key engine: one decision per key, nothing left down

Status: Proposed, 2026-12-21 (#104), for the owner to accept

## Context

Step 3 (`docs/plan/step-3.md`) brings key triggers that are more than one press: Hyper and Super keys, tap-hold,
double presses, keys pressed together, layers, leader sequences, ⌘Q protection, a modifier pressed alone for a layout.
Each of them has to look at a key before it knows what the key is, and some hold a modifier down that the user never
pressed. Today the key tap sees key-downs only and decides at once: a rule matches (swallowed) or not (passed).

#90 showed how such a key goes wrong: a synthetic Command left down after a crash or a race is as bad as a held pointer.
Three designs with several threads releasing the key each ended in a stuck key or a stray Tab; one owner per held key did not.

## Decision

1. **One engine, on the input thread.** `KeyArbiter` (DexterityCore, no CoreGraphics) gets every key event from the
   key tap: code, down / up / modifier change, auto-repeat, time. For each event it answers once: pass it as it is,
   swallow it, or replace it with a list of key events. It is pure and replayed in tests, like `GestureArbiter`.
2. **Armed only by rules.** The engine looks only at keys that an enabled rule of this kind names, in the front app.
   With no such rule the tap stays on today's path, key-downs only, decided as before; a test checks that.
3. **Holding a key back has a limit.** A key may wait undecided only while a rule can still match it, and at most its
   own time (tap-hold 200 ms, keys together 50 ms, a sequence 1 s; settings, capped at 1 s). Keys typed meanwhile
   wait behind it, so the order of the typing is kept. A timer on the input thread's run loop decides it when the
   time is up: it goes on as typed. Repeats of a waiting key are swallowed;
   after the decision they follow it.
4. **A down's up follows its down.** Whatever a key's down became (passed, swallowed, replaced), its up becomes the
   same. The engine keeps that pairing per key code until the up, so a rule that changes meanwhile cannot split them.
5. **One owner per key Dexterity holds.** Keys the engine itself holds down (the modifiers of Hyper, a layer's key)
   are posted only on the input thread, with `syntheticEventMarker`: inside the tap's callback through the tap
   (`CGEventTapPostEvent`), so they stay in order with the typed keys; when a timer decides a waiting key, through
   `KeySender`. Nobody else posts them, on no other thread.
6. **Every end releases everything.** The module stopping, Pause, sleep, a reload that changes these rules, Secure
   Input turning on, macOS disabling the tap, and Quit: the engine forgets every waiting key (none is typed later)
   and posts an up for each key it holds, once, from the input thread through `KeySender`. Each way to end gets a test,
   as for `Slider.endAll()` and `AppSwitcherKeys`.
7. **Fail open.** A key the engine cannot place, Dexterity's own windows in front, the app switcher of #90 holding
   Command, a pause, Secure Input: keys go on as typed.
8. **Privacy (ADR-0015).** A waiting key lives in memory for its few milliseconds only. Nothing the engine sees is
   logged, shown, recorded or put in a problem report; the touch visualizer does not get a key counterpart. Tests use
   key timelines written by hand, never recorded from real typing.
9. **Secure Input.** macOS hides keys from every tap while it is on. The engine ends (6) when it turns on and shows
   it in the keyboard module's status. Simple remaps stay on hidutil (ADR-0008), which still works there.

## Consequences

- Every key trigger of step 3 except simple remaps is a recognizer in `KeyArbiter`, with fixtures of its own.
- A model test with random key streams (as `AppSwitcherModelTests`) checks after every stream: each down has its up,
  no synthetic key is down, no key waited longer than its time, every event was decided once.
- The tap listens to key-ups and modifier changes too, but only while the engine is armed.
- Per-keyboard rules for the engine are left out: a key event does not say which keyboard sent it. Simple remaps can be
  per keyboard through hidutil (#103). A later ADR if the engine needs it.
- Implemented twice (label `compete`, `docs/agents/ORCHESTRATOR.md`); the better one is kept, the reason goes in the PR.
