# 0060. Protection from ⌘Q and ⌘W, repeated letters, the cleaning lock, the built-in keyboard off

Status: Accepted, 2026-12-26 (#112; approved by Oleh)

## Context

#112 asks for four things that have one thing in common: Dexterity keeps keys away from apps on purpose. A mistake here takes the
keyboard away, so each needs an end that does not depend on the keyboard.

- A key event does not say which keyboard it came from in any documented way. `CGEventCopyIOHIDEvent` and `IOHIDEventGetSenderID`
  (undocumented; present in macOS 27.3) should give the number of the keyboard's service. An event made by a program has none. Not yet seen
  with a real key; the trial of ADR-0059 asks for it too.
- Seizing a keyboard (`kIOHIDOptionsTypeSeizeDevice`) would need a helper that runs as root. A `hidutil` mapping to nothing would work
  without one, but it outlives Dexterity: after a crash a MacBook without its external keyboard would have no keyboard until a restart.
- An event tap ends with the process, so whatever it holds back comes back by itself. It sees nothing in password fields.
- System trackpad gestures cannot be stopped by a tap.

## Decision

Everything here is off until it is switched on, sits in Settings → Keyboard, and works in the key tap, never through a mapping or a seized
device. Pause, sleep, Quit, a crash and a tap macOS disabled end all of it: keys then go on as typed.

1. **⌘Q and ⌘W** (each on its own): *hold* (0.6 s, 0.3 to 1.5) or *press twice* (within 1 s, 0.5 to 2). Apps: all but the listed, or only the
   listed. Exactly ⌘ and the key that types Q or W in the layout in use; with ⇧ or ⌥ added they are other shortcuts and stay as they are. A
   small hint says what to do. When the time is up or the second press comes, Dexterity sends the shortcut once; holding on does not close the
   next window too. The user's own rule on the same keys comes first. ⌘Q from a menu, from a rule or from another program is not held back.
2. **Repeated letters:** a press of the same key that comes sooner after its release than a set time is dropped together with its release.
   Per keyboard, 10 to 80 ms, 40 to begin with. Nothing is delayed, so typing feels the same. If the dropped press turns out to be held (its
   repeats arrive), it is let through from then on. Modifiers are left alone. For the comparison the last release of each key is kept
   for that time in memory only; the settings show how many were dropped, never which.
3. **Cleaning lock**, from the menu or as an action of a rule: the keyboard, and if wanted the trackpad and mouse too, do nothing. The
   screens are black, or a small sign stays. Three ways out: a clock that always runs (2 minutes, 0.5 to 10) and is shown; holding both ⌘
   keys and nothing else for 3 s; a button, when the pointer is not locked. It does not start while a password field has the keyboard, and
   ends when one gets it. The power button, Touch ID and system gestures of the trackpad go on working; the window says so.
4. **The built-in keyboard off while another is connected:** the user picks which keyboards count, because mice and other devices also
   call themselves keyboards. Only presses that surely come from the built-in keyboard are dropped. It is on again at once when the
   chosen keyboard leaves. "Turn the built-in keyboard on" stands in the menu while it is off. In password fields it keeps working.
5. **If the number of the keyboard cannot be read,** point 4 is not offered, and point 2 has one time for all keyboards.
6. **Order in the tap:** cleaning lock, built-in keyboard off, repeated letters, then the engine, rules and abbreviations as today,
   then ⌘Q and ⌘W for what no rule took. A key whose press was dropped has its release dropped; one whose press went on has its release go on.
7. **Privacy (ADR-0015):** no key, app or count in a log, status or report.

## Steps

One pull request each: ⌘Q and ⌘W; the cleaning lock; then, after the trial, repeated letters and the built-in keyboard.

## Consequences

- Turning the built-in keyboard off is no security feature: in password fields and on the lock screen it types.
- A worn key that lets go in the middle of a long press still ends the press for the app; mending that would delay every release.
- The tap has to see key-ups while any of this is on.

## Addition 2026-12-31: a worn keyboard

A press of a key that comes within 20, 30, 50 or 80 ms of that key's release is dropped together with its up (`KeyDebounce`),
for every keyboard, in the key tap before anything else. Off by default. Times are the events' own, so a burst after a stall is
not taken for a bounce. Turning the built-in keyboard off while an external one is connected is not built: keeping its keys
away from macOS means seizing the device, which needs root or the Karabiner driver.
