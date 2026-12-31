# 0064. One window with sections

Status: Accepted, 2026-12-28 (#180; Oleh chose the mix on 2026-12-23 and approved the drawings of Overview and Rules)

## Context

Rules, Keyboard, Snippets, Keyboard Shortcuts and Settings with its seven tabs grew one by one. The same thing is looked for in several places,
and beside the new menu (ADR-0063) they look old. Of three drawn designs Oleh chose a mix: the sidebar of A, the tiles of C, with a dark look.
The drawings are on the design canvas (rows "Одно окно вместо пяти").

## Decision

1. **One window, sections in a sidebar.** Overview, Rules; Input: Trackpad, Keyboard, Snippets, Keyboard Shortcuts; Mac: System; Dexterity:
   General, Permissions. It replaces five windows. The Touch Visualizer, Report a Problem and Allow Access stay windows of their own.
2. **Overview** has a tile for each feature with its switch and what it does now; what needs attention is above the tiles.
3. **Rules:** the list at the left with a search field and a filter (all, trackpad, keyboard, others), the rule at the right in four cards: When,
   In, While, Do. A gesture is drawn on a small trackpad with its fingers and its zone. The bar with Save is always visible: what is used seldom
   goes into a menu, never Save off the edge.
4. **The look** follows macOS, light or dark. A setting makes Dexterity always light or always dark. The colours are the menu's, in one place.
   Text has a contrast of 4.5 to 1; Increase Contrast adds outlines.
7. **The measure of the look (2026-12-30).** Neutral graphite surfaces with the one teal accent (after MacFanOverride). One type
   scale (22, 14, 13, 12; nothing smaller) and one grid: a section's title, chips and cards share the left edge, content begins
   there and is never centred. On Overview every tile shows a picture or live content, dimmed in the same place while its feature
   is off, with one short line; the trackpad's tile is the largest, and the tiles without a state of their own are strips at the
   end, so that the page fits a window. Switches and chips move for 0.15 to 0.2 s, not at all with Reduce Motion.
5. **One section at a time.** A section moves when it is ready, with everything it can do today; until then its old window works and the sidebar
   opens it, marked with an arrow. The old window goes in the same change that brings the section. A section without anything to do is not shown.
6. **The engine does not change.** The window uses the same models and commands; what is only allowed in the Rules window (approving, recording)
   stays bound to the section being on screen: leaving it ends a recording as closing the window does.

## Consequences

Everything is one click from everything else, and a new feature adds a section or a tile instead of a window. The window is wider than the old
ones. Two windows' things can no longer be seen side by side. While the sections move, new and old looks stand next to each other.
