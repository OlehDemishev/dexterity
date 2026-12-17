# 0035. Multitouch devices come and go, each with its own touch session

Status: Proposed, 2026-12-17

## Context

Dexterity listed the multitouch devices once, at start and on wake. A Magic Trackpad that connected,
slept or reconnected later was not read until the next wake or restart, and the frames of every device
went into one `GestureArbiter`, so two trackpads used at once mixed their fingers (#53). Step 2 builds on
what a frame carries: the device's kind and size, each finger's contact size and phase.

## Decision

- **Notifications, no polling.** The live backend watches `AppleMultitouchDevice` services with IOKit
  (first match and terminated), delivered on the main queue. A burst is waited out (`settleDelay`, 1 s,
  a one-shot pushed back by each notification); then the devices are listed again with
  MTDeviceCreateList and compared with the running ones by the IORegistry entry id of their service,
  which is new when a device reconnects. New devices are started, gone ones stopped and released, the
  others left alone. Wake still starts everything over. A stopped module holds no port, no pending refresh.
- **Every device change on main.** `MultitouchSource` is the only owner of device handles. A device leaves
  the `FrameRouter` (an address → device number table behind an unfair lock, read by the framework's
  thread on every frame) before it is stopped and released; the callback only compares the address.
- **One session per device.** `TouchSessions` keeps a `GestureArbiter` per device number. It learns of a
  new device before its first frame and drops a gone device's session, and with it any frame that was
  already on its way, so fingers down on a device that disappears never fire.
- **What a frame carries.** `TouchFrame.device` (a number given when the device appears, never reused
  while Dexterity runs), `TouchPoint.size` and `.phase`, and `TouchDevice` (number, kind, surface size in
  mm) in the recording header. All optional: old recordings load unchanged. Kind comes from
  MTDeviceIsBuiltIn, MTDeviceGetFamilyID and the driver's class; each symbol is optional. Nothing that
  identifies the hardware (serial number, address, name) is kept, logged or recorded (ADR-0015).
- Which fingers count is not changed: every reported finger still counts, whatever its phase. Magic Mouse
  touches keep going through the trackpad's recognizers, in a session of their own, until #63.

## Consequences

Hot-plug works without restarting Dexterity; the menu's device count follows it. A device that reconnects
gets a new number and a fresh session. Without MTDeviceGetService the comparison falls back to
MTDeviceGetDeviceID, which may survive a reconnect; a disconnect and reconnect inside one settle window
could then keep a dead handle until the next wake. The settle delay is a guess (no hardware to unplug when
this was written) and may need tuning.
