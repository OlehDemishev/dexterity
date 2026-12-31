# 0067. Mouse: buttons, scrolling, pointer, screen corners

Status: Accepted, 2026-12-30 (CLAUDE.md rule 11)

## Context

Step 4 of the roadmap, second half. Dexterity knows the trackpad's clicks (ADR-0040) and can press mouse buttons, but nothing starts from a mouse.

- Buttons beyond left and right arrive as mouse events with a number. Some mice send nothing for special buttons without their maker's program; the owner's
  MX Master 3S has such a button, which was not tried yet.
- A wheel sends steps; trackpads and Magic Mouse send a continuous flow. An event says which of the two it is, but not by a documented field which device it
  came from.
- The pointer's speed and acceleration can be set per device the way `hidutil` sets key mappings: until the device is unplugged or the Mac restarts, and
  surviving a crash of Dexterity (the problem of ADR-0008's marker).
- Taking a scroll or a button away wrongly makes the Mac hard to use, and the only input left may be that mouse.

## Decision

A new module **Mouse**, off by default, needing Accessibility. One pull request per point, in this order.

1. **Buttons 3 and up as triggers:** click, double click, hold, each with modifier keys, by app and with conditions as every rule. The press is kept from the app only
   if a rule can run at that moment; its release follows the press (ADR-0040). A single click waits for a second one only where a double-click rule applies. The left and
   right button are never triggers here.
2. **Button and movement:** hold a button and move up, down, left or right (at least 40 points, one direction clearly ahead). If the hand did not move, the button's
   ordinary click is sent when it is let go. That delay exists only for buttons with such a rule.
3. **Scrolling with a wheel:** the direction turned round for the mouse only; how far a step goes; smooth or in steps; with a chosen modifier key faster, slower,
   sideways or as zoom (⌘+ and ⌘−). By app. A continuous flow is never touched, so trackpads and Magic Mouse stay as they are.
4. **Smooth scrolling** ends at once when a button is pressed, the pointer goes to another window, the front app changes, or the wheel turns the other way. It never goes on
   after its end, and never longer than 1 s after the last step.
5. **Pointer speed and acceleration per mouse,** also without acceleration. The value the mouse had is written down before it is changed and put back when
   the module stops, at Quit, and at the next start after a crash. System Settings is never written.
6. **Screen corners and edges as triggers:** the pointer rests in a corner or pushes against an edge for a chosen time (0.2 s to begin with), or the wheel turns there. Not
   while a button is down. Where macOS has a hot corner of its own, the editor says so.
7. **Which mouse:** settings are for all mice until a trial shows that an event's device can be told reliably; then by kind and maker's numbers, as with
   keyboards (ADR-0049), never by name or serial number.

**Failing open.** Paused, asleep, in Dexterity's own windows, in excluded apps, while a rule is being recorded, or when anything is unknown, every event goes on unchanged. The taps
run on the input thread, only while a rule or setting needs them; pointer movement is listened to only for points 2 and 6. No place, click or scroll is logged,
stored or reported.

Point 5 as built: `hidutil property` with the mouse usage, one vendor and product at a time, never the built-in trackpad or another Apple device than
the Magic Mouse; the keys `HIDMouseAcceleration` (the tracking speed) and `HIDUseLinearScalingMouseAcceleration`, as LinearMouse (MIT) uses them. The old
values go to `state/pointer-speed-applied.json` before the first change; a mouse that cannot be read is left alone. A device that arrives gets the
values again. Not yet tried on a real mouse.

## To try on a real Mac first

With the MX Master 3S: which buttons arrive and as what, also with Logi Options+ running; whether smooth scrolling feels right in a browser and in Xcode; whether changing the
acceleration holds and can be put back; whether the device of an event can be read.

## Consequences

- Whoever runs the mouse maker's program as well may get both effects; the settings say so when it is running.
- New section "Mouse" in the main window (ADR-0064), new trigger kinds (chips, pictures, fingerprint, editor).
- Magic Mouse gestures stay with #63.

## Alternatives

- *Talking to Logitech mice directly* (their own protocol over HID): reaches the special buttons, for one maker only, and is work for a decision of its own.
- *A driver:* needs an entitlement from Apple (ADR-0008).
