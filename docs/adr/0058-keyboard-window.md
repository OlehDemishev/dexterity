# 0058. A Keyboard window: click a key, choose what it does

Status: Accepted, 2026-12-23 (#149; the window and its four choices approved by Oleh on a mock-up). Since #180 the window is the page Keys of the section Keyboard (ADR-0064);
the decisions below hold for it.

## Context

What a key does is set up in several places: Key Remaps (ADR-0008, 0049), rules with a key combo or a modifier pressed alone
(ADR-0055), Hyper, Super, tap-hold and layers in Settings. For the two things most people want, one key as another and a key that switches
the language, that is too much to look for. The owner did not find the keyboard in the trigger list.

## Decision

1. **A window "Keyboard"** with a drawn keyboard. A click on a key selects it; under the drawing the key has one of four roles: *as usual*,
   *switches the language* (the next layout), *works as another key*, *runs an action*. It opens from the menu and from the Rules window,
   in place of the Key Remaps button; the Key Remaps sheet (one keyboard only) opens from the Keyboard window.
2. **Nothing new is stored.** The role is read from the remaps and the rules and written back as such, with the commands that exist:
   - another key: a `KeyRemap` for every keyboard;
   - language or action, a modifier key: a rule with `modifierTap`; the key keeps working in shortcuts;
   - language or action, any other key: a rule with the plain key as its key combo; the key no longer does what it did, and the window says so;
   - language or action, Caps Lock: a remap to F19, as for Hyper (ADR-0050), and a rule on F19. The window shows the two as one.
   What is made here can be edited in the Rules window and the other way round.
3. **It shows only what it understands and overwrites nothing else.** A key is "set up elsewhere" when it has a rule with conditions, an
   app filter or that is switched off, more than one rule, a remap for one keyboard only, a rule that waits for approval or cannot be read, or
   when Hyper, Super, tap-hold or a layer uses it. Then the window says where, with a button that opens that place, and offers no roles.
4. **One role per key.** Changing it removes what the old role had made. Removing a rule that does anything but switch the language asks first.
   If the second of two writes fails, the first one is taken back and the window says what happened. *As usual*, *switches the language*
   and *another key* are written at once. **Actions are written only with a Save button**, of every kind: until then they are a draft of
   that key, kept while the app runs (the key is marked; Save stands at the bottom of the window, always in sight), and never saved over a key that was changed elsewhere meanwhile. Nothing is
   written or retried without a click. A role whose write would be refused is not offered, and the window says why. Only *next layout*
   reads as *switches the language*; a switch to one particular layout is an action.
5. **Fn (the globe) is drawn but cannot be chosen:** hidutil's keyboard page does not have it. F1 to F12 carry a note while macOS uses them
   for brightness, volume and so on (read-only from the system setting): then the role applies with Fn held.
6. **The trigger list** has one Keyboard section, first in the list, and its search field is "Search triggers".

## Consequences

- The reading and the plan of writes are pure and in DexterityCore, tested without a window.
- A keyboard that has a real F19 key runs the Caps Lock rule with it too. A rule on F19 while Caps Lock is not remapped to it is the
  real key's: only Caps Lock's language and action, which need F19, are refused then.
- In password fields (Secure Input) remaps work, rules do not. An ordinary key with a language or an action switches and runs nothing
  there; Caps Lock, remapped to F19, **does nothing** there and while Dexterity is paused.
- Caps Lock on F19 whose rule is gone, switched off, unreadable or waiting does nothing at all. The window says so as a warning and puts
  it back to usual in one click; a switched-off or waiting rule is never deleted by that.
- Double presses, chords, sequences, layers and tap-hold stay where they are.
