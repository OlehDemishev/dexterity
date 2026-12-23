# 0054. Text triggers and snippets: remember how far an abbreviation matches, never what was typed

Status: Accepted, 2026-12-22 (#109; approved by Oleh)

## Context

#109 asks that typing `addr;` puts in a text, with variables, a search menu and an import. This is the first feature that has to look
at ordinary typing. ADR-0015 promises that key presses that match nothing are never stored. The usual way, a buffer with the last
characters, keeps a piece of everything the user types in memory. Facts that shape the design:

- macOS hides keys from Dexterity in password fields (Secure Input), but not every program uses it.
- A text that is typed for the user can press Return in a terminal or send a chat message.
- Pasting is reliable for long texts but goes through the clipboard, which other programs watch.
- Input methods (Chinese, Japanese, …) and dead keys make characters that no single key press shows.

## Decision

1. **What is kept is a position, not text.** All abbreviations together form one automaton. For every typed character Dexterity moves
   to the next position in it and forgets the character. A position says only "the last characters are the first 3 of `addr;`".
   Text that begins no abbreviation leaves the starting position: nothing at all is remembered of it. For the Delete key the last
   32 positions are kept. All of this lives on the input thread, is never copied, shown, logged, recorded, put into a report or
   written to disk, and has no text form.
2. **It is forgotten** when another app comes to the front, on a click, a cursor key, Tab, Return, Escape, a shortcut with ⌘ or ⌃, a
   dead key, after 10 seconds without a key, with Secure Input, Pause, sleep, a changed set of abbreviations, and every end of the key
   engine. While an input method composes text nothing is matched.
3. **Off unless used.** With no enabled snippet that has an abbreviation, and no rule with a text trigger, no character is looked at.
4. **Two users of one matcher:** snippets, and `Trigger.typedText` for rules (typing `;pause` runs any action). Abbreviations have
   2 to 32 characters without spaces. If one ends in another, the longer wins; one that is the start of another fires first, and the
   editor says so. Options: only at the start of a word (on by default), exact case (off).
5. **Snippets are their own file**, `snippets.json`: name, abbreviation (may be empty: menu only), text, on/off, only in apps / not in
   apps, how to insert. Unreadable ones are kept (ADR-0030). It is plain text on disk; the window says not to keep passwords there.
6. **Inserting.** The key that completes the abbreviation is held back, the characters before it are deleted with Delete, then the
   text comes. "Automatic" types one line of up to 200 characters as text and pastes everything else; the user can choose either per
   snippet. Pasting keeps what was on the clipboard, marks the text as transient and concealed for clipboard managers, and puts
   the old content back. Typed text never contains Return: a text with several lines is pasted, so it cannot press Return by itself.
7. **Variables:** `{date}`, `{time}` (with an optional format), `{clipboard}`, `{cursor}` (where the cursor ends up), `{{` for a brace.
   The clipboard is read only when a text with `{clipboard}` is inserted. No scripts in a text: a rule can do that, with its approval.
8. **Approval (ADR-0034).** A snippet types into whatever app is in front, like "Send shortcut". Snippets made or imported in the window
   are approved by saving them; the import shows them first. A snippet that appears or changes in the file from outside waits.
9. **Search menu:** an action "Show snippets" (free to put on any shortcut or gesture) opens a small panel: type to filter by name,
   abbreviation or text, Return inserts into the app that was in front, Escape closes. It takes the keyboard only while it is open.
10. **Import** from CSV (name, abbreviation, text; the order is asked for) and JSON (Dexterity's own export), at most 5,000 snippets
    and 5 MB, nothing overwritten without asking. Export to JSON.

## Additions (proposed 2026-12-23, not approved yet)

Found while building and reviewing the first part. Where they differ from the points above, they replace them.

1. **To point 8: every rule with a text trigger that comes from a file waits for approval**, whatever its actions. Such a rule switches on
   the reading of typing, which a file from outside must not do. A rule saved in the editor is approved by saving, as ever.
2. **To points 1 and 6: keys typed while a text is being inserted wait in memory**, for at most one second per text, and then go to the app
   in their order. A watchdog gives them back if the insertion does not end. They are never written anywhere. The one exception is
   Escape after a choice in the "Show snippets" panel: it takes the choice back and goes nowhere.
3. **To point 6: a pasted text of several lines can run in a terminal.** Some shells run each pasted line at once, so "it cannot press
   Return by itself" holds for typing only. The snippets window says so for every text it can happen to.
4. **Known limit: inline completion.** Where an app shows a selected suggestion while typing (an address bar), the first Delete removes
   the suggestion and a letter of the abbreviation stays. The window advises to begin an abbreviation with a sign, like `;addr`.
5. **Known limit: another program that changes the clipboard** in the milliseconds between Dexterity's text and the paste: its text is
   pasted. The gap cannot be closed.

## Consequences

- The matcher sits behind the key engine: it sees the characters that really go on, after Hyper, layers and waiting keys, in order.
- Tests: the automaton against a plain text buffer over random typing; a test that nothing of typed text can be read back from memory
  structures, status, logs or reports; every reason of point 2; no typed Return.
- Known limits: an app that changes text while typing (autocorrect) can make the deletion wrong; some remote desktops and games
  accept neither typed text nor pasting; no matching with input methods.
- Left out: rich text and images, fill-in forms, scripts in texts, sync between Macs, snippets shared with a team.
