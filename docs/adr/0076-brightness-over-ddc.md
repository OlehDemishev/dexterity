# 0076. Brightness over DDC, after the other ways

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

## Tried on the owner's Mac (2027-01-02)

Mac mini M4, macOS 27.3, LG ultrawide, DisplayPort in and out (no converter chip). The monitor's EDID is read over the same
I²C calls (256 bytes), but the DDC/CI address gives no answer: every request returns two bytes repeated (`51 88 …` read at
offset 0x51, `00 88 …` at 0), the same at chip address 0xB7, where m1ddc's converters sit. Varied without a change: checksum
with and without the host's address, source address 0x50, up to 5 writes 50 ms apart, waits up to 400 ms. The request is the
one m1ddc sends, so the fault is taken to be on this monitor's side of the connection (its menu, cable or adapter), not in the
packet. Only reads were sent. There the slide says that no display's brightness can be changed (or presses BetterDisplay's
keys while it runs).

After comparing with m1ddc and MonitorControl, a request is now written twice and asked up to three times, and the reply some
LG monitors give (the host's address where the length goes) is read.
