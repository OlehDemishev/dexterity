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

## Added: times, devices, Wi-Fi and the clipboard (2026-12-31)

- A time is "HH:MM", every day. One the Mac slept through does not run late. Weekdays are a matter of rule conditions later.
- A USB or Bluetooth device and a Wi-Fi network are named exactly. USB is read from IOKit, Bluetooth from IOBluetooth
  (macOS asks for the permission), the network's name from CoreWLAN every 5 s; macOS gives that name only with access to
  the location, asked when the first such rule appears. Hardened runtime needs the two entitlements.
- The clipboard trigger reads the count of changes twice a second and the kinds on the pasteboard, never the contents. What
  is marked transient or concealed (Dexterity's own pastes, password managers) starts nothing. The two seconds between two
  runs of the same event keep a rule that writes the clipboard from running itself again at once.
- Only the kinds that rules use are watched. Names are the user's words: in the rule and on screen, never in the log.
