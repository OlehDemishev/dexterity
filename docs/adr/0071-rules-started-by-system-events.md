# 0071. Rules started by things that happen on the Mac

Status: Accepted, 2026-12-31.

## Context

Step 5 of the roadmap asks for triggers that are not a touch or a key: an app, the power, waking, and later time, devices,
Wi-Fi and the clipboard.

## Decision

A trigger `systemEvent` with five kinds: an app opens, an app quits, the power adapter is connected or disconnected, the Mac
wakes. It belongs to no module. The engine watches the Mac only while an enabled rule needs it (`SystemEventSource`: the
default sees nothing). The rule runs like any other, through `fire`: conditions, the app filter (about the app in front),
Pause, excluded apps and approval apply. A wake rule waits 2 s, because macOS says it before the screen is ready. The same
event of the same app runs at most once in 2 s, so a rule that causes its own event cannot spin fast. An app trigger names
its app by bundle id and cannot be saved without one. Time, devices, Wi-Fi and the clipboard are not built.

## Consequences

An older version reads such a rule as unreadable, keeps it and never runs it (ADR-0030). Rules run with no touch of the
user's; what they may do is bounded by the same approvals as before.
