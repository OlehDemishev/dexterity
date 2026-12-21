# Step 3 — Keyboard: issues

Milestone "Step 3 — Keyboard", label `step-3`. "Needs" = blocked by. Every issue: the criteria below + the
Definition of done in `CLAUDE.md` (tests, six translations, docs). The list follows the "Keyboard" table of the
specification; nothing in it is left out (ADR-0009).

Already there from step 1: global and per-app shortcuts (`Trigger.keyboardShortcut` + `onlyInApps`), a key tap
on the input thread that never stores or logs a key that matches no rule (ADR-0015), simple 1:1 remaps through
hidutil with a crash marker (ADR-0008, audit D5), and "Switch apps" holding a synthetic Command key (#90).

Rules for every issue of this step:
- A key that Dexterity holds down by itself (a modifier of Hyper, a layer, tap-hold) is as bad a bug as the stuck
  Command key of #90: one owner per held key, released on every way the module can stop, tests for each.
- Fail open: anything unknown, Secure Input, a paused or sleeping engine, Dexterity's own windows → the key goes
  on as typed.
- Typing is private (ADR-0015): no key that matches no rule is stored, logged, shown, recorded or put in a fixture.
  Tests use key timelines written by hand, never recorded from real typing.
- Remaps of other apps (hidutil) are never replaced silently (#67).

Order: A, then B and C side by side; D–G stand on C; H–M after that, one by one. A beta after each two or three.

## A. #67 Remaps live beside other apps' remaps

- [ ] Applying keeps the hidutil mappings of other apps; clearing removes only Dexterity's, also after a crash.
- [ ] A key another app maps is not taken over; the user sees which one and why.

## B. #103 Simple remaps in the editor, per keyboard (needs A)

- [ ] Remaps are made in the Rules window, not only in a module option: one key becomes another (Caps Lock → Escape),
      ready-made choices such as swapping Command and Option on a PC keyboard.
- [ ] A remap can apply to every keyboard, the built-in one, or one external keyboard (vendor and product ID,
      hidutil matching). The list of keyboards never shows or stores a serial number (ADR-0035 style).

## C. #104 The key engine (needs nothing; label `compete`; new ADR)

- [ ] One state machine on the input thread between the key tap and the rules, for every key trigger that is
      more than one press: taps and holds of a key, double presses, keys pressed together, sequences.
- [ ] It decides each key at most once, lets everything it does not need through untouched, and has a
      watchdog: no key it holds back is held longer than its timeout, no synthetic key stays down.
- [ ] Hand-written key timelines (down/up/time) replayed in tests, like the touch fixtures; random model tests
      for "nothing stays down" as for #90.
- [ ] An ADR: what is swallowed and when, timeouts, what Secure Input does, what a key that repeats does.

## D. #105 Hyper key and Super key (needs C)

- [ ] Hyper: a key (Caps Lock by default) held acts as ⌃⌥⇧⌘ together; pressed alone it gives Escape (a choice).
- [ ] Super: a key held acts as a ready combination chosen by the user; a tap of it has its own action; apps where
      it stays an ordinary key.

## E. #106 Tap-hold, double press, keys together (needs C)

- [ ] Tap-hold (home row mods): a tap types the letter, a hold makes the key a modifier; settings for the time.
- [ ] Double press of a key (two Commands, two Shifts) runs a rule.
- [ ] Two keys pressed together (J+K) act as another key or run a rule; typed one after the other they stay letters.

## F. #107 Layers and leader sequences (needs C, D)

- [ ] While a key is held, a layer is on: H J K L become arrows, the number row F-keys; layers are lists of remaps.
- [ ] Leader sequences: a key, then letters (Hyper, W, L → window to the right); a timeout and a visible hint.

## G. #108 Complex rules (needs C)

- [ ] A combination becomes a sequence of keys; conditions by app; variables set and tested by rules
      (as Karabiner's complex modifications). The importer of step 5 maps onto this.

## H. #109 Text triggers and snippets (needs C; new ADR for privacy)

- [ ] Typing "addr;" puts in the text of a snippet; variables (date, clipboard); a search menu of snippets;
      import from CSV and JSON.
- [ ] Off unless a snippet exists. Only the last few characters live in memory, never on disk or in a log;
      cleared on every app switch, click, Secure Input and pause. The ADR says exactly what is kept.

## I. #110 Keyboard layouts (needs C)

- [ ] Right Command pressed alone switches to one layout, left Command to another (each a choice).
- [ ] A layout indicator near the text cursor; a layout per app.

## J. #111 Function keys (needs B)

- [ ] F1–F12 act as F-keys or as media keys, per app; media keys of an external keyboard work as on a Mac one.

## K. #112 Protection and keyboard hygiene (needs C)

- [ ] ⌘Q and ⌘W protection: hold, or press twice, so an app is not closed by accident; apps where it is off.
- [ ] Debounce: repeated letters from a worn keyboard are dropped (a time per keyboard).
- [ ] Cleaning lock: the keyboard (and trackpad) do nothing until an unlock; the screen black or a small indicator;
      a way out that always works.
- [ ] The built-in keyboard is turned off while an external keyboard is connected (a choice). If this needs to
      seize the device, an ADR first.

## L. #113 Shortcut cheat sheet and all shortcuts (needs nothing)

- [ ] Holding Command shows the shortcuts of the front app's menus (Accessibility, read-only).
- [ ] One searchable list of Dexterity's own and the system's shortcuts, with conflicts marked. The system's
      settings are read only, never written (`CLAUDE.md`).

## M. #114 Mouse keys and macro recorder (needs C; new ADR for the recorder)

- [ ] Mouse keys: the pointer and clicks from the keyboard, while a chosen key or layer is on.
- [ ] Macro recorder: records keys and clicks only while the user records, shows what was recorded before it is
      saved as a rule's actions, and keeps nothing else (ADR-0015).
