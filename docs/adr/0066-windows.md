# 0066. Windows: places, dragging, layouts, a switcher

Status: Accepted, 2026-12-30 (CLAUDE.md rule 11)

## Context

Step 4 of the roadmap. Today the module Windows puts the front window into ten places (halves, quarters, centre, full), minimizes it, and a gesture
switches between windows (ADR-0044). What everything below has to live with:

- Windows of other apps are moved through Accessibility, one message per window to its app; a hung app answers nothing.
- Pictures of other windows need the Screen Recording permission. Dexterity does not ask for it today.
- macOS has no public way to list Spaces or to move another app's window to one. The private ways changed with macOS versions, and
  nothing of them was tried here.
- macOS 15 and later tile windows dragged to an edge by themselves. Two programs doing it at once would fight.
- Window titles are private (ADR-0015).

## Decision

One pull request per point, in this order. Everything is off until it is switched on or used by a rule.

1. **More places.** Thirds, two thirds, sixths; an own area, picked by dragging on a grid of up to 12 × 12 and saved with the rule; the next and the previous
   display, keeping the place; back to where the window was before Dexterity moved it (remembered in memory for the windows it moved,
   forgotten when they close). A gap between windows and at the edges (0 to 32 points). By choice the same rule again goes on
   from a half to a third to two thirds.
2. **Move and resize from anywhere in a window:** hold chosen modifier keys and drag; the left button moves, the right one resizes from the nearest corner.
   The click is kept from the app, decided at the button-down and failing open (ADR-0040): no window, no answer within 0.1 s, or an excluded
   app means the click goes on. The window follows at most once per screen refresh, newest position only.
3. **Drag to an edge or corner** and see where the window will go before letting go. The areas are point 1's, also own ones. Where macOS's own tiling is on,
   Dexterity says so and stays off; it never writes that setting.
4. **The switcher:** ⌥Tab, or another shortcut, shows the open windows in the panel of ADR-0044; more Tabs go on, letting go picks, Escape
   ends. By choice only the front app's windows. It is built from windows' icons and titles, as today. *Pictures of the windows* are a
   switch of their own that asks for Screen Recording at that moment, never before; they live in the panel only. ⌘Tab stays macOS's.
5. **Layouts:** save where the windows are and put them back, by a rule or when the same displays are connected again. Stored are the app, the place in the order of
   its windows, the display (by size and position, no serial number) and the area; never a title. A window that is not open is left out, no app is started
   unless that is chosen for the layout.
6. **Green button and last window:** a click on the green button can fill the screen instead of going full screen; and chosen apps can quit when their last
   window closes. Quitting is asked for politely, so an app can still ask to save; never by force.
7. **Dock:** pictures of an app's windows when the pointer rests on its icon, a click on the icon of the front app to minimize it. The last one, adapted from
   Vorssaint (ADR-0019); it needs point 4's permission.
8. **Spaces:** only going to the next or previous one, by pressing macOS's own shortcut when it is switched on in System Settings. Moving windows between
   Spaces is left out: what is known of it needs private calls or a weakened system protection, and Dexterity asks for neither.

Common rules: Accessibility calls never on main or the input thread, with a time limit; the newest request wins; Pause, sleep, Quit and the module stopping end
a drag at once and give the button's release to whoever got its press; no title, app name or place in a log, the status or a report.

Point 7's pictures as built: ScreenCaptureKit, one still per window on the current Space, at most 8; the icon under a resting
pointer (0.4 s) is found through Accessibility; a click raises that window. macOS is asked for Screen Recording only when the
switch is turned on. Minimized windows and windows on other Spaces are not shown.

As built, 2026-12-31: a layout opens its missing apps only when chosen for it; the edges with an area of one's own are
the left, the right and the top (corners stay quarters).

## To try on a real Mac first

How smoothly windows follow in point 2 (Xcode, a browser, an Electron app); two displays with different scales; whether the green button's click can be
recognized in all common apps.

## Consequences

- Dexterity can take the place of a window tool for most people without a new permission; pictures cost one more.
- The mouse tap of ADR-0040 also runs for points 2, 3 and 6, only while one of them is on.
- New section "Windows" in the main window (ADR-0064).

## Alternatives

- *Everything through macOS's own tiling:* its places cannot be extended and are missing on macOS 14.
- *A tiling window manager* that places every window by itself: another product; nothing here rules it out later.
