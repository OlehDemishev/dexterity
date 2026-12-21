# 0049. A keyboard's product name in the Key Remaps sheet

Status: Accepted, 2026-12-21 (#103; approved by Oleh)

## Context

The Key Remaps sheet (#103) lets a remap apply to one external keyboard. It lists the connected keyboards by kind and
vendor:product numbers only ("USB keyboard 046D:C33C"), because ADR-0035 says nothing that identifies the hardware
(serial number, address, name) is kept, logged or recorded, and the `hidutil list` parser never reads the Product column.
Numbers are hard to tell apart for the owner; "MX Keys" is what they see on the keyboard and in System Settings. The
owner asked for names.

## Decision

- **Shown, never kept.** The product name of a connected keyboard (the HID `Product` string, e.g. "MX Keys", "Magic
  Keyboard") is read only to label the choices of the Key Remaps sheet and the remaps that target that keyboard, while
  the sheet is open. It lives in memory only: not in `keyboard.json` or any other config, state or marker file, not in
  `dexLog`, a command summary, a problem report, a touch or key recording, the Touch Visualizer or `EngineStatus` beyond
  the sheet's own list. A saved remap still names its keyboard by vendor and product numbers only (`KeyboardTarget`),
  so the config format does not change; a remap whose keyboard is not connected shows the numbers as before.
- **Read from the IORegistry, not by slicing text.** The name comes from the keyboard service's own `Product` property
  (`kIOHIDProductKey`), found by the registry id `hidutil` already gives, on the remap controller's queue (never main,
  never the input thread). If it cannot be read, the label is the numbers as today.
- **Only the product string.** Never the Bluetooth name a user can give a device, a serial number, an address or a
  location id: those stay unread as ADR-0035 says. A product string is the maker's, the same for every unit of a model.
- **Safe to draw.** The name goes through `VisibleText` (no control or bidi characters, ADR-0034) and is capped at
  40 characters; keyboards with the same name and numbers are still one choice with a count.
- ADR-0035 stays as it is for everything else; this is the one place a device name is read, and only for the screen.

## Consequences

The owner sees "MX Keys (Bluetooth)" instead of "Bluetooth keyboard 046D:B35B". A test scans every file, log line,
summary and report the sheet's commands produce for the fake product name. Translations: no new text (the name is the
maker's own); the label pattern "%@ (%@)" if one is needed goes through the catalogs in all six languages.

2026-12-21, found while building it: over Bluetooth, macOS gives the device's Bluetooth name as `Product` (user-set, often with the owner's first name), so names are read for USB keyboards only; Bluetooth keyboards keep their numbers.
