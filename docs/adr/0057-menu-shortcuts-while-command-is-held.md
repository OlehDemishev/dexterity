# 0057. The front app's menu shortcuts while Command is held

Status: Accepted, 2026-12-29 (#113; approved by Oleh)

## Context

#113 asks: hold Command and see the shortcuts of the front app's menus (Accessibility, read-only). Facts that shape the design:

- Command is held all the time: for ⌘C, ⌘-click, ⌘-drag, ⌘Tab. The panel must stay away from all of these.
- An app's menus are read through Accessibility, one message per item to that app. A large app has over a thousand items, and a hung app
  answers nothing. Some apps fill a menu only when it is opened, so its items cannot be read before.
- Menu titles can hold private words: names of recent files, windows, bookmarks, the history of a browser.
- ADR-0055 adds an observer for "a modifier pressed alone" that ends after 0.3 s. This is its counterpart, the long hold.

## Decision

1. **Its own module, "Menu shortcuts"** (ADR-0002), off until the user switches it on. Stopped, it observes and reads nothing.
2. **Holding Command alone for 1 second** opens the panel (a setting, 0.5 to 3 s; which key: either Command, only the left, only the
   right). Any other key, another modifier, a mouse button or scrolling before that means it does not open until Command is pressed
   again. It is an observer: Command and every key go to the app as always, nothing is held back or swallowed.
3. **It closes** when Command is let go, at any key, click or change of the front app, on Pause, sleep, Secure Input, the module
   stopping and Quit. ⌘S with the panel open saves, as it would without it.
4. **Also an action, "Show menu shortcuts"**, for any trigger. Opened that way, it stays until Escape, a click, any key, or the same
   trigger again. It needs no approval (ADR-0034): it runs no code and presses no key.
5. **What it shows:** the app's name, and per menu the items that have a shortcut, in the menu's order, submenus by their path. Items
   that are switched off right now are shown paler. Items without a shortcut are left out. If there is too much for the screen, it is
   cut by whole menus, with a line that says how many are missing. The Apple menu is left out by default (a setting).
6. **It only shows.** The panel takes no focus and no click, as the leader hint does. Choosing an item from it would press a menu of
   another app; that would be a decision of its own.
7. **Reading** happens on its own queue, never on main or the input thread. It starts when half of the hold time has passed, asks for
   several attributes at once, and stops after 1 second in all, or when Command is let go. What came until then is shown with a line that
   says the list is not complete. Nothing is kept after the panel closed: which items are on or off changes all the time.
8. **Privacy** (ADR-0015). Titles are read only for items that have a shortcut and for the menus that lead to them. They live in the panel
   only: never in a file, a log, the status, a recording or a problem report.
9. **Exceptions:** a list of apps in which holding Command does nothing (for games and remote desktops). In Dexterity's own windows and
   where no menu can be read, nothing opens; the action says so in a short notice.

## Known limits

- Items of a menu that the app fills only when it is opened are missing. The panel does not open menus to find out.
- Shortcuts that are not in a menu (inside a web page, an editor's own keys) are not known to macOS and are not shown.

## To check on a real Mac before the pull request is merged

Nothing of this was tried yet: how long reading takes in Xcode, a browser and an Electron app; ⌘Tab, ⌘-drag and ⌘-click not opening it;
that keys pressed while it is open reach the app.

## Consequences

- It comes after the first part of ADR-0055, which brings the check for the mouse that both need.
- New settings page, new panel (`PanelCheck`), new action (fingerprint, `ApprovalDisplay`, editor), translations in all languages.
