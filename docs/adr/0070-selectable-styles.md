# 0070. Six styles to choose from

Status: Accepted (2026-12-31). Adds to [ADR-0064](0064-one-window-with-sections.md).

## Context

The owner saw five drawn styles (glass, system, air, instrument, colour sections) and asked for all of them. Layout,
texts and functions stay; only the look changes.

## Decision

1. A style is a value (`LookStyle`, pure): colours light and dark, radii, spacing, shadow and a few switches (badges,
   tinted tiles, one grid with hairlines, monospaced numbers, translucency). Views ask `Look`, never which style it is.
2. The earlier look is the sixth, **Graphite**, unchanged. **Glass** is the default (Oleh, 2026-12-31) and first in the
   row. The choice (`lookStyle` in the app's own defaults, UI-only like the appearance) is made in General → Appearance
   and is always stored, the default too, so a later change of default changes nobody's choice. Nothing stored or an
   unknown value means Glass.
3. `LookStore` is `@Observable`: a view that read a `Look` value is drawn again when the style, macOS's accent or
   Reduce Transparency changes. Nothing restarts and no view loses its state.
4. The five new styles use macOS's accent for switches, selection and pictures. A light accent (yellow, green) carries
   black text; any other is darkened until white text reads. Accent text is darkened or lightened the same way.
5. The sidebar of the new styles, and the page of Glass, are macOS materials under a translucent colour. With Reduce
   Transparency they are solid.
6. AppCheck tests every style, light and dark, with every accent of macOS: text on every surface has at least 4.5 to 1,
   translucent ones over a white, a black and coloured wallpapers. Glass is therefore denser than in its drawing.

## Consequences

A new view takes its colours, radii and number font from `Look`. A new colour goes into `LookColors` for every style.
7. **Scale** (Oleh, 2026-12-31: the interface is too small): 100, 110, 125 or 150 %, in General → Appearance, kept as
   `interfaceScale` in the app's own defaults, applied at once. Fonts and measures in the views stay as written. Each root
   (a window, the menu, a sheet, a popover) is laid out in a hosting view of its own whose bounds AppKit enlarges, so text,
   symbols, controls, rows and spacing grow together and the smallest window grows with them. Rejected: scaling every font
   and measure by hand (hundreds of places, and macOS's controls would stay small) and `scaleEffect` (blurred, and clicks
   would miss). Not scaled: macOS's own menus, alerts and tooltips, and Dexterity's floating panels (HUD, hints, the
   window switcher, the snippets panel).
