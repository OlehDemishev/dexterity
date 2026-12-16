# 0008. Key remapping: hidutil and event tap; Karabiner driver later

Status: Accepted, 2026-12-16

## Context

With Secure Input (password fields) macOS hides keys from every event tap. Our own DriverKit driver needs an Apple entitlement.

## Decision

Simple 1:1 remaps go through `hidutil` (works everywhere, no driver). Complex remaps (Hyper, tap-hold, layers) use the event tap, with a visible warning about Secure Input. Later, an optional advanced mode uses Karabiner-DriverKit-VirtualHIDDevice (Unlicense); its client must run as root, so it needs a privileged helper.

## Consequences

No driver of our own. The privileged helper is shared with fan control (step 6).
