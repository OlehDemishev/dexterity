# 0075. Brightness over DDC, after the other ways

Status: Accepted, 2026-12-31 (CLAUDE.md rule 11). Amends ADR-0036 and ADR-0038.

## Context

On the owner's Mac mini macOS has no brightness for the monitor; ADR-0038 presses the brightness keys for BetterDisplay.
Without that app the slide did nothing. Step 6 asks for DDC.

## Decision

A third way, after DisplayServices and after an app that answers the keys (which keeps what ADR-0038 decided): DDC/CI,
VCP 0x10, through the private `IOAVService` calls of IOKit (`dlsym`, written after m1ddc, MIT). Apple silicon only. Only
with exactly one awake external display macOS cannot change and exactly one external AV service; the monitor is asked once
for each change of that list. Nothing else of the monitor is read or set.

## Consequences

The private calls may vanish with a macOS update: then there is no DDC, nothing else breaks. Monitors behind some docks and
TVs do not answer. Two such monitors are left alone.
