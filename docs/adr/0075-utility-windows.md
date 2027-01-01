# 0075. Small utilities are windows of the app, opened from General or by a rule

Status: Accepted, 2026-12-31.

## Context

Clipboard history, a shelf, a scratchpad and the like are not triggers or actions: they are small windows a person works in.

## Decision

- Each is a panel of the app that does not take the app in front away. It is opened from General → Utilities or by a system
  command in a rule; the engine only passes that wish on (`onUtility`). Their logic is pure code in DexterityCore/Utilities;
  what they read or change on the Mac goes through a value that does nothing by default.
- They are no engine modules: they hold no tap, and only one that the user switched on keeps a timer.
- **Clipboard history** is off by default, text only, in memory only (gone after Quit, nothing on disk), at most 20, 50 or 200
  entries of 100,000 characters. What is marked transient, concealed or generated (nspasteboard.org) is not even read.
  Switching it off forgets everything.
- **Shelf**: references to files, in memory, at most 100; taking one off never touches the file.
  Dragging a file out hands it to the other app, which decides whether that copies or moves it.
- **Scratchpad**: one text in `Application Support/Dexterity/state/scratchpad.txt` (`state/` is not config: not watched, not backed up, not in reports), readable only by the user; a file that cannot be
  read is left as it is.

## Consequences

Keeping the history across restarts would mean writing what people copy to a file; it can be added by choice later.
