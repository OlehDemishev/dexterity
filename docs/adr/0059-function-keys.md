# 0059. Function keys: the mode of a keyboard per app, media keys on keyboards that have none

Status: Accepted, 2026-12-26 (#111; approved by Oleh; built only after the trial below)

## Context

#111 asks that F1 to F12 act as F-keys or as media keys (brightness, volume, playback) per app, and that the media keys of an external
keyboard work as on a Mac one. macOS has one switch for everything ("Use F1, F2, etc. keys as standard function keys").

What Apple's published source says (`IOHIDFamily`, `IOHIDKeyboardFilter.mm`, tag IOHIDFamily-2238.120.5; read, not yet tried):

- The mode is a number **in each keyboard's filter** (`HIDFKeyMode`), which a client can set while macOS runs. The filter only keeps it in
  memory: System Settings is not changed, and a restart or reconnecting the keyboard brings back macOS's own mode.
- With Fn held the filter does the opposite of the mode, so Fn keeps its meaning.
- What a key becomes comes from a map the keyboard's driver brings (`FnFunctionUsageMap`). Apple's keyboards have one. None of the three
  keyboards on the Mac mini has (MX Keys, and one USB and Bluetooth device): there the mode changes nothing.
- The user mapping (`UserKeyMapping`, what Dexterity's remaps use, ADR-0008) comes after that and can turn F1 into a media key.
- Changing the mode does not let go of a key that is down: its up is then read in the new mode, and the old key could stay down.

Turning events around in the key tap instead was looked at and is worse. A media key reaches the tap as another kind of event that does
not say whether Fn was held or which keyboard it came from, so F1 with Fn and the volume knob of a keyboard could not be told apart. It
also does nothing in password fields, and Dexterity would have to post brightness and volume keys itself.

## Decision

1. **A mode per app** (Settings → Keyboard): a list of apps, each with "F1, F2, …" or "Media keys", and a choice for all other apps, which
   is "As in System Settings" unless changed. Off until the user sets something.
2. **It is applied by setting `HIDFKeyMode` on keyboards that bring a map**, when an app comes to the front. Nothing is set on any other
   service. System Settings is never written; its value is read to know what "as in System Settings" is.
3. **Everything is put back** when the module stops, on Pause, sleep and Quit: the value System Settings has at that moment. A marker as
   for the remaps (audit D5) puts it back at the next start after a crash. If the user changes macOS's switch meanwhile, the list still
   applies to its apps and all others follow the new value.
4. **Never while a key of the row is down.** The change waits until F1 to F12 are up, at most a short time, then is skipped for this app
   switch: the wrong mode is better than a stuck key.
5. **Media keys on a keyboard without a map:** a switch per keyboard, "F1 to F12 are media keys, as on a Mac keyboard". It is a mapping
   through `HIDRemapController`, by the same rules: only free keys, another app's mapping is never replaced, a key the user remapped
   stays as the user has it. The targets are media usages (consumer page), which Dexterity did not write until now. With this switch the
   list of apps works on that keyboard too, by adding and removing the mapping. There Fn does not turn the keys around, because most such
   keyboards keep their Fn to themselves; the window says so.
6. **Keyboards that switch by themselves** (MX Keys with Fn-Esc) send a media key or an F-key on their own. Dexterity can turn their F-keys into
   media keys, not the other way round: a volume key of such a keyboard cannot be told from a dedicated one.
7. **Privacy:** which app has which mode stays in the settings file. It is in no log, status or report (ADR-0015).

## Before it is built

The source is not proof for macOS 27.3. A small program that only sets and reads this one value has to show, on a Mac with an Apple
keyboard: that the value is taken without a special right, that F1 and Fn-F1 change at once, that System Settings stays as it is, and what
a key held during the change does. If the value is refused, point 1 works only on keyboards from point 5, and this ADR comes back.

## Consequences

- Works in password fields and needs no key events, no posting and no new permission.
- `HIDFKeyMode` is not documented by Apple and can stop working; then the setting says that it does not work here.
- Fast app switching runs a system call per switch, on the queue of the remaps, newest only.
