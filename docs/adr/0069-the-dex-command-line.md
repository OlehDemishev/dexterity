# 0069. The `dex` command line is as weak as a link

Status: Accepted, 2026-12-31. Narrows ADR-0016 for the `cli` transport.

## Context

ADR-0016 gave the command line everything. A command line is reached through a socket, and any program of the user can open it.
Dexterity holds Accessibility and runs saved scripts, so a program without that permission could type through Dexterity.

## Decision

`dex` is the app's own binary (`Dexterity dex …`), asking the running app over a Unix socket in Application Support (mode 0600,
the caller's user checked). It is off until switched on in General. It can say whether Dexterity is paused, list and run rules
that allow being run from outside (run exactly as a `dexterity://` link runs them), and hold or release Keep Awake. It cannot
read rule contents, save or approve anything, or send keys. More verbs need their own decision.

## Consequences

Nothing a program could not already do with a link, except keeping the Mac awake, which `caffeinate` does too. Scripts that
want to edit rules edit the files in the config folder, where code rules wait for approval (ADR-0034).
