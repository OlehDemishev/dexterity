# 0062. Keep awake, Mac load and quick actions, taken over from AI Hub Bar

Status: Accepted, 2026-12-27 (#172; approved by Oleh)

## Context

The owner wants the Mac utilities of AI Hub Bar (their own app, MIT, all commits theirs) in Dexterity next. They are finished and
tested there and have been switched off for everyone since that app became "AI only". The roadmap has them in step 6; ADR-0019
allows adapted code only from Vorssaint.

What can be taken as it is: the readings (`SystemSampler`), when to notify (`ResourceAlerts`), the rules of keep awake
(`KeepAwakeRules`), locking the screen. What cannot: the views and settings (another design, texts written in Russian), the
controllers (they keep their settings in UserDefaults and run shell tools from the main actor), everything about Claude, phones and
Telegram.

## Decision

1. **Order.** This part of step 6 comes now, after the macro recorder that is under way. The rest of step 6 stays where it is.
2. **Code.** The logic is adapted into DexterityCore (pure) and DexterityEngine, with the source named in the file header and AI Hub Bar
   credited in the README. MIT code may go into a GPL-3.0 app. Settings, commands, texts and views are written anew the way Dexterity
   does them.
3. **Three modules**, each off until it is switched on (`enabledByDefault` false), each with its own part of the menu. No permission is
   needed for the first two.
4. **Keep awake.** By hand for 15 minutes, 1 hour, 2 hours or until switched off; while on power; while an external display is connected;
   while a chosen app runs. By choice the display stays on too. It is a power assertion: nothing in System Settings changes, and macOS
   drops it by itself when Dexterity quits or crashes. The menu says what holds the Mac awake and for how long. A hold by hand survives a
   restart of Dexterity, one with a time only until that time. Dexterity's Pause does not end it: Pause is about input. Rules can switch
   it on, off or over.
5. **Mac load.** Processor, memory and its pressure, graphics, disk, network, battery, the five busiest processes. Read every 2 s while the
   menu is open; every 30 s otherwise, and only if numbers in the menu bar or notifications are on; else not at all. Notifications (off
   until switched on; macOS asks for permission then) once per event: processor over 90 % for 5 minutes, memory critically low, a
   large swap, little disk space, battery under 15 %. Readings and process names are shown and forgotten: never in a log, the status, a
   file or a problem report.
6. **Quick actions.** Dark mode, lock screen, display off, eject disks, empty Trash: buttons in the menu and actions for any gesture or
   key. Lock screen and display off exist as actions already and are reused. Dark mode and the Trash ask for macOS's Automation
   permission at their first use, not before. Emptying the Trash cannot be undone: it asks every time, also from a rule, and only the app
   can start it, no other transport.
7. **Left out for now.** *Lid closed*: it needs a rule in `/etc/sudoers.d` that lets `pmset` run without a password, and a Mac that never
   sleeps if something fails; a decision of its own. *Desktop icons*: hides every file on the desktop and restarts Finder. *Clipboard
   history, notes, quick commands*: later or not at all (rules run commands already). *Fans and temperatures*: as planned in step 6.

## Consequences

- Dexterity gets its first modules that have nothing to do with input. Whoever does not want them never sees more than a switch in
  Settings → Modules.
- The menu gets longer; its sections appear only for modules that are on.
- Tests use fakes for power, readings, Finder and System Events; no test keeps the Mac awake, locks it, ejects a disk or empties the Trash.
- Two apps can hold the Mac awake at once (AI Hub Bar still does while Claude works). Each lets go of its own hold only.

## Alternatives

- *Wait for step 6:* the code is ready and wanted now; steps 4 and 5 do not depend on it.
- *A shared Swift package for both apps:* two release cycles tied together for roughly a thousand lines that AI Hub Bar no longer shows.
- *Copy the files as they are:* faster for a day, but Russian source texts, UserDefaults and shell calls on main break ADR-0004, 0006 and 0013.
