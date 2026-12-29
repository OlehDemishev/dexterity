# 0063. The menu in sections

Status: Accepted, 2026-12-27 (#175; Oleh chose this layout out of three drawn ones)

## Context

The window under the menu bar icon started with five lines. Every feature added a link, so it is now a column of small links with two rows of
buttons, and the Mac's load, quick actions, clipboard history, windows, sound and screenshots are still to come. Oleh asked for a new look that
has room for them. Three were drawn: tiles, a plain macOS menu, and sections.

## Decision

1. **A strip of icons on the left, the chosen section on the right.** The window has one fixed size, so nothing jumps; a section that is too
   long scrolls. Settings is at the foot of the strip.
2. **Sections:** *Now* (what matters this moment), *Keyboard*, *Touches*. A module that is off has no section and no part in one. The Mac's
   load, clipboard, windows, sound and screenshots each add one with their module; none is shown before it does something.
3. **Now** holds, from the top: Pause, everything that needs attention, the last thing recognized, Keep Awake, quick actions, and at its foot
   Rules, Snippets and More. More holds updates, the problem report and Quit.
4. **Attention is never hidden.** Every warning is in Now, above the rest; while there is one, the icon of Now has a dot in every other section,
   and VoiceOver says so. Pause shows in Now and in the menu bar icon, as before.
5. **Nothing says that all is well.** "Keyboard: active" and the like go; a problem is said.
6. **The chosen section is remembered** while Dexterity runs, not across launches: a new launch begins with Now.
7. Every icon of the strip has a help tag and a name for VoiceOver; the section's title stands beside it. Light and dark follow macOS.

## Consequences

A feature adds a section or a row, not another link to one long column. What is not in Now is one click further away. Icons have to be learned;
the help tag and the title help. The dark design of the app's own windows stays a task of its own.
