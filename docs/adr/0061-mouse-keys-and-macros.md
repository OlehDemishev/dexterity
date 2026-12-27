# 0061. Mouse keys, and a recorder for macros

Status: Accepted, 2026-12-27 (#114; approved by Oleh)

## Context

#114 asks for the pointer and clicks from the keyboard, and for a recorder that turns keys and clicks into the actions of a rule. Two
dangers: a mouse button Dexterity holds down is as bad as a stuck key, and a recorder sees what is typed (ADR-0015).

macOS has Mouse Keys of its own (Accessibility): fixed keys, one mode for the whole keyboard. Layers (ADR-0052) already turn keys into other
keys while a key is held; "Press several keys" (ADR-0053) already posts up to 32 keys, each one whole.

## Decision, part 1: mouse keys

1. **They are targets of a layer.** Besides a key, a layer's key can become: pointer up, down, left, right; scroll in the same four
   directions; left, right, middle click; slower while held. A ready-made layer brings I J K L to move, U and O to click, H and N to
   scroll, F for slower; arrows and the number pad are offered too. Every key can be changed. Settings → Keyboard, off until made.
2. **On while the layer key is held**, or, as a setting of the layer, **switched on and off** by a tap of it. Switched on, a small sign
   stays on the screen; Escape, the layer key or 30 s without a key of it switch it off (5 s to 5 min).
3. **Movement:** starts slowly and gets faster while the key is held; two directions together go diagonally; top speed and how fast it gets
   there are settings. The pointer stays on the screens. A short press moves by one point.
4. **A click key is the button:** down with the key, up with the key, so holding it and moving drags. Pressed twice quickly it is a double
   click.
5. **Every end lets go of the button and stops the movement:** the key's up, the layer's end and every end of ADR-0048 point 6 (Pause, sleep,
   Quit, Secure Input, a disabled tap, a changed setting). A button is up again after 30 s at the latest. One owner posts button events.
6. The events carry Dexterity's mark: they start no click rule.

## Decision, part 2: the macro recorder

1. **It records only between Record and Stop.** Record is a button in the rule editor and is pressed each time. A sign with a Stop button
   stays on the screen meanwhile. It ends by itself after 60 s or 200 steps, on Pause, sleep, and when a password field gets the
   keyboard. No rule and no abbreviation runs while it records.
2. **What it takes down:** key presses with their modifiers, clicks with the button and place, and the pauses between them. No movement,
   no scrolling, no window titles, no screenshots. The app each step went to is kept as a part of the macro.
3. **Nothing is saved before it was seen.** The steps are listed in plain words; each can be removed, and pauses can be left out, kept as
   recorded, or be the same everywhere. Only Save puts them into the rule; closing forgets them. Until then they are in memory only,
   never in a log, a recording of touches, the status or a problem report. The list says that a macro stands in the rules file as plain text.
4. **A new action, "Play macro"**, 1 to 200 steps. Clicks are placed from the corner of the front window (or of the screen, or where the
   pointer is: a setting of the action). A macro always needs approval (ADR-0034) and shows every step there.
5. **Playing stops** at any key or click of the user, when another app comes to the front than the one the step was recorded in, and on
   Pause, sleep, Secure Input and Quit. Each key and click is posted whole, so nothing stays down. One macro at a time. A macro cannot
   start another one.

## Consequences

- An older Dexterity reads neither the new targets of a layer nor the new action: it leaves the remap out, and keeps the rule as one it cannot
  read (ADR-0030).
- A macro repeats places and keys, it does not look at the screen: a window that looks different gets the wrong click. The editor says so.
- What a layout makes of a key at the time of playing is what is typed.

## Steps

One pull request each: mouse keys; playing and editing a macro; the recorder.
