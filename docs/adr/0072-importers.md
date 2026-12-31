# 0072. Import from BetterTouchTool, Karabiner-Elements and Rectangle

Status: Accepted, 2026-12-31.

## Decision

The user picks an export file in General. It is read into rules and key remaps by pure code (`DexterityCore/Import`), shown,
and saved only after a yes. An entry is taken whole or not at all, and what is left out is listed with why. Imported rules are
not approved: what runs code or presses keys waits like any rule from a file (ADR-0034). What is already here is not added
again. Karabiner's left and right modifiers are not told apart. The formats are taken from Rectangle's and Karabiner-Elements'
own sources and documentation and from BetterTouchTool's JSON reference; none was tried against a real export of the user's.
