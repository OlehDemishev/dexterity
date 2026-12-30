# 0065. Fans, and a helper with root rights

Status: Accepted, 2026-12-30 (CLAUDE.md rule 11). Installing or running the helper on the owner's Macs still needs their yes.

## Context

The roadmap has fan control in step 6, with a privileged helper (ADR-0008 wants the same kind of helper for Karabiner's driver later). The owner
wants what MacFanOverride does (github.com/huntly-digital/MacFanOverride, commit 47c92f1, MIT) as a module of Dexterity, after the window with
sections (ADR-0064).

- A fan's mode and target can be written only by root, through the undocumented AppleSMC. Reading fans and temperatures needs no rights.
- MacFanOverride was tried on the owner's Mac mini M4 (one fan, macOS 27.3.1): it holds a chosen speed, and after a force quit at full
  speed macOS had the fan back in about a second. Its helper was read in full.
- It found its limits there too. Its check of the fan stops at one reading of one zone over 85 °C, which a game reaches for a second at a time, so
  it passed only on the fourth try; and it stores for how long each app ran and how hot it got.
- Not provable on the owner's Macs: two fans, and a battery together with a fan (the MacBook Air has none).

## Decision

1. **One module, `fans`, off by default.** On, it shows speeds and temperatures and needs no permission. *Controlling* the fans is a second switch;
   only that brings the helper. Without a fan the module says so and offers nothing.
2. **Code** is adapted from MacFanOverride: named in each file's header, its licence in the notices, credited in the README. Name, logo, icon, views
   and texts are not taken. This extends ADR-0019 as ADR-0062 did.
3. **The helper can do one thing:** set a fan's mode and its target within the limits the firmware gives, and hand the fans back to macOS. It is
   a launchd daemon registered with `SMAppService` when control is switched on (macOS asks the user in System Settings) and removed when it is
   switched off. Five calls of a fixed form over XPC: status, check, apply, heartbeat, release. No path, command, sensor key or free text crosses that
   border. A later helper for Karabiner is another service with an ADR of its own; this one does not grow.
4. **Who may talk to it:** only Dexterity (identifier and team, hardened runtime, no debugging, no foreign libraries), only for the user at the screen.
   A build without a team shows control as unavailable.
5. **When in doubt, macOS has the fans.** The app renews a lease; 8 s without it, a crash, sleep, logout, another user, an update, a foreign change of the
   fan, a fan that does not follow, 100 °C, or an unreadable sensor end the control. The helper writes down what it changes before it changes it, so that
   it can undo it after its own crash. It never sets less than the firmware's minimum. While another fan app runs, control does not start.
6. **Before the first control,** a check asks and then takes about 20 s: does the fan follow, and does it come back? It stops after three hot readings in a row,
   or at once at 95 °C, and names the zone. The limits of normal control are the original's.
7. **Profiles:** macOS, Silent, Adaptive, Turbo, own presets with curves; Boost for 5 minutes. Gestures and keys can choose a profile and start
   Boost: these two actions need no approval (they run no code and take no input away). Settings and the helper only from the app's windows; URL, HTTP and MCP get
   nothing at first. Dexterity's Pause does not end it: Pause is about input.
8. **Rhythm:** every 2 s while shown or while control is on, else nothing is read. Never on main or the input thread.
9. **Privacy:** temperatures and speeds are shown and forgotten. Which app ran how long is not stored; only a scenario the user chose for an app is.
10. **Left out of the first version:** Low Power Mode on battery. It would give the helper a second power (running `pmset` as root), and nobody
    here can test it. The helper gets it only by a change of this ADR. Also the dashboard with movable widgets: Dexterity has its Overview.
11. **Order,** one pull request each: reading; the helper with its tests, not yet used; control with macOS, Turbo and the check; Silent, Boost, menu and actions; Adaptive;
    presets; the rest. Reading may be in a beta alone; the helper gets into one only together with control. Each change of the helper gets a security
    review, and `SECURITY-CHECKLIST.md` is gone through before the first beta that has it.

## Consequences

- Dexterity gets code that runs as root. A mistake there is a way to root for other programs, so it stays small, without texts, files of the user or
  settings.
- release.sh signs and checks one more program; an update has to hand the fans back first and register the new helper.
- Tests use a fake fan. What only a real Mac can show (force quit, sleep, update, quitting at full speed) is tried on the owner's Mac mini, after asking, with
  MacFanOverride switched off.
- AppleSMC can change with any macOS. Then the module says "unavailable" and never guesses.

## Alternatives

- *Reading only:* no root code at all, and half of the wish. It is the first step anyway, and a good place to stop if the helper is not wanted.
- *Leave it to MacFanOverride:* works today; two apps, and no gesture or key can change the profile.
- *A setuid program or a sudoers rule:* less code, and far easier to misuse.
