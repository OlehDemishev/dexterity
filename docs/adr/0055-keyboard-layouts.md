# 0055. Keyboard layouts: a modifier pressed alone, a layout per app, a label at the text cursor

Status: Accepted, 2026-12-23 (#110; approved by Oleh)

## Context

#110 asks for three things: Right Command pressed alone switches to one layout and Left Command to another, a layout per app, and an
indicator near the text cursor. Facts that shape the design:

- A modifier is never held back (ADR-0051 point 4). The only observer of modifiers so far counts double presses and does not tell the
  left key from the right one.
- The key tap sees no mouse. ⌘-click and a ⌘-drag look to it exactly like Command pressed alone.
- macOS switches layouts through `TISSelectInputSource` (public, main thread). For input methods that compose (Chinese, Japanese,
  Korean) other tools report that the menu bar changes and the typing does not until another window is clicked. Their way around it is
  to open a window of their own for a moment, which takes the focus away.
- macOS has its own "Automatically switch to a document's input source". Two programs that both switch would work against each other.
- Where the text cursor is comes from Accessibility (`AXSelectedTextRange`, then `AXBoundsForRange`). Browsers and Electron apps often
  answer nothing or nonsense.

## Decision

1. **A new trigger, "a modifier pressed alone":** `Trigger.modifierTap`, `{"modifierTap":{"key":"right_command"}}`. Eight keys: left and
   right Command, Option, Control, Shift. It is a trigger like any other, so it can run any action, not only a layout.
2. **It is an observer, like the double press of a modifier.** The key goes to the app as always. It counts when the key comes up within
   0.3 s (a setting, 0.15 to 0.6) and in between there was no other key, no other modifier down, no mouse button and no scrolling. The
   mouse is asked for once, when the key comes up (how long ago the last click or scroll was), so no new event tap is needed. Every end
   of the key engine resets it. A modifier that Dexterity holds (Hyper, Super, tap-hold, a layer) is not pressed alone.
3. **It does not wait for a second press.** With a double-press rule on the same modifier both run: the single one after the first press,
   the double one after the second. The editor says so. Waiting would make every layout switch 0.3 s late.
4. **A new action, "Switch keyboard layout":** to a chosen one, to the next one, or back to the previous one. Only layouts that are
   switched on in System Settings are offered. Dexterity never adds, enables or removes one. It needs no approval (ADR-0034): it runs no
   code and presses no key. A layout that is gone, or a switch that did not happen (read back afterwards), gives a short notice.
5. **A layout per app is a setting, not a rule:** a list of app and layout, a choice for all other apps ("leave it as it is" by default),
   and "remember the last layout of each app" (off by default). It is applied when the app comes to the front. If the user then switches
   by hand, that stays until the app comes to the front again. What is remembered is kept in memory only: a file would be a list of the
   apps the user works in. The settings page says that macOS's own switching must be off, with a button that opens System Settings.
6. **The label at the text cursor** shows the layout's short name ("DE", "UK") for a moment after a change. Choices: at the text cursor,
   at the pointer, in the middle of the screen, or off; how long (0.8 s by default). If the text cursor is not known, or the answer lies
   outside every screen or is implausibly large, the label goes to the edge of the text field, then to the pointer. The panel takes no
   click and no focus. Accessibility is asked off the main thread, with a timeout, for positions only: never for the text.
7. **Fail open.** Nothing is switched while Dexterity is paused or asleep, while Secure Input is on, or while one of Dexterity's own
   windows is in front.
8. **Its own module, "Keyboard layouts"** (ADR-0002), for points 5 and 6, off until the user switches it on. Stopped, it observes nothing.
   The trigger lives in the keyboard module, the action in the executor.
9. **Privacy.** Which layouts are used, for which apps and when is never logged, counted in the status or put into a problem report.

## Known limits

- **Input methods that compose** are offered, with a note that macOS may finish the switch only after a click in the text. The window
  trick is not used: it would take the focus away in the middle of typing.
- A switch reaches keys typed after it. A key pressed in the same few milliseconds can still come in the old layout.
- Some apps never tell where their text cursor is. There the label is at the field or at the pointer.
- A one-finger shape drawn with a modifier held that the finger begins and ends within the time limit can also run that modifier's
  rule: the key tap sees no finger.
- After an end (Pause, another app in front) a key still held and no longer repeating is not remembered, so a modifier tapped then
  counts as alone.

## To check on a real Mac before the pull request is merged

Nothing of this was tried yet: switching between two plain layouts in a native app, a browser and an Electron app; ⌘-click, ⌘-drag and
⌘-scroll not counting as a press; a ⌘ shortcut whose letter another tool with its own event tap swallows (it must not count
either); the label's place in those apps; macOS's own per-document switching beside point 5.

## Consequences

- Two pull requests: first the trigger and the action (this alone gives Right and Left Command), then the module with the layout per app
  and the label.
- A new trigger and a new action need a case in the fingerprint writer, `ApprovalDisplay` and `needsApproval`. An older version keeps such
  a rule as unreadable and does not run it (ADR-0030).
- The new observer joins `KeyModelTests`; new timelines `modifier-tap-*`.
